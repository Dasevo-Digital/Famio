package de.status403.famio

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** What runs right now as a Live Update (#629): see [LiveUpdates]. */
class LiveUpdateTest {
    private val sleep = mapOf(
        "id" to "log:l1",
        "look" to "sleep",
        "title" to "Lena schläft",
        "subtitle" to "seit 14:05",
        "start" to 1_800_000_000_000L,
        "end" to null,
        "stale" to 1_800_043_200_000L,
        "link" to "famio://open?target=child%3Ak1",
        "target" to "child:k1",
        "publicTitle" to "Famio",
        "publicText" to "Timer läuft seit 14:05",
    )

    @Test
    fun readsWhatTheAppSends() {
        val item = LiveUpdate.fromMap(sleep)!!
        assertEquals("log:l1", item.id)
        assertEquals("Lena schläft", item.title)
        assertEquals("seit 14:05", item.subtitle)
        assertEquals("child:k1", item.target)
        assertEquals("Famio", item.publicTitle)
        assertEquals("Timer läuft seit 14:05", item.publicText)
        // Counts up from the start.
        assertFalse(item.countsDown)
        assertEquals(1_800_000_000_000L, item.whenMs)
    }

    @Test
    fun aKitchenTimerCountsDownToItsEnd() {
        // Dart sends small numbers as Int.
        val item = LiveUpdate.fromMap(
            sleep + mapOf("id" to "cook:0", "start" to 1000, "end" to 601_000, "stale" to 601_000),
        )!!
        assertTrue(item.countsDown)
        assertEquals(601_000L, item.whenMs)
        // An end before the start is none.
        assertFalse(LiveUpdate.fromMap(sleep + mapOf("end" to 5L))!!.countsDown)
    }

    @Test
    fun endsByItselfAtItsStaleTime() {
        val item = LiveUpdate.fromMap(sleep)!!
        assertEquals(43_200_000L, item.timeoutAfter(1_800_000_000_000L))
        // Late: still a minute, then it goes.
        assertEquals(LiveUpdate.MIN_TIMEOUT, item.timeoutAfter(1_900_000_000_000L))
        // Without one: twelve hours after the start.
        val old = LiveUpdate.fromMap(sleep - "stale")!!
        assertEquals(1_800_043_200_000L, old.stale)
    }

    @Test
    fun oneNotificationPerThing() {
        val item = LiveUpdate.fromMap(sleep)!!
        assertEquals("log:l1", LiveUpdate.idOfTag(item.tag))
        assertNull(LiveUpdate.idOfTag("other"))
        assertNull(LiveUpdate.idOfTag(null))
        assertNull(LiveUpdate.idOfTag(LiveUpdate.tagOf("")))
        val other = LiveUpdate.fromMap(sleep + ("id" to "log:l2"))!!
        assertTrue(item.tag != other.tag)
    }

    @Test
    fun nothingWithoutIdTitleOrStart() {
        assertNull(LiveUpdate.fromMap(sleep - "id"))
        assertNull(LiveUpdate.fromMap(sleep + ("id" to "")))
        assertNull(LiveUpdate.fromMap(sleep - "title"))
        assertNull(LiveUpdate.fromMap(sleep - "start"))
        // A missing target opens Famio where it was.
        assertNull(LiveUpdate.fromMap(sleep + ("target" to ""))!!.target)
    }

    @Test
    fun promotionUsesAndroidsExtra() {
        assertEquals("android.requestPromotedOngoing", LiveUpdates.EXTRA_PROMOTE)
    }
}
