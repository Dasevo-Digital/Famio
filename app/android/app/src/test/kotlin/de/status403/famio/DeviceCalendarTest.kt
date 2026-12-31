package de.status403.famio

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** What Famio learns of the phone's appointments (#691): see [CalendarEntry]. */
class DeviceCalendarTest {
    /** 4 January 2027, midnight UTC. */
    private val monday = 1_799_020_800_000L
    private val hour = 3_600_000L
    private val day = 24 * hour

    @Test
    fun aMeetingIsItsTimes() {
        val entry = CalendarEntry(monday + 9 * hour, monday + 10 * hour, allDay = false)
        assertEquals(
            mapOf("start" to monday + 9 * hour, "end" to monday + 10 * hour),
            entry.times(),
        )
    }

    @Test
    fun allDayOnesAreCalendarDays() {
        assertEquals(
            mapOf("first" to "2027-01-04", "last" to "2027-01-04"),
            CalendarEntry(monday, monday + day, allDay = true).times(),
        )
        assertEquals(
            mapOf("first" to "2027-01-04", "last" to "2027-01-06"),
            CalendarEntry(monday, monday + 3 * day, allDay = true).times(),
        )
        // Some apps leave out the end.
        assertEquals(
            mapOf("first" to "2027-01-04", "last" to "2027-01-04"),
            CalendarEntry(monday, monday, allDay = true).times(),
        )
    }

    @Test
    fun whatKeepsNobodyBusyIsLeftOut() {
        val meeting = CalendarEntry(monday, monday + hour, allDay = false)
        assertNull(meeting.copy(cancelled = true).times())
        assertNull(meeting.copy(declined = true).times())
        assertNull(meeting.copy(free = true).times())
    }

    @Test
    fun withoutAServerTheOwnerSeesFreeOnesToo() {
        val birthday = CalendarEntry(monday, monday + day, allDay = true, free = true)
        assertEquals("2027-01-04", birthday.times(alsoFree = true)?.get("first"))
        assertNull(birthday.copy(cancelled = true).times(alsoFree = true))
        assertNull(birthday.copy(declined = true).times(alsoFree = true))
    }
}
