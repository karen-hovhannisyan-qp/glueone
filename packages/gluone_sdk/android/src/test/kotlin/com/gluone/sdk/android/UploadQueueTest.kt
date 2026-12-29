package com.gluone.sdk.android

import com.gluone.sdk.core.Reading
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class UploadQueueTest {
    private val saved = HashMap<String, Any>()
    private val state = object : UploadState {
        override fun text(key: String) = saved[key] as String?
        override fun number(key: String) = saved[key] as Int?
        override fun put(key: String, value: String?) { if (value == null) saved.remove(key) else saved[key] = value }
        override fun put(key: String, value: Int) { saved[key] = value }
    }
    private val readings = HashMap<Long, Int>() // sensor id -> number of readings
    private var consent = true
    private var status = 200
    private var refused = "" // serial whose readings the server finds invalid
    private var broken = "" // serial the server fails on every time
    private var duringFetch: (Long) -> Unit = {}
    private var duringPost: () -> Unit = {}
    /** "serial:number of readings" of every request that reached the server, "!" when refused. */
    private val sent = ArrayList<String>()

    private fun queue() = UploadQueue(
        state,
        { id, after, limit -> duringFetch(id); (after + 1 until (readings[id] ?: 0)).take(limit).map { Reading(id, it, 0L, 100, 0, 0) } },
        { url, _, body ->
            assertEquals("https://x/v1/sync/readings", url)
            val outcome = if (refused.isNotEmpty() && refused in body) UploadOutcome.of(400, "") else if (broken.isNotEmpty() && broken in body) UploadOutcome.of(500, "") else if (status != 200) UploadOutcome.of(status, "") else if (consent) UploadOutcome.STORED else UploadOutcome.CONSENT_WITHDRAWN
            val n = Regex("\"id\"").findAll(body).count()
            sent += Regex("\"sensorSerial\":\"(\\d+)\"").find(body)!!.groupValues[1].take(1) + ":$n" + if (outcome == UploadOutcome.STORED) "" else "!"
            duringPost()
            UploadReply(status, outcome)
        },
        {},
    )

    private fun log(): List<String> = sent.toList().also { sent.clear() }

    private fun UploadQueue.reading(sensor: Long) {
        readings[sensor] = (readings[sensor] ?: 0) + 1
        add(sensor, "Anytime" + "$sensor".repeat(10))
        run()
    }

    @Test
    fun `sends each reading once`() {
        val q = queue()
        q.reading(1)
        assertEquals("not signed in", emptyList<String>(), log())
        q.configure("https://x/", "tok", null, null)
        q.reading(1)
        q.reading(1)
        assertEquals(listOf("1:2", "1:1"), log())
        assertFalse(q.add(5, "Unknown"))
    }

    @Test
    fun `consent withdrawn and given again on another phone - resumes by itself, without sending readings meanwhile`() {
        val q = queue()
        q.configure("https://x", "tok", null, false)
        q.reading(1)
        consent = false
        q.reading(1)
        q.reading(1)
        q.reading(1)
        assertEquals("one refused upload, then only empty questions", listOf("1:1", "1:1!", "1:0!", "1:0!"), log())
        consent = true
        q.reading(1)
        assertEquals(listOf("1:0", "1:4"), log())
        q.reading(1)
        assertEquals(listOf("1:1"), log())
    }

    @Test
    fun `the pause survives a restart, and a sensor that ended during it is uploaded too`() {
        queue().apply {
            configure("https://x", "tok", null, false)
            reading(1)
            pause(true)
        }
        consent = false
        log()
        val q = queue()
        q.reading(1)
        q.reading(2) // sensor 1 has ended
        q.reading(2)
        assertEquals(listOf("1:0!", "2:0!", "2:0!"), log())
        consent = true
        q.pause(false)
        assertTrue(q.hasWork)
        q.run()
        assertEquals("the running sensor first", listOf("2:2", "1:1"), log())
        assertFalse(q.hasWork)
    }

    @Test
    fun `readings waiting for one person never go to the next one`() {
        val q = queue()
        q.configure("https://x", "tok", null, true)
        consent = false
        q.reading(1)
        q.configure(null, null, null, null)
        assertFalse(q.isPaused)
        q.configure("https://x", "other", null, null)
        consent = true
        assertFalse(q.hasWork)
        log()
        q.reading(2)
        assertEquals(listOf("2:1"), log())

        // Setting the same session again, as at every start, keeps the list.
        status = 503
        q.reading(2)
        q.configure("https://x", "other", null, null)
        assertTrue(q.hasWork)
    }

    @Test
    fun `the same person signing in again keeps what was waiting`() {
        val q = queue()
        q.configure("https://x", "tok", "zainab", true)
        consent = false
        q.reading(1)
        q.configure(null, null, null, null)
        q.configure("https://x", "new", "zainab", true)
        consent = true
        q.pause(false)
        log()
        q.run()
        assertEquals(listOf("1:1"), log())

        status = 503
        q.reading(1)
        q.configure(null, null, null, null)
        q.configure("https://x", "newer", "ahmed", null)
        assertFalse(q.hasWork)
    }

    @Test
    fun `an old sensor that always fails does not hold up the running one`() {
        val q = queue()
        q.configure("https://x", "tok", "u", false)
        broken = "1".repeat(10)
        q.reading(1)
        q.reading(2)
        q.reading(2)
        assertEquals(listOf("1:1!", "2:1", "1:1!", "2:1", "1:1!"), log())
    }

    @Test
    fun `a reading that arrives just as its upload finishes stays on the list`() {
        val q = queue()
        q.configure("https://x", "tok", "u", false)
        duringFetch = {
            if (sent.size == 1) { // the last look into the store after the first upload
                duringFetch = {}
                q.add(1, "Anytime" + "1".repeat(10))
            }
        }
        q.reading(1)
        assertTrue(q.hasWork)
        q.run()
        assertFalse(q.hasWork)
    }

    @Test
    fun `a sensor whose readings are refused does not hold up the next one`() {
        val q = queue()
        q.configure("https://x", "tok", null, false)
        refused = "1".repeat(10)
        q.reading(1)
        status = 503
        q.reading(1)
        q.reading(2)
        status = 200
        q.reading(2)
        assertEquals("1:1!", log().first())
        assertFalse(q.hasWork)
        assertEquals(1, state.number("last_" + "2".repeat(10)))
    }

    @Test
    fun `a late answer does not undo a newer decision of the app`() {
        val q = queue()
        q.configure("https://x", "tok", null, false)
        consent = false
        duringPost = { q.pause(false) } // consent given again while a refused upload was under way
        q.reading(1)
        assertFalse(q.isPaused)
        q.pause(true)
        consent = true
        duringPost = { q.pause(true) } // withdrawn while the server was saying yes
        q.reading(1)
        assertTrue(q.isPaused)
        assertEquals(listOf("1:1!", "1:0"), log())

        status = 401
        duringPost = { q.configure("https://x", "new", null, false) }
        q.pause(false)
        q.run()
        assertTrue("a new sign-in stays", q.isConfigured)
        duringPost = {}
        q.reading(1)
        assertFalse(q.isConfigured)
    }
}
