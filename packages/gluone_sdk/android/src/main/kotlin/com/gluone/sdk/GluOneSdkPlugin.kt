package com.gluone.sdk

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothManager
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import androidx.core.content.FileProvider
import com.gluone.sdk.android.CgmEngine
import com.gluone.sdk.android.NfcReader
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import java.io.File

/** FileProvider subclass so the manifest entry never clashes with the app's own FileProvider. */
class CgmFileProvider : FileProvider()

/**
 * Flutter bridge. Method channel `gluone/sdk`, event channel `gluone/sdk/events`.
 * The engine runs independently of Flutter (service + alarms), so closing the UI never affects the CGM link.
 */
class GluOneSdkPlugin :
    FlutterPlugin,
    MethodChannel.MethodCallHandler,
    EventChannel.StreamHandler,
    ActivityAware,
    PluginRegistry.RequestPermissionsResultListener {

    private lateinit var methods: MethodChannel
    private lateinit var events: EventChannel
    private lateinit var context: Context
    private var activity: Activity? = null
    private var activityBinding: ActivityPluginBinding? = null
    private var sink: EventChannel.EventSink? = null
    private var permissionResult: MethodChannel.Result? = null
    private var nfc: NfcReader? = null

    private val engine: CgmEngine get() = CgmEngine.get(context)
    private val forward: (Map<String, Any?>) -> Unit = { e -> sink?.success(e) }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        methods = MethodChannel(binding.binaryMessenger, "gluone/sdk")
        methods.setMethodCallHandler(this)
        events = EventChannel(binding.binaryMessenger, "gluone/sdk/events")
        events.setStreamHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        methods.setMethodCallHandler(null)
        events.setStreamHandler(null)
        engine.removeListener(forward)
        sink = null
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        sink = events
        engine.addListener(forward)
    }

    override fun onCancel(arguments: Any?) {
        engine.removeListener(forward)
        sink = null
    }

    // ---------------------------------------------------------------- activity

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
        activityBinding = binding
        binding.addRequestPermissionsResultListener(this)
    }

    override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()
    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = onAttachedToActivity(binding)

    override fun onDetachedFromActivity() {
        nfc?.cancel()
        activityBinding?.removeRequestPermissionsResultListener(this)
        activityBinding = null
        activity = null
    }

    // ---------------------------------------------------------------- methods

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            handle(call, result)
        } catch (t: Throwable) {
            engine.log.e("plugin", "${call.method} failed: $t")
            result.error("native_error", t.message, null)
        }
    }

    @SuppressLint("MissingPermission")
    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "initialize" -> {
                engine.start()
                result.success(engine.snapshot())
            }
            "getState" -> result.success(engine.snapshot())
            "permissionStatus" -> result.success(permissionMap())
            "requestPermissions" -> requestPermissions(result)
            "isBluetoothOn" -> result.success(adapter()?.isEnabled == true)
            "requestEnableBluetooth" -> {
                val a = activity
                if (a == null) {
                    result.success(false)
                } else {
                    try {
                        a.startActivity(Intent(BluetoothAdapter.ACTION_REQUEST_ENABLE))
                        result.success(true)
                    } catch (t: Throwable) {
                        result.success(false)
                    }
                }
            }
            "isIgnoringBatteryOptimizations" -> {
                val pm = context.getSystemService(PowerManager::class.java)
                result.success(pm?.isIgnoringBatteryOptimizations(context.packageName) == true)
            }
            "requestIgnoreBatteryOptimizations" -> {
                @SuppressLint("BatteryLife")
                val i = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:${context.packageName}"))
                result.success(startActivitySafely(i))
            }
            "openAppSettings" -> {
                val i = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${context.packageName}"))
                result.success(startActivitySafely(i))
            }
            "deviceInfo" -> result.success(
                mapOf("manufacturer" to Build.MANUFACTURER, "model" to Build.MODEL, "sdk" to Build.VERSION.SDK_INT, "platform" to "android"),
            )
            "startPairing" -> {
                val bsn = call.argument<String>("bsn")
                if (bsn.isNullOrBlank()) {
                    result.error("bad_args", "bsn required", null)
                } else {
                    engine.startPairing(bsn)
                    result.success(null)
                }
            }
            "cancelPairing" -> {
                engine.cancelPairing()
                result.success(null)
            }
            "endSensor" -> engine.endSensor(call.argument<Boolean>("force") == true) { result.success(it) }
            "reconnect" -> {
                engine.reconnectNow()
                result.success(null)
            }
            "getReadings" -> {
                val from = call.argument<Number>("fromMs")?.toLong() ?: 0L
                val to = call.argument<Number>("toMs")?.toLong() ?: Long.MAX_VALUE
                engine.readings(from, to) { result.success(it) }
            }
            "getSensors" -> engine.sensors { result.success(it) }
            "applySsnUpdate" -> {
                val ssn = call.argument<String>("ssn")
                if (ssn.isNullOrBlank()) result.error("bad_args", "ssn required", null) else engine.applySsnUpdate(ssn) { result.success(it) }
            }
            "markSsnVerified" -> {
                engine.markSsnVerified()
                result.success(null)
            }
            "setAlertConfig" -> {
                engine.setAlertConfig(call.arguments as? Map<*, *> ?: emptyMap<String, Any>())
                result.success(null)
            }
            "exportLogs" -> engine.exportLogs { result.success(it) }
            "configureCloud" -> {
                engine.cloud.configure(
                    call.argument<String>("baseUrl"), call.argument<String>("token"), call.argument<String>("userId"), call.argument<Boolean>("paused"),
                )
                result.success(true)
            }
            "pauseCloud" -> {
                engine.cloud.pause(call.argument<Boolean>("paused") == true)
                result.success(true)
            }
            "exportSensorKeys" -> engine.exportSensorKeys { result.success(it) }
            "importSensorKeys" -> engine.importSensorKeys(call.arguments as Map<*, *>) { result.success(it) }
            "cacheDir" -> result.success(File(context.cacheDir, "exports").apply { mkdirs() }.absolutePath)
            "shareFile" -> result.success(shareFile(call.argument("path"), call.argument("mime"), call.argument("title")))
            "isNfcAvailable" -> {
                val a = activity
                result.success(a != null && reader().isAvailable(a))
            }
            "readNfc" -> {
                val a = activity
                if (a == null) {
                    result.error("no_activity", "NFC needs a foreground activity", null)
                } else {
                    reader().read(a) { text, error ->
                        if (text != null) result.success(text) else result.error(error ?: "nfc_error", error, null)
                    }
                }
            }
            "cancelNfc" -> {
                nfc?.cancel()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun reader(): NfcReader = nfc ?: NfcReader(engine.log).also { nfc = it }

    private fun adapter(): BluetoothAdapter? = context.getSystemService(BluetoothManager::class.java)?.adapter

    private fun startActivitySafely(i: Intent): Boolean {
        val a = activity
        return try {
            if (a != null) a.startActivity(i) else context.startActivity(i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            true
        } catch (e: ActivityNotFoundException) {
            false
        } catch (e: SecurityException) {
            false
        }
    }

    private fun shareFile(path: String?, mime: String?, title: String?): Boolean {
        if (path == null) return false
        val file = File(path)
        if (!file.exists()) return false
        val uri = FileProvider.getUriForFile(context, "${context.packageName}.gluone.fileprovider", file)
        val send = Intent(Intent.ACTION_SEND)
            .setType(mime ?: "text/plain")
            .putExtra(Intent.EXTRA_STREAM, uri)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        return startActivitySafely(Intent.createChooser(send, title ?: file.name))
    }

    // ---------------------------------------------------------------- permissions

    private fun requiredPermissions(): List<String> {
        val list = mutableListOf<String>()
        if (Build.VERSION.SDK_INT >= 31) {
            list += Manifest.permission.BLUETOOTH_SCAN
            list += Manifest.permission.BLUETOOTH_CONNECT
        } else {
            list += Manifest.permission.ACCESS_FINE_LOCATION
        }
        if (Build.VERSION.SDK_INT >= 33) list += Manifest.permission.POST_NOTIFICATIONS
        return list
    }

    private fun granted(p: String) = context.checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED

    private fun permissionMap(): Map<String, Boolean> {
        val bluetooth = if (Build.VERSION.SDK_INT >= 31) {
            granted(Manifest.permission.BLUETOOTH_SCAN) && granted(Manifest.permission.BLUETOOTH_CONNECT)
        } else {
            granted(Manifest.permission.ACCESS_FINE_LOCATION)
        }
        val notifications = Build.VERSION.SDK_INT < 33 || granted(Manifest.permission.POST_NOTIFICATIONS)
        return mapOf("bluetooth" to bluetooth, "notifications" to notifications)
    }

    private fun requestPermissions(result: MethodChannel.Result) {
        val missing = requiredPermissions().filterNot(::granted)
        val a = activity
        if (missing.isEmpty() || a == null) {
            result.success(permissionMap())
            return
        }
        permissionResult?.success(permissionMap())
        permissionResult = result
        a.requestPermissions(missing.toTypedArray(), REQUEST_CODE)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray): Boolean {
        if (requestCode != REQUEST_CODE) return false
        permissionResult?.success(permissionMap())
        permissionResult = null
        if (permissionMap()["bluetooth"] == true) engine.reconnectNow()
        return true
    }

    companion object {
        private const val REQUEST_CODE = 0x4D5A
    }
}
