package de.status403.famio

import org.json.JSONArray
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Arrivals the location service shows itself (#659): see [PlaceAlert]. */
class PlaceAlertTest {
    @Test
    fun theServerSaysWhichAreSilent() {
        val alerts = PlaceAlert.read(
            JSONArray(
                """[
                {"id":"0000abc1-x","text":"Mia ist zu Hause","at":1800000000000,"quiet":true},
                {"id":"0000abc2-x","text":"Mia ist unterwegs","at":1800000001000}
                ]""",
            ),
        )
        assertEquals(listOf(true, false), alerts.map { it.quiet })
        assertEquals("Mia ist zu Hause", alerts.first().text)
        assertEquals(1_800_000_000_000L, alerts.first().at)
        assertEquals(0xabc, alerts.first().notificationId)
    }

    @Test
    fun olderServersRingAsBefore() {
        val alert = PlaceAlert.read(JSONArray("""[{"id":"a","text":"Mia ist da"}]""")).single()
        assertFalse(alert.quiet)
    }

    @Test
    fun brokenOnesAreLeftOut() {
        assertTrue(PlaceAlert.read(null).isEmpty())
        val alerts = PlaceAlert.read(JSONArray("""["x",{"id":"a"},{"text":"b"},{"id":"c","text":"d"}]"""))
        assertEquals(listOf("c"), alerts.map { it.id })
    }
}
