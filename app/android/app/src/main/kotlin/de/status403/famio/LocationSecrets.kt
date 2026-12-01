package de.status403.famio

import android.content.Context
import android.content.SharedPreferences

/** Secrets needed by the native background location service.
 *
 * Diagnostics and the enabled switch stay in ordinary preferences; the
 * bearer token, server address and certificate pin are encrypted with an
 * Android Keystore-backed key (see [SecurePrefs]).
 */
object LocationSecrets {
    private const val PREFS = "famio_location_secrets"

    /** Positions not yet confirmed by the server (see [FixQueue]). */
    const val PENDING = "pending"
    private val keys = listOf("url", "token", "pin", "device")

    fun prefs(context: Context) = SecurePrefs.open(context, PREFS)

    fun migrate(context: Context) = SecurePrefs.move(
        context.getSharedPreferences(LocationService.PREFS, Context.MODE_PRIVATE),
        prefs(context),
        keys,
    )

    /**
     * Keeps the access the app hands over; false if it did not reach the
     * disk (then sharing must not start: after a restart the service would
     * find no token and stay off without a word, #621). Positions buffered
     * for another server or account go unless [keepPending].
     */
    fun save(
        secure: SharedPreferences,
        url: String?,
        token: String?,
        pin: String?,
        device: String?,
        keepPending: Boolean,
    ): Boolean =
        secure.edit()
            .putString("url", url)
            .putString("token", token)
            .putString("pin", pin)
            .putString("device", device)
            .apply { if (!keepPending) remove(PENDING) }
            .commit()

    fun clear(context: Context) = prefs(context).edit().clear().apply()
}
