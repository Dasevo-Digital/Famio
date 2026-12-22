package de.status403.famio

import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.os.Build
import android.os.Bundle
import android.service.notification.StatusBarNotification

/**
 * Famio's notifications as one bundle of its own (#667).
 *
 * Several without a group are bundled by Android itself, and a tap on that
 * bundle only starts the app, whichever line was hit. Famio's own bundle
 * has a summary whose tap opens [TARGET]: the app then opens what they are
 * all about, or shows them to choose from. Unfolded, each still opens what
 * it is about. An emergency, a ringing phone and whatever runs right now
 * stay out of it, so a tap on them always means just them.
 */
object NoticeBundle {
    const val GROUP = "famio"

    /** What tapping the bundle opens in the app (`NoticeTarget.shown`). */
    const val TARGET = "page:shown"

    /** The summary: told apart by its tag, whatever number a reminder has. */
    private const val TAG = "famio-bundle"
    private const val ID = 1
    private const val EXTRA_TARGET = "de.status403.famio.TARGET"

    /** Puts a notification that opens [target] into the bundle; then [posted]. */
    fun join(builder: Notification.Builder, target: String?): Notification.Builder =
        builder.setGroup(GROUP).addExtras(Bundle().apply { putString(EXTRA_TARGET, target) })

    /** The notifications [ids] are out: from the second one on they are a bundle. */
    fun posted(context: Context, vararg ids: Int) = update(context, posted = ids.toSet())

    /** The notification [id] was taken back; the last one takes the summary along. */
    fun removed(context: Context, id: Int) = update(context, removed = setOf(id))

    private fun update(
        context: Context,
        posted: Set<Int> = emptySet(),
        removed: Set<Int> = emptySet(),
    ) {
        val manager = manager(context)
        val shown = shown(manager)
        // Just posted or taken back, the list may not know it yet.
        when (summary(shown.map { it.id }.toSet(), posted, removed)) {
            Summary.SHOW -> manager.notify(TAG, ID, build(context, manager, shown))
            Summary.REMOVE -> manager.cancel(TAG, ID)
            Summary.KEEP -> Unit
        }
    }

    internal enum class Summary { SHOW, REMOVE, KEEP }

    /**
     * What becomes of the summary with [shown] out. A single one needs none
     * (Android shows it as it is), but taking the summary away would take
     * that one along.
     */
    internal fun summary(shown: Set<Int>, posted: Set<Int>, removed: Set<Int>): Summary {
        val now = shown + posted - removed
        return when {
            now.isEmpty() -> Summary.REMOVE
            now.size == 1 || posted.isEmpty() -> Summary.KEEP
            else -> Summary.SHOW
        }
    }

    /** Those in the bundle now, the newest first, for the app to choose from. */
    fun list(context: Context): List<Map<String, Any?>> = shown(manager(context))
        .sortedByDescending { it.notification.`when` }
        .map {
            val extras = it.notification.extras
            mapOf(
                "id" to it.id,
                "title" to (extras.getCharSequence(Notification.EXTRA_TITLE)?.toString() ?: ""),
                "text" to (extras.getCharSequence(Notification.EXTRA_TEXT)?.toString() ?: ""),
                "at" to it.notification.`when`,
                "target" to extras.getString(EXTRA_TARGET),
            )
        }

    /** The app opened what [ids] are about: they leave the shade. */
    fun take(context: Context, ids: List<Int>) {
        val manager = manager(context)
        for (id in ids) manager.cancel(id)
        update(context, removed = ids.toSet())
    }

    /**
     * As if [id] had been tapped in the shade: for one shown by the
     * plugin, which alone knows what it opens.
     */
    fun tap(context: Context, id: Int) {
        val notice = shown(manager(context)).firstOrNull { it.id == id } ?: return
        try {
            notice.notification.contentIntent?.send()
        } catch (e: PendingIntent.CanceledException) {
            return
        }
        take(context, listOf(id))
    }

    private fun shown(manager: NotificationManager): List<StatusBarNotification> = runCatching {
        manager.activeNotifications.filter {
            it.notification.group == GROUP && it.tag == null
        }
    }.getOrDefault(emptyList())

    private fun build(
        context: Context,
        manager: NotificationManager,
        shown: List<StatusBarNotification>,
    ): Notification {
        val open = PendingIntent.getActivity(
            context,
            // No other notification of Famio has a negative number.
            -1,
            MainActivity.openIntent(context, TARGET),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val channel = channel(manager, shown)
        return builder(context, channel)
            .setContentIntent(open)
            // Tapped it stays with those not opened yet.
            .setAutoCancel(false)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setPublicVersion(builder(context, channel).build())
            .build()
    }

    private fun builder(context: Context, channel: String): Notification.Builder {
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            // The notification itself rings or not, never the bundle.
            Notification.Builder(context, channel)
                .setGroupAlertBehavior(Notification.GROUP_ALERT_CHILDREN)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
        }
        return builder
            .setSmallIcon(R.drawable.ic_launcher_monochrome)
            .setContentTitle("Famio")
            .setContentText(context.getString(R.string.notices_several))
            .setGroup(GROUP)
            .setGroupSummary(true)
    }

    /**
     * The channel of the most important one in the bundle: it is not
     * switched off (else that one were not out), and the bundle stands
     * where that one would.
     */
    private fun channel(manager: NotificationManager, shown: List<StatusBarNotification>): String {
        if (Build.VERSION.SDK_INT < 26) return ""
        return shown.mapNotNull { manager.getNotificationChannel(it.notification.channelId) }
            .maxByOrNull { it.importance }?.id
            ?: manager.notificationChannels
                .firstOrNull { it.importance != NotificationManager.IMPORTANCE_NONE }?.id
            ?: ReminderAlarms.CHANNEL
    }

    private fun manager(context: Context) =
        context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
}
