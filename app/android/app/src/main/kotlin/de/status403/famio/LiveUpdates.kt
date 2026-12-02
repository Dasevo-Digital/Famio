package de.status403.famio

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle

/**
 * What runs right now – a child's sleep, a kitchen timer, the own way –
 * as a Live Update (#629): on Android 16 a promoted ongoing notification
 * (a chip in the status bar, on top of the lock screen), before that an
 * ordinary ongoing notification on its own channel.
 *
 * The app posts, changes and ends them while it runs (see the app's
 * `LiveActivities`). Their clock counts by itself (a chronometer), and each
 * ends by itself at [LiveUpdate.stale], also when Famio is not running.
 * The lock screen shows only the neutral [LiveUpdate.publicTitle] and
 * [LiveUpdate.publicText], as with Famio's other notifications.
 */
object LiveUpdates {
    const val CHANNEL = "live"

    /** All share one id; the tag tells them apart. */
    private const val ID = 4731

    fun show(context: Context, item: LiveUpdate): Boolean {
        if (!allowed(context)) return false
        channel(context)
        val now = System.currentTimeMillis()
        val open = PendingIntent.getActivity(
            context,
            item.requestCode,
            item.target?.let { MainActivity.openIntent(context, it) }
                ?: Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val public = clock(builder(context), item)
            .setContentTitle(item.publicTitle)
            .setContentText(item.publicText)
            .build()
        val notification = clock(builder(context), item)
            .setContentTitle(item.title)
            .setContentText(item.subtitle)
            .setContentIntent(open)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(item.category)
            // The lock screen shows only "Famio – Timer läuft seit 14:05".
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setPublicVersion(public)
            .apply {
                if (Build.VERSION.SDK_INT >= 26) setTimeoutAfter(item.timeoutAfter(now))
                // Android 16: shown as a Live Update, if the user allows it.
                addExtras(Bundle().apply { putBoolean(EXTRA_PROMOTE, true) })
            }
            .build()
        manager(context).notify(item.tag, ID, notification)
        return true
    }

    fun end(context: Context, id: String) {
        manager(context).cancel(LiveUpdate.tagOf(id), ID)
    }

    fun endAll(context: Context) {
        for (id in active(context)) end(context, id)
    }

    /** The ids of those shown now (gone: swiped away, or timed out). */
    fun active(context: Context): List<String> = runCatching {
        manager(context).activeNotifications.mapNotNull {
            if (it.id == ID) LiveUpdate.idOfTag(it.tag) else null
        }
    }.getOrDefault(emptyList())

    /** False if notifications, or this channel, are switched off for Famio. */
    fun allowed(context: Context): Boolean {
        val manager = manager(context)
        if (!manager.areNotificationsEnabled()) return false
        if (Build.VERSION.SDK_INT >= 26) {
            val channel = manager.getNotificationChannel(CHANNEL)
            if (channel != null && channel.importance == NotificationManager.IMPORTANCE_NONE) return false
        }
        return true
    }

    /** In Famio's language; the name follows when it changes. */
    private fun channel(context: Context) {
        if (Build.VERSION.SDK_INT < 26) return
        manager(context).createNotificationChannel(
            NotificationChannel(
                CHANNEL,
                context.getString(R.string.channel_live),
                // Not MIN, which Android never promotes; no sound, it only
                // shows what runs.
                NotificationManager.IMPORTANCE_DEFAULT,
            ).apply {
                description = context.getString(R.string.channel_live_description)
                setSound(null, null)
                enableVibration(false)
                setShowBadge(false)
            },
        )
    }

    private fun builder(context: Context): Notification.Builder =
        if (Build.VERSION.SDK_INT >= 26) {
            Notification.Builder(context, CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
        }.setSmallIcon(R.drawable.ic_launcher_monochrome)

    /** The clock that counts by itself: up from the start, or down to the end. */
    private fun clock(builder: Notification.Builder, item: LiveUpdate) = builder
        .setUsesChronometer(true)
        .setChronometerCountDown(item.countsDown)
        .setWhen(item.whenMs)
        .setShowWhen(true)

    private fun manager(context: Context) =
        context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    /**
     * Android's request to promote an ongoing notification
     * (`Notification.EXTRA_REQUEST_PROMOTED_ONGOING`, Android 16); older
     * versions ignore it.
     */
    internal const val EXTRA_PROMOTE = "android.requestPromotedOngoing"
}

/** One thing that runs, as the app sends it on `famio/live`. */
data class LiveUpdate(
    val id: String,
    val look: String,
    val title: String,
    val subtitle: String,
    val start: Long,
    val end: Long?,
    val stale: Long,
    val target: String?,
    val publicTitle: String,
    val publicText: String,
) {
    /** Counts down to [end] (a kitchen timer, the arrival), else up from [start]. */
    val countsDown: Boolean get() = end != null
    val whenMs: Long get() = end ?: start
    val tag: String get() = tagOf(id)

    /** Its own tap target per thing, so the intents stay apart. */
    val requestCode: Int get() = 4700 + (id.hashCode() and 0xfff)

    val category: String
        get() = when (look) {
            "sos" -> Notification.CATEGORY_STATUS
            "trip" -> Notification.CATEGORY_NAVIGATION
            else -> if (countsDown) Notification.CATEGORY_PROGRESS else Notification.CATEGORY_STATUS
        }

    /** How long until it ends by itself: at its stale time, at least in a minute. */
    fun timeoutAfter(now: Long): Long = (stale - now).coerceAtLeast(MIN_TIMEOUT)

    companion object {
        private const val TAG = "famio-live:"
        const val MIN_TIMEOUT = 60_000L

        fun tagOf(id: String) = TAG + id

        fun idOfTag(tag: String?): String? =
            if (tag != null && tag.startsWith(TAG) && tag.length > TAG.length) tag.removePrefix(TAG) else null

        /** Null without an id, a title or a start. */
        fun fromMap(map: Map<*, *>): LiveUpdate? {
            val id = map["id"] as? String ?: return null
            val title = map["title"] as? String ?: return null
            val start = (map["start"] as? Number)?.toLong() ?: return null
            if (id.isEmpty()) return null
            val end = (map["end"] as? Number)?.toLong()?.takeIf { it > start }
            return LiveUpdate(
                id = id,
                look = map["look"] as? String ?: "timer",
                title = title,
                subtitle = map["subtitle"] as? String ?: "",
                start = start,
                end = end,
                stale = (map["stale"] as? Number)?.toLong() ?: (start + 12 * 3_600_000L),
                target = (map["target"] as? String)?.takeIf { it.isNotEmpty() },
                publicTitle = map["publicTitle"] as? String ?: "Famio",
                publicText = map["publicText"] as? String ?: "",
            )
        }
    }
}
