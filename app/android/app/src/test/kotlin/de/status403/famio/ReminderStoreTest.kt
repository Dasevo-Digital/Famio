package de.status403.famio

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Famio's planned reminders on Android (#609): see [ReminderAlarms]. */
class ReminderStoreTest {
    private val reminder = Reminder(
        id = 42,
        at = 1_800_000_000_000,
        title = "Fiebersaft für Mia",
        body = "Heute 18:00",
        target = "task:t1",
        exact = false,
    )

    @Test
    fun keepsAndReadsAReminder() {
        val prefs = FakePrefs()
        val store = ReminderStore(prefs)
        assertTrue(store.put(reminder))
        assertEquals(reminder, store.get(42))
        // A restart finds it.
        assertEquals(reminder, ReminderStore(FakePrefs(prefs.disk)).all().single())
    }

    @Test
    fun withoutATargetOrInAnOldFormat() {
        val store = ReminderStore(FakePrefs())
        store.put(reminder.copy(id = 1, target = null, exact = true))
        assertNull(store.get(1)!!.target)
        assertTrue(store.get(1)!!.exact)
        val broken = ReminderStore(FakePrefs(mapOf("r5" to "{nonsense", "other" to "x")))
        assertTrue(broken.all().isEmpty())
        assertNull(broken.get(5))
    }

    @Test
    fun aReminderThatDidNotReachTheDiskSaysSo() {
        val prefs = FakePrefs(failWrites = true)
        assertFalse(ReminderStore(prefs).put(reminder))
        assertTrue(prefs.disk.isEmpty())
    }

    @Test
    fun removesOneOrAll() {
        val store = ReminderStore(FakePrefs())
        store.put(reminder)
        store.put(reminder.copy(id = 43))
        store.remove(42)
        assertEquals(listOf(43), store.all().map { it.id })
        store.clear()
        assertTrue(store.all().isEmpty())
    }
}
