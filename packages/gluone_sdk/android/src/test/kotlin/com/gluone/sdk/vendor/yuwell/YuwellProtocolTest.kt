package com.gluone.sdk.vendor.yuwell

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * Runs the REAL Yuwell ProtocolTools (pure Java inside sdk-Iraq-release.aar) on the JVM.
 * Expected bytes were captured from the SDK itself.
 */
class YuwellProtocolTest {
    private val p = YuwellProtocol()
    private fun b(vararg v: Int) = ByteArray(v.size) { v[it].toByte() }

    @Test fun ackBytes() = assertArrayEquals(b(0x35, 0x55, 0xAA, 0x34), p.ack())
    @Test fun lowPowerBytes() = assertArrayEquals(b(0x0F, 0x55, 0xAA, 0x0E), p.lowPowerRequest())
    @Test fun initBytes() = assertArrayEquals(b(0x06, 0x55, 0xAA, 0x05), p.initRequest())
    @Test fun querySsnBytes() = assertArrayEquals(b(0x3F, 0x55, 0xAA, 0x3E), p.querySsnRequest())
    @Test fun resetBytes() = assertArrayEquals(b(0x11, 0x55, 0xAA, 0x10), p.resetRequest())
    @Test fun pullBytes() = assertArrayEquals(b(0x37, 0x00, 0x00, 0x2D, 0x64), p.pullRequest(0, 45))
    @Test fun checkIdBytes() = assertArrayEquals(b(0x31, 0x01, 0x02, 0x03, 0x04, 0x3B), p.checkIdRequest(intArrayOf(1, 2, 3, 4)))
    @Test fun unbindBytes() = assertArrayEquals(b(0x0A, 0x31, 0x32, 0x33, 0x34, 0xD4), p.unbindRequest("1234"))

    @Test fun uuids() {
        assertEquals("00001000-1212-efde-1523-785feabcd123", YuwellProtocol.serviceUuid)
        assertEquals("00001002-1212-efde-1523-785feabcd123", YuwellProtocol.writeUuid)
        assertEquals("00001001-1212-efde-1523-785feabcd123", YuwellProtocol.readUuid)
    }

    @Test fun deviceConstants() {
        assertEquals(15, YuwellProtocol.device.initNumber)
        assertEquals(7695, YuwellProtocol.device.endNumber)
    }

    @Test fun garbageNeverThrows() {
        assertEquals(null, p.parsePush(b(0x35), 7))
        assertEquals(false, p.checkIdOk(b(0x31)))
        assertEquals(null, p.verifyAdvert(b(1, 2, 3)))
    }
}
