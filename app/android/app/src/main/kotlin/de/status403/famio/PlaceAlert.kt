package de.status403.famio

import org.json.JSONArray

/**
 * Someone arrived somewhere or left: the server answers a position report
 * with these, so a sharing phone shows them also with the app closed.
 */
internal data class PlaceAlert(
    val id: String,
    val text: String,
    val at: Long,
    /** In the member's quiet time (set on the server): no sound (#659). */
    val quiet: Boolean,
) {
    /** Same id as the app uses, so it never shows twice. */
    val notificationId: Int
        get() = id.take(7).toIntOrNull(16) ?: id.hashCode()

    companion object {
        /** What tapping one opens in the app, as with those the app shows itself. */
        const val TARGET = "section:location"

        /** Older servers say nothing about the quiet time: loud as before. */
        fun read(alerts: JSONArray?): List<PlaceAlert> =
            (0 until (alerts?.length() ?: 0)).mapNotNull { i ->
                val alert = alerts?.optJSONObject(i) ?: return@mapNotNull null
                val id = alert.optString("id")
                val text = alert.optString("text")
                if (id.isEmpty() || text.isEmpty()) return@mapNotNull null
                PlaceAlert(id, text, alert.optLong("at", 0), alert.optBoolean("quiet"))
            }
    }
}
