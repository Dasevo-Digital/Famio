package de.status403.famio

import android.Manifest
import android.app.Activity
import android.content.ContentUris
import android.content.pm.PackageManager
import android.database.ContentObserver
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.CalendarContract
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneOffset
import java.util.concurrent.Executors

/**
 * The calendars of this phone (`famio/device_calendar`, #691), read only.
 * For the family's server Dart gets nothing but times: `busy` does not even
 * ask Android for what the appointments are called. `events` with their
 * titles is for Famio without a server, where nothing leaves the phone.
 */
class DeviceCalendar(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "famio/device_calendar")
    private val main = Handler(Looper.getMainLooper())

    /** A large calendar takes a moment: not on the main thread. */
    private val reader = Executors.newSingleThreadExecutor()
    private var pending: MethodChannel.Result? = null
    private var observing = false

    private val observer = object : ContentObserver(main) {
        override fun onChange(selfChange: Boolean) {
            channel.invokeMethod("changed", null)
        }
    }

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "granted" -> result.success(granted())
                "request" -> request(result)
                "calendars" -> read(result) { calendars() }
                "busy", "events" -> {
                    val ids = call.argument<List<String>>("calendars").orEmpty()
                        .mapNotNull { it.toLongOrNull() }
                    val from = (call.argument<Number>("from") ?: 0).toLong()
                    val to = (call.argument<Number>("to") ?: 0).toLong()
                    val titles = call.method == "events"
                    read(result) { times(ids, from, to, titles) }
                }
                else -> result.notImplemented()
            }
        }
    }

    /** The activity goes. */
    fun dispose() {
        if (observing) activity.contentResolver.unregisterContentObserver(observer)
        observing = false
        reader.shutdown()
    }

    /** From [MainActivity.onRequestPermissionsResult]; true if it was this one's. */
    fun onPermissionResult(requestCode: Int): Boolean {
        if (requestCode != REQUEST) return false
        pending?.success(granted())
        pending = null
        return true
    }

    private fun granted() =
        activity.checkSelfPermission(Manifest.permission.READ_CALENDAR) ==
            PackageManager.PERMISSION_GRANTED

    /** Refused twice, Android answers without asking: Dart points to the settings. */
    private fun request(result: MethodChannel.Result) {
        if (granted()) return result.success(true)
        if (pending != null) return result.error("busy", null, null)
        pending = result
        activity.requestPermissions(arrayOf(Manifest.permission.READ_CALENDAR), REQUEST)
    }

    private fun read(result: MethodChannel.Result, query: () -> List<Map<String, Any>>) {
        if (!granted()) return result.error("denied", null, null)
        observe()
        reader.execute {
            val answer = runCatching(query)
            main.post {
                answer.fold(result::success) { e ->
                    // Taken back this moment, or a calendar store in trouble.
                    val code = if (e is SecurityException) "denied" else "unreadable"
                    result.error(code, null, null)
                }
            }
        }
    }

    private fun observe() {
        if (observing) return
        observing = runCatching {
            activity.contentResolver.registerContentObserver(
                CalendarContract.CONTENT_URI,
                true,
                observer,
            )
        }.isSuccess
    }

    private fun calendars(): List<Map<String, Any>> {
        val columns = arrayOf(
            CalendarContract.Calendars._ID,
            CalendarContract.Calendars.CALENDAR_DISPLAY_NAME,
            CalendarContract.Calendars.ACCOUNT_NAME,
        )
        val found = mutableListOf<Map<String, Any>>()
        activity.contentResolver.query(
            CalendarContract.Calendars.CONTENT_URI,
            columns,
            null,
            null,
            null,
        )?.use { c ->
            while (c.moveToNext()) {
                found += mapOf(
                    "id" to c.getLong(0).toString(),
                    "name" to c.getString(1).orEmpty(),
                    "account" to c.getString(2).orEmpty(),
                )
            }
        }
        return found
    }

    private fun times(
        ids: List<Long>,
        from: Long,
        to: Long,
        titles: Boolean,
    ): List<Map<String, Any>> {
        if (ids.isEmpty() || to <= from) return emptyList()
        val range: Uri = CalendarContract.Instances.CONTENT_URI.buildUpon()
            .also { ContentUris.appendId(it, from) }
            .also { ContentUris.appendId(it, to) }
            .build()
        val columns = listOfNotNull(
            CalendarContract.Instances.BEGIN,
            CalendarContract.Instances.END,
            CalendarContract.Instances.ALL_DAY,
            CalendarContract.Instances.AVAILABILITY,
            CalendarContract.Instances.STATUS,
            CalendarContract.Instances.SELF_ATTENDEE_STATUS,
            if (titles) CalendarContract.Instances.TITLE else null,
        ).toTypedArray()
        val found = mutableListOf<Map<String, Any>>()
        activity.contentResolver.query(
            range,
            columns,
            // Only numbers, made from the ids above.
            "${CalendarContract.Instances.CALENDAR_ID} IN (${ids.joinToString(",")})",
            null,
            "${CalendarContract.Instances.BEGIN} ASC",
        )?.use { c ->
            while (c.moveToNext() && found.size < MAX_ENTRIES) {
                val entry = CalendarEntry(
                    begin = c.getLong(0),
                    end = c.getLong(1),
                    allDay = c.getInt(2) == 1,
                    free = c.getInt(3) == CalendarContract.Instances.AVAILABILITY_FREE,
                    cancelled = !c.isNull(4) &&
                        c.getInt(4) == CalendarContract.Instances.STATUS_CANCELED,
                    declined = c.getInt(5) ==
                        CalendarContract.Attendees.ATTENDEE_STATUS_DECLINED,
                )
                // Without a server the owner sees all of it, also what takes
                // no time from anybody.
                val times = entry.times(alsoFree = titles) ?: continue
                found += if (titles) {
                    times + mapOf("title" to c.getString(6).orEmpty(), "free" to entry.free)
                } else {
                    times
                }
            }
        }
        return found
    }

    private companion object {
        const val REQUEST = 4713

        /** Eight weeks of a full calendar are far below this. */
        const val MAX_ENTRIES = 20_000
    }
}

/** One appointment of Android's calendar, without what it is about. */
data class CalendarEntry(
    val begin: Long,
    val end: Long,
    val allDay: Boolean,
    val free: Boolean = false,
    val cancelled: Boolean = false,
    val declined: Boolean = false,
) {
    /**
     * When it is, for Dart: `start` and `end` in ms, or `first` and `last`
     * day of an all-day one. Null when it keeps nobody busy: cancelled,
     * declined, or marked as free unless [alsoFree].
     */
    fun times(alsoFree: Boolean = false): Map<String, Any>? {
        if (cancelled || declined || (free && !alsoFree)) return null
        if (!allDay) return mapOf("start" to begin, "end" to maxOf(begin, end))
        // Android keeps all-day ones as midnights in UTC, the end after the
        // last day.
        val first = day(begin)
        val last = if (end > begin) day(end - 1) else first
        return mapOf("first" to first.toString(), "last" to last.toString())
    }

    private fun day(ms: Long): LocalDate =
        Instant.ofEpochMilli(ms).atZone(ZoneOffset.UTC).toLocalDate()
}
