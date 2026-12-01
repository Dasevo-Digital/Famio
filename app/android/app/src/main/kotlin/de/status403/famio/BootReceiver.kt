package de.status403.famio

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/** Starts location sharing and notifications again after a restart or an app update. */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        // After an update the emergency widgets get the button that starts
        // the alarm again (see MainActivity.isOwnSos).
        MainActivity.refreshSosWidgets(context)
        // Planned reminders: the system forgot their alarms (#609).
        runCatching { ReminderAlarms.rearm(context) }
        // "Famio heute" of an older Famio: its rows into the encrypted store.
        runCatching {
            WidgetData.migrate(context)
            FamioWidgetProvider.show(context, WidgetData.ids(context))
        }
        val prefs = context.getSharedPreferences(LocationService.PREFS, Context.MODE_PRIVATE)
        if (prefs.getBoolean("enabled", false)) {
            try {
                LocationService.start(context)
            } catch (e: Exception) {
                // Not allowed right now (e.g. background start restrictions);
                // the app starts it again when opened.
            }
        }
        val notify = context.getSharedPreferences(NotifyService.PREFS, Context.MODE_PRIVATE)
        if (notify.getBoolean("enabled", false)) {
            try {
                NotifyService.start(context)
            } catch (e: Exception) {
                // As above: the app starts it again when opened.
            }
        }
    }
}
