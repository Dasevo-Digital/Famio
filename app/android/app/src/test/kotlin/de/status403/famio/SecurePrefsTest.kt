package de.status403.famio

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The token of the own push and of location sharing leave plain text. */
class SecurePrefsTest {
    @Test
    fun movesTheSecretsAndKeepsTheSwitches() {
        // As Famio 2.0.62 left them in famio_notify.
        val plain = FakePrefs(
            mapOf(
                "enabled" to true,
                "details" to false,
                "last" to 42L,
                "url" to "https://famio.example.de/",
                "token" to "notify-token",
                "pin" to "AB:CD",
            ),
        )
        val secure = FakePrefs()
        SecurePrefs.move(plain, secure, listOf("url", "token", "pin"))
        assertEquals("notify-token", secure.getString("token", null))
        assertEquals("https://famio.example.de/", secure.getString("url", null))
        assertEquals("AB:CD", secure.getString("pin", null))
        assertFalse(plain.contains("token"))
        assertFalse(plain.contains("url"))
        assertFalse(plain.contains("pin"))
        assertTrue(plain.getBoolean("enabled", false))
        assertEquals(42L, plain.getLong("last", -1))
    }

    @Test
    fun aNewerSecretIsNotOverwritten() {
        val plain = FakePrefs(mapOf("token" to "old"))
        val secure = FakePrefs(mapOf("token" to "new"))
        SecurePrefs.move(plain, secure, listOf("token"))
        assertEquals("new", secure.getString("token", null))
        assertFalse(plain.contains("token"))
    }

    @Test
    fun aFailedWriteKeepsThePlainCopyForTheNextStart() {
        // #607: full storage or a keystore error while moving.
        val plain = FakePrefs(
            mapOf(
                "enabled" to true,
                "url" to "https://famio.example.de/",
                "token" to "notify-token",
                "pin" to "AB:CD",
            ),
        )
        val secure = FakePrefs(failWrites = true)
        val moved = SecurePrefs.move(plain, secure, listOf("url", "token", "pin"))
        assertEquals("notify-token", plain.getString("token", null))
        assertEquals("https://famio.example.de/", plain.getString("url", null))
        assertEquals("AB:CD", plain.getString("pin", null))
        assertEquals("notify-token", plain.disk["token"])
        assertTrue(secure.disk.isEmpty())
        assertFalse(moved)

        // The next start, in the same process: the failed commit left the
        // values in memory only; they reach the disk before the plain copy goes.
        secure.failWrites = false
        assertTrue(SecurePrefs.move(plain, secure, listOf("url", "token", "pin")))
        assertEquals("notify-token", secure.disk["token"])
        assertEquals("https://famio.example.de/", secure.disk["url"])
        assertEquals("AB:CD", secure.disk["pin"])
        assertFalse(plain.disk.containsKey("token"))
        assertEquals(true, plain.disk["enabled"])
    }

    @Test
    fun aPlainCopyThatStaysGoesNextTime() {
        val plain = FakePrefs(mapOf("token" to "notify-token"), failWrites = true)
        val secure = FakePrefs()
        val moved = SecurePrefs.move(plain, secure, listOf("token"))
        assertEquals("notify-token", secure.disk["token"])
        assertEquals("notify-token", plain.disk["token"])
        assertFalse(moved)
        // After a restart the plain copy is read from disk again.
        val restarted = FakePrefs(plain.disk)
        assertTrue(SecurePrefs.move(restarted, secure, listOf("token")))
        assertFalse(restarted.disk.containsKey("token"))
        assertEquals("notify-token", secure.disk["token"])
    }

    @Test
    fun theAccessFromTheAppSaysWhetherItIsOnDisk() {
        val broken = FakePrefs(failWrites = true)
        assertFalse(NotifySecrets.save(broken, "https://famio.example.de/", "notify-token", "AB:CD"))
        assertTrue(broken.disk.isEmpty())
        val secure = FakePrefs()
        assertTrue(NotifySecrets.save(secure, "https://famio.example.de/", "notify-token", "AB:CD"))
        assertEquals("notify-token", secure.disk["token"])
        assertEquals("https://famio.example.de/", secure.disk["url"])
        assertEquals("AB:CD", secure.disk["pin"])
    }

    @Test
    fun theLocationAccessSaysWhetherItIsOnDisk() {
        val broken = FakePrefs(mapOf("pending" to "[]"), failWrites = true)
        assertFalse(
            LocationSecrets.save(broken, "https://famio.example.de/", "loc-token", "AB:CD", "Pixel", keepPending = false),
        )
        assertFalse(broken.disk.containsKey("token"))
        val secure = FakePrefs(mapOf("pending" to "[1]"))
        assertTrue(
            LocationSecrets.save(secure, "https://famio.example.de/", "loc-token", "AB:CD", "Pixel", keepPending = true),
        )
        assertEquals("loc-token", secure.disk["token"])
        assertEquals("Pixel", secure.disk["device"])
        assertEquals("[1]", secure.disk["pending"])
        assertTrue(
            LocationSecrets.save(secure, "https://other.example.de/", "other", null, "Pixel", keepPending = false),
        )
        assertFalse(secure.disk.containsKey("pending"))
    }

    @Test
    fun nothingToMove() {
        val plain = FakePrefs(mapOf("enabled" to true))
        val secure = FakePrefs()
        assertTrue(SecurePrefs.move(plain, secure, listOf("url", "token", "pin")))
        assertTrue(secure.values.isEmpty())
        assertEquals(mapOf<String, Any?>("enabled" to true), plain.values)
    }
}
