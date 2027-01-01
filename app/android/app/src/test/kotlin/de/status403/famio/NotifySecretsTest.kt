package de.status403.famio

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The access of the notification service, and how it ends (#718). */
class NotifySecretsTest {
    @Test
    fun anEndedTokenIsForgotten() {
        val secure = FakePrefs(mapOf("url" to "https://famio.example.de/", "token" to "old"))
        assertTrue(NotifySecrets.forget(secure, "old"))
        assertNull(secure.getString("token", null))
        assertEquals("https://famio.example.de/", secure.getString("url", null))
    }

    @Test
    fun aNewerOneFromTheAppStays() {
        val secure = FakePrefs(mapOf("token" to "old"))
        NotifySecrets.save(secure, "https://famio.example.de/", "new", null)
        assertFalse(NotifySecrets.forget(secure, "old"))
        assertEquals("new", secure.getString("token", null))
    }
}
