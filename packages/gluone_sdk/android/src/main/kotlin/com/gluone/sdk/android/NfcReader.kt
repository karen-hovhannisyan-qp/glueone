package com.gluone.sdk.android

import android.app.Activity
import android.nfc.NdefRecord
import android.nfc.NfcAdapter
import android.nfc.Tag
import android.nfc.tech.Ndef
import java.nio.charset.Charset

/**
 * Reads the AT5 NFC tag (SDK guide §3.2.2.2). The tag holds an NDEF Text record, e.g. language "zh" + text
 * "a45221041971". The demo did `new String(payload).substring(3)`; here the Text record is decoded properly
 * (status byte → language length / encoding). Reader mode is used so no manifest intent-filter or
 * singleTop activity is needed.
 */
class NfcReader(private val log: CgmLog) {
    private var callback: ((String?, String?) -> Unit)? = null
    private var activity: Activity? = null

    fun isAvailable(activity: Activity): Boolean = NfcAdapter.getDefaultAdapter(activity) != null

    fun read(activity: Activity, cb: (text: String?, error: String?) -> Unit) {
        val adapter = NfcAdapter.getDefaultAdapter(activity) ?: return cb(null, "unavailable")
        if (!adapter.isEnabled) return cb(null, "disabled")
        cancel()
        this.callback = cb
        this.activity = activity
        val flags = NfcAdapter.FLAG_READER_NFC_A or NfcAdapter.FLAG_READER_NFC_B or
            NfcAdapter.FLAG_READER_NFC_F or NfcAdapter.FLAG_READER_NFC_V
        adapter.enableReaderMode(activity, { tag -> onTag(tag) }, flags, null)
    }

    fun cancel() {
        val a = activity ?: return
        try {
            NfcAdapter.getDefaultAdapter(a)?.disableReaderMode(a)
        } catch (_: Throwable) {
        }
        callback?.invoke(null, "cancelled")
        callback = null
        activity = null
    }

    private fun onTag(tag: Tag) {
        var text: String? = null
        var error: String? = null
        try {
            val ndef = Ndef.get(tag)
            if (ndef == null) {
                error = "not_ndef"
            } else {
                ndef.connect()
                val msg = ndef.ndefMessage ?: ndef.cachedNdefMessage
                ndef.close()
                text = msg?.records?.firstNotNullOfOrNull { decode(it) }
                if (text == null) error = "empty"
            }
        } catch (t: Throwable) {
            log.w("nfc", "read failed: $t")
            error = "read_failed"
        }
        log.d("nfc", "tag text=$text error=$error")
        val a = activity ?: return
        a.runOnUiThread {
            val cb = callback
            callback = null
            activity = null
            try {
                NfcAdapter.getDefaultAdapter(a)?.disableReaderMode(a)
            } catch (_: Throwable) {
            }
            cb?.invoke(text, error)
        }
    }

    private fun decode(record: NdefRecord): String? {
        val payload = record.payload ?: return null
        if (payload.isEmpty()) return null
        val isText = record.tnf == NdefRecord.TNF_WELL_KNOWN && record.type.contentEquals(NdefRecord.RTD_TEXT)
        if (!isText) return String(payload, Charsets.UTF_8).trim().takeIf { it.isNotEmpty() }
        val status = payload[0].toInt()
        val langLength = status and 0x3F
        val charset: Charset = if (status and 0x80 != 0) Charsets.UTF_16 else Charsets.UTF_8
        val start = 1 + langLength
        if (start > payload.size) return null
        return String(payload, start, payload.size - start, charset).trim().takeIf { it.isNotEmpty() }
    }
}
