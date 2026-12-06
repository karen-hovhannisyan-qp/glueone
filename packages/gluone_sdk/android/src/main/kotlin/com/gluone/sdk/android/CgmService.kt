package com.gluone.sdk.android

import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

/**
 * Foreground service that keeps the process (and therefore the BLE link) alive while a sensor is active.
 *
 * Type is `connectedDevice` ONLY. The Yuwell demo also declares `dataSync`, which for apps targeting
 * Android 15+ is limited to 6 h per 24 h and then stopped by the system (bug A10). Google Play requires
 * targeting API 36 for new apps and updates from 31 Aug 2026, so that limit would apply.
 */
class CgmService : Service() {

    companion object {
        fun start(ctx: Context) {
            try {
                ctx.startForegroundService(Intent(ctx, CgmService::class.java))
            } catch (t: Throwable) {
                // ForegroundServiceStartNotAllowedException when started from the background without an exemption
                // (battery-optimisation exemption or companion-device association lifts this).
                CgmEngine.get(ctx).log.w("service", "start refused: $t")
            }
        }

        fun stop(ctx: Context) {
            ctx.stopService(Intent(ctx, CgmService::class.java))
        }
    }

    override fun onCreate() {
        super.onCreate()
        goForeground()
        CgmEngine.get(this).start()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        goForeground()
        return START_STICKY
    }

    private fun goForeground() {
        val engine = CgmEngine.get(this)
        Notifications.ensureChannels(this, engine.alerts.config)
        val n = Notifications.status(this, engine.statusTitle(), engine.statusText())
        try {
            if (Build.VERSION.SDK_INT >= 29) {
                startForeground(Notifications.ID_STATUS, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)
            } else {
                startForeground(Notifications.ID_STATUS, n)
            }
        } catch (t: Throwable) {
            // Android 14+: connectedDevice requires BLUETOOTH_CONNECT to be granted first.
            engine.log.e("service", "startForeground failed: $t")
            stopSelf()
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    /** Keep running when the user swipes the app away from recents. */
    override fun onTaskRemoved(rootIntent: Intent?) = Unit

    override fun onDestroy() {
        CgmEngine.get(this).log.d("service", "destroyed")
        super.onDestroy()
        // Do NOT restart from here: starting a foreground service from the background is disallowed on
        // Android 12+ (the demo does this). START_STICKY + the watchdog alarm bring us back.
    }
}

/** Fires every ~5 min (inexact, allowed while idle). */
class WatchdogReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        CgmEngine.get(context).onWatchdogAlarm()
    }
}

/** Reboot / app update → resume the active sensor. connectedDevice may start from BOOT_COMPLETED on Android 15. */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            // Not LOCKED_BOOT_COMPLETED: the database lives in credential-encrypted storage.
            Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED -> {
                val engine = CgmEngine.get(context)
                engine.log.d("boot", "received ${intent.action}")
                if (engine.store.activeSensor() != null && engine.hasConnectPermission()) {
                    CgmService.start(context)
                }
            }
        }
    }
}
