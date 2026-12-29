package com.gluone.sdk.android

import java.net.InetAddress
import java.net.ServerSocket
import kotlin.concurrent.thread
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class CloudUploaderTest {
    /** Sends one upload to a local server that gives this answer. Returns the reply and the request. */
    private fun upload(status: String, answer: String): Pair<UploadReply, String> {
        ServerSocket(0, 1, InetAddress.getByName("127.0.0.1")).use { server ->
            var request = ""
            val t = thread {
                server.accept().use { s ->
                    val r = s.getInputStream().bufferedReader()
                    var length = 0
                    while (true) {
                        val line = r.readLine()
                        if (line.isNullOrEmpty()) break
                        request += "$line\n"
                        if (line.startsWith("Content-Length:", ignoreCase = true)) length = line.substringAfter(':').trim().toInt()
                    }
                    repeat(length) { request += r.read().toChar() }
                    val bytes = answer.toByteArray()
                    s.getOutputStream().apply {
                        write("HTTP/1.1 $status\r\nContent-Length: ${bytes.size}\r\nConnection: close\r\n\r\n".toByteArray())
                        write(bytes)
                        flush()
                    }
                }
            }
            val reply = postReadings("http://127.0.0.1:${server.localPort}/v1/sync/readings", "tok", "{}")
            t.join(5_000)
            return reply to request
        }
    }

    @Test
    fun `stores and signs the request`() {
        val (reply, request) = upload("200 OK", """{"stored":1}""")
        assertEquals(UploadReply(200, UploadOutcome.STORED), reply)
        assertTrue(request, request.startsWith("POST /v1/sync/readings") && request.contains("Bearer tok") && request.endsWith("{}"))
    }

    @Test
    fun `tells withdrawn consent and sign-out apart`() {
        assertEquals(UploadOutcome.CONSENT_WITHDRAWN, upload("403 Forbidden", """{"error":"consent_withdrawn","detail":"x"}""").first.outcome)
        assertEquals(UploadOutcome.SIGNED_OUT, upload("401 Unauthorized", """{"error":"unauthorized"}""").first.outcome)
    }

    @Test
    fun `any other refusal is tried again with the next reading`() {
        for ((status, body) in listOf(
            "403 Forbidden" to "<html>Sign in to this Wi-Fi</html>",
            "403 Forbidden" to """{"error":"totp_setup_required"}""",
            "403 Forbidden" to "",
            "500 Internal Server Error" to """{"error":"consent_withdrawn"}""",
            "503 Service Unavailable" to "x".repeat(100_000),
        )) assertEquals("$status $body".take(60), UploadOutcome.RETRY, upload(status, body).first.outcome)
    }

    @Test
    fun `no server is tried again too`() {
        val port = ServerSocket(0).use { it.localPort }
        assertEquals(UploadReply(-1, UploadOutcome.RETRY), postReadings("http://127.0.0.1:$port/v1/sync/readings", "tok", "{}"))
    }
}
