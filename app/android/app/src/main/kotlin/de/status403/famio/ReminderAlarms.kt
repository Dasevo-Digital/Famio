package de.status403.famio

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.os.Build
import org.json.JSONObject

/**
 * Famio's planned reminders on Android (#609).
 *
 * The notification plugin keeps what it plans – title and text, e.g. a
 * child's name and a medicine – in plain preferences, so it can plan again
 * after a restart. Here they stay in [SecurePrefs] instead; the alarm only
 * carries the number, and [ReminderReceiver] builds the notification when
 * it is due.
 */
object ReminderAlarms {
    private const val PREFS = "famio_reminders"
    const val CHANNEL = "reminders"
    private const val ACTION = "de.status403.famio.REMINDER"
    private const val EXTRA_ID = "id"

    fun prefs(context: Context) = SecurePrefs.open(context, PREFS)

    /** Plans [reminder]; false if it did not reach the disk (then nothing is planned). */
    fun schedule(context: Context, reminder: Reminder): Boolean {
        if (!ReminderStore(prefs(context)).put(reminder)) return false
        arm(context, reminder)
        return true
    }

    fun cancel(context: Context, id: Int) {
        alarms(context).cancel(pending(context, id))
        ReminderStore(prefs(context)).remove(id)
        notifications(context).cancel(id)
        NoticeBundle.removed(context, id)
    }

    /** Forgets all planned ones (signing out); shown ones stay to the app. */
    fun cancelAll(context: Context) {
        val store = ReminderStore(prefs(context))
        for (r in store.all()) alarms(context).cancel(pending(context, r.id))
        store.clear()
    }

    /** After a restart or an update the system has forgotten the alarms. */
    fun rearm(context: Context) {
        for (r in ReminderStore(prefs(context)).all()) arm(context, r)
    }

    /** Shows the reminder with [id] if it is still planned. */
    fun show(context: Context, id: Int) {
        val store = ReminderStore(prefs(context))
        val r = store.get(id) ?: return
        store.remove(id)
        val manager = notifications(context)
        if (Build.VERSION.SDK_INT >= 26 && manager.getNotificationChannel(CHANNEL) == null) {
            // Usually made by the app already, in its language.
            manager.createNotificationChannel(
                NotificationChannel(
                    CHANNEL,
                    context.getString(R.string.channel_reminders),
                    NotificationManager.IMPORTANCE_HIGH,
                ).apply { description = context.getString(R.string.channel_reminders_description) },
            )
        }
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            Notification.Builder(context, CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context).setPriority(Notification.PRIORITY_HIGH)
        }
        val open = PendingIntent.getActivity(
            context,
            id,
            r.target?.let { MainActivity.openIntent(context, it) }
                ?: Intent(context, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        manager.notify(
            id,
            NoticeBundle.join(builder, r.target)
                .setSmallIcon(R.drawable.ic_launcher_monochrome)
                .setContentTitle(r.title)
                .setContentText(r.body)
                .setStyle(Notification.BigTextStyle().bigText(r.body))
                .setContentIntent(open)
                .setAutoCancel(true)
                // Lock screen shows only "Famio", not e.g. a child's check-up.
                .setVisibility(Notification.VISIBILITY_PRIVATE)
                .setCategory(Notification.CATEGORY_REMINDER)
                .build(),
        )
        NoticeBundle.posted(context, id)
    }

    private fun arm(context: Context, r: Reminder) {
        val alarms = alarms(context)
        val exact = r.exact && (Build.VERSION.SDK_INT < 31 || alarms.canScheduleExactAlarms())
        val pending = pending(context, r.id)
        if (exact) {
            alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, r.at, pending)
        } else {
            alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, r.at, pending)
        }
    }

    private fun pending(context: Context, id: Int) = PendingIntent.getBroadcast(
        context,
        id,
        Intent(context, ReminderReceiver::class.java).setAction(ACTION).putExtra(EXTRA_ID, id),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    private fun alarms(context: Context) =
        context.getSystemService(Context.ALARM_SERVICE) as AlarmManager

    private fun notifications(context: Context) =
        context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    internal fun idOf(intent: Intent): Int? =
        if (intent.action == ACTION && intent.hasExtra(EXTRA_ID)) intent.getIntExtra(EXTRA_ID, 0) else null
}

/** One planned reminder: when, what it says, what tapping it opens. */
data class Reminder(
    val id: Int,
    val at: Long,
    val title: String,
    val body: String,
    val target: String? = null,
    val exact: Boolean = true,
) {
    fun toJson(): String = JSONObject()
        .put("at", at)
        .put("title", title)
        .put("body", body)
        .put("target", target ?: JSONObject.NULL)
        .put("exact", exact)
        .toString()

    companion object {
        fun fromJson(id: Int, json: String): Reminder? = runCatching {
            val o = JSONObject(json)
            Reminder(
                id = id,
                at = o.getLong("at"),
                title = o.optString("title"),
                body = o.optString("body"),
                target = if (o.isNull("target")) null else o.optString("target"),
                exact = o.optBoolean("exact", true),
            )
        }.getOrNull()
    }
}

/** The planned reminders in [prefs] (encrypted, see [ReminderAlarms.prefs]). */
class ReminderStore(private val prefs: SharedPreferences) {
    /** False if it did not reach the disk. */
    fun put(r: Reminder): Boolean = prefs.edit().putString(key(r.id), r.toJson()).commit()

    fun get(id: Int): Reminder? = prefs.getString(key(id), null)?.let { Reminder.fromJson(id, it) }

    fun remove(id: Int) {
        prefs.edit().remove(key(id)).apply()
    }

    fun all(): List<Reminder> = prefs.all.mapNotNull { (k, v) ->
        val id = k.removePrefix("r").toIntOrNull()
        if (!k.startsWith("r") || id == null || v !is String) null else Reminder.fromJson(id, v)
    }

    fun clear() {
        prefs.edit().clear().apply()
    }

    private fun key(id: Int) = "r$id"
}

/** Shows a planned reminder when its alarm goes off (see [ReminderAlarms]). */
class ReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val id = ReminderAlarms.idOf(intent) ?: return
        ReminderAlarms.show(context, id)
    }
}
