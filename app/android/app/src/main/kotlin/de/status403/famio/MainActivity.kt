package de.status403.famio

import android.Manifest
import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.LocationManager
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.OpenableColumns
import android.provider.Settings
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Hosts Flutter and the channels `famio/location` (location sharing),
 * `famio/notify` (Famio's own push), `famio/widget` ("Famio heute"),
 * `famio/sos` (emergency button), `famio/live` (what runs right now, #629),
 * `famio/notices` (the bundle of Famio's notifications, #667) and
 * `famio/open_file` (calendar files opened with Famio and text or files
 * shared to Famio from other apps), `famio/backup_folder` (the folder for
 * automatic backups, #711), `famio/privacy` (the app lock) and
 * `famio/device_calendar` ([DeviceCalendar], #691).
 * A FragmentActivity, as the fingerprint dialog of the app lock needs one.
 */
class MainActivity : FlutterFragmentActivity() {
    companion object {
        const val ACTION_SOS = "de.status403.famio.SOS"

        /** A tapped notification of Famio's own push opens what it is about (#385). */
        const val ACTION_OPEN = "de.status403.famio.OPEN"
        private const val EXTRA_TARGET = "de.status403.famio.TARGET"

        fun openIntent(context: Context, target: String) =
            Intent(context, MainActivity::class.java)
                .setAction(ACTION_OPEN)
                .putExtra(EXTRA_TARGET, target)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

        /** "Teilen an Famio": at most this many files of at most 100 MB. */
        private const val MAX_SHARED_FILES = 10
        private const val MAX_SHARED_BYTES = 100L * 1024 * 1024

        private const val SOS_PREFS = "famio_sos_launch"
        private const val EXTRA_SOS_TOKEN = "de.status403.famio.SOS_TOKEN"

        /**
         * A secret of this installation that only Famio's own emergency
         * buttons (widget, tile, shortcut) carry: the activity is open to
         * other apps for sharing, and none of them may start the alarm
         * (#516).
         */
        private fun sosToken(context: Context): String {
            val prefs = context.getSharedPreferences(SOS_PREFS, Context.MODE_PRIVATE)
            prefs.getString("token", null)?.let { return it }
            val bytes = ByteArray(16).also { java.security.SecureRandom().nextBytes(it) }
            val token = bytes.joinToString("") { "%02x".format(it) }
            prefs.edit().putString("token", token).apply()
            return token
        }

        fun sosIntent(context: Context) =
            Intent(context, MainActivity::class.java)
                .setAction(ACTION_SOS)
                .putExtra(EXTRA_SOS_TOKEN, sosToken(context))

        /** Whether [intent] comes from one of Famio's emergency buttons. */
        fun isOwnSos(context: Context, intent: Intent?): Boolean {
            if (intent?.action != ACTION_SOS) return false
            val sent = runCatching { intent.getStringExtra(EXTRA_SOS_TOKEN) }.getOrNull()
                ?: return false
            return java.security.MessageDigest.isEqual(
                sent.toByteArray(),
                sosToken(context).toByteArray(),
            )
        }

        /** Gives the emergency widgets the button with the current secret. */
        fun refreshSosWidgets(context: Context) {
            runCatching {
                val manager = android.appwidget.AppWidgetManager.getInstance(context)
                val ids = manager.getAppWidgetIds(
                    android.content.ComponentName(context, SosWidgetProvider::class.java),
                )
                if (ids.isNotEmpty()) SosWidgetProvider().onUpdate(context, manager, ids)
            }
        }
    }

    private var permissionResult: MethodChannel.Result? = null
    private var sos: SosChannel? = null
    private var scan: ScanChannel? = null
    private var calendar: DeviceCalendar? = null
    private var backupFolder: BackupFolderChannel? = null
    private var openFile: MethodChannel? = null

    /** A calendar file opened with Famio, until Dart takes it. */
    private var pendingFile: Pair<String, ByteArray>? = null

    /** Text and files shared to Famio, until Dart takes them. */
    private var pendingShare: Map<String, Any>? = null

    /** What a notification or a `famio://open` link asks to open, until Dart takes it. */
    private var pendingTarget: String? = null

    /**
     * Reads what other apps hand over, one after the other and off the main
     * thread: a large or slow file must not hold up Famio (#580).
     */
    private val receiver = java.util.concurrent.Executors.newSingleThreadExecutor()

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        // Recreated after the system ended the process, or opened again from
        // the recent apps: the activity gets the intent it was first started
        // with. The emergency or the share it carried was handled back then
        // and must not start the countdown or the sheet once more.
        val flags = intent?.flags ?: 0
        val fromHistory =
            (flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0
        if (savedInstanceState == null && !fromHistory) {
            if (isOwnSos(this, intent)) SosChannel.launchPending = true
            receiveFile(intent)
        }
        addSosShortcut()
        refreshSosWidgets(this)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (isOwnSos(this, intent)) {
            SosChannel.launchPending = true
            sos?.announceLaunch()
        }
        if (receiveFile(intent)) openFile?.invokeMethod("opened", null)
    }

    override fun onDestroy() {
        // Nothing new starts; what is still being read is dropped.
        receiver.shutdown()
        calendar?.dispose()
        backupFolder?.dispose()
        super.onDestroy()
    }

    /**
     * Reads what another app hands to Famio: a calendar file from "Öffnen
     * mit" (VIEW) or "Teilen" (SEND) goes to the import as before; other
     * shared text and files wait in [pendingShare] for the "Teilen an
     * Famio" sheet. Links and notifications are there at once (true);
     * files are read in the background, and Dart hears "opened" when they
     * are ready.
     */
    private fun receiveFile(intent: Intent?): Boolean {
        val action = intent?.action ?: return false
        // Only something to open: Dart checks it and opens nothing else.
        if (action == ACTION_OPEN) {
            pendingTarget = intent.getStringExtra(EXTRA_TARGET)?.take(512)
            return pendingTarget != null
        }
        if (action == Intent.ACTION_VIEW && intent.data?.scheme == "famio") {
            // A link from ntfy names only a stored notification (#578): Dart
            // asks the server what it opens.
            pendingTarget = runCatching {
                intent.data?.getQueryParameter("target")
                    ?: intent.data?.getQueryParameter("notice")?.let { "notice:$it" }
            }.getOrNull()?.take(512)
            return pendingTarget != null
        }
        val uris = when (action) {
            Intent.ACTION_VIEW -> listOfNotNull(intent.data)
            Intent.ACTION_SEND -> listOfNotNull(stream(intent))
            Intent.ACTION_SEND_MULTIPLE -> streams(intent)
            else -> return false
        }.filter(::fromOtherApp)
        val text = intent.getStringExtra(Intent.EXTRA_TEXT).orEmpty()
        val subject = intent.getStringExtra(Intent.EXTRA_SUBJECT).orEmpty()
        if (uris.isEmpty()) {
            if (action == Intent.ACTION_VIEW || text.isBlank()) return false
            pendingShare = mapOf(
                "text" to text,
                "subject" to subject,
                "files" to emptyList<Map<String, String>>(),
            )
            return true
        }
        val type = intent.type
        receiver.execute {
            val received = runCatching { receiveStreams(action, uris, type, text, subject) }
                .getOrNull()
            if (received != null) {
                runOnUiThread {
                    if (isDestroyed) return@runOnUiThread
                    received()
                    openFile?.invokeMethod("opened", null)
                }
            }
        }
        return false
    }

    /**
     * Reads [uris] (background thread); what to keep, to run on the main
     * thread, or null for nothing.
     */
    private fun receiveStreams(
        action: String,
        uris: List<Uri>,
        type: String?,
        text: String,
        subject: String,
    ): (() -> Unit)? {
        if (uris.size == 1 && isCalendar(uris[0], type)) {
            // A calendar file, not a film: at most 10 MB.
            val bytes = read(uris[0], 10 * 1024 * 1024) ?: return null
            val file = (displayName(uris[0]) ?: "kalender.ics") to bytes
            return { pendingFile = file }
        }
        if (action == Intent.ACTION_VIEW) return null
        val files = copyShared(uris.take(MAX_SHARED_FILES))
        if (text.isBlank() && files.isEmpty()) return null
        val share = mapOf("text" to text, "subject" to subject, "files" to files)
        return { pendingShare = share }
    }

    /**
     * Only what another app hands over through a content provider of its
     * own: a `file://` address or one of Famio's own providers could point
     * at Famio's private files (#580, #519).
     */
    private fun fromOtherApp(uri: Uri): Boolean {
        if (uri.scheme != ContentResolver.SCHEME_CONTENT) return false
        val owner = uri.authority?.let { authority ->
            runCatching {
                if (Build.VERSION.SDK_INT >= 33) {
                    packageManager.resolveContentProvider(
                        authority,
                        PackageManager.ComponentInfoFlags.of(0),
                    )
                } else {
                    @Suppress("DEPRECATION")
                    packageManager.resolveContentProvider(authority, 0)
                }
            }.getOrNull()?.packageName
        }
        return SharedCopy.fromOtherApp(uri.scheme, owner, packageName)
    }

    private fun stream(intent: Intent): Uri? = if (Build.VERSION.SDK_INT >= 33) {
        intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
    } else {
        @Suppress("DEPRECATION")
        intent.getParcelableExtra(Intent.EXTRA_STREAM)
    }

    private fun streams(intent: Intent): List<Uri> = (if (Build.VERSION.SDK_INT >= 33) {
        intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
    } else {
        @Suppress("DEPRECATION")
        intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM)
    }).orEmpty()

    private fun isCalendar(uri: Uri, type: String?): Boolean {
        val mime = contentResolver.getType(uri) ?: type
        return mime in setOf("text/calendar", "text/x-vcalendar", "application/ics") ||
            displayName(uri)?.lowercase()?.endsWith(".ics") == true
    }

    private fun displayName(uri: Uri): String? = runCatching {
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            ?.use { c -> if (c.moveToFirst()) c.getString(0) else null }
    }.getOrNull() ?: uri.lastPathSegment

    /** At most [limit] bytes of [uri]; null if larger or unreadable. */
    private fun read(uri: Uri, limit: Int): ByteArray? = runCatching {
        contentResolver.openInputStream(uri)?.use { input ->
            val out = java.io.ByteArrayOutputStream()
            SharedCopy.copyAtMost(input, out, limit.toLong())?.let { out.toByteArray() }
        }
    }.getOrNull()

    /**
     * Copies shared files into the cache, so Dart can read them after the
     * sending app revoked access; copies of earlier shares older than a day
     * are removed. Each stops at the limit, not after reading all of it
     * (#580).
     */
    private fun copyShared(uris: List<Uri>): List<Map<String, String>> {
        val dir = java.io.File(cacheDir, "shared").apply { mkdirs() }
        val dayAgo = System.currentTimeMillis() - 24 * 3600 * 1000L
        dir.listFiles()?.filter { it.lastModified() < dayAgo }?.forEach { it.delete() }
        return uris.mapNotNull { uri ->
            val name = (displayName(uri) ?: "datei").replace(Regex("[/\\\\]"), "_")
            val target = java.io.File(dir, "${System.nanoTime()}-$name")
            val ok = runCatching {
                contentResolver.openInputStream(uri)?.use { input ->
                    SharedCopy.copyToFile(input, target, MAX_SHARED_BYTES)
                } ?: false
            }.getOrDefault(false)
            if (!ok) {
                target.delete()
                null
            } else {
                mapOf(
                    "path" to target.absolutePath,
                    "name" to name,
                    "mime" to (contentResolver.getType(uri) ?: "application/octet-stream"),
                )
            }
        }
    }

    /** "Notruf" when long-pressing the app icon (any build flavour). */
    private fun addSosShortcut() {
        if (Build.VERSION.SDK_INT < 25) return
        runCatching {
            val manager = getSystemService(android.content.pm.ShortcutManager::class.java)
            val shortcut = android.content.pm.ShortcutInfo.Builder(this, "sos")
                .setShortLabel(getString(R.string.sos_short))
                .setLongLabel(getString(R.string.sos_shortcut_long))
                .setIcon(android.graphics.drawable.Icon.createWithResource(this, R.mipmap.ic_launcher))
                .setIntent(sosIntent(this))
                .build()
            manager.dynamicShortcuts = listOf(shortcut)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        sos = SosChannel(this, flutterEngine.dartExecutor.binaryMessenger)
        openFile = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "famio/open_file")
            .apply {
                setMethodCallHandler { call, result ->
                    when (call.method) {
                        "take" -> {
                            val file = pendingFile
                            pendingFile = null
                            result.success(file?.let { mapOf("name" to it.first, "bytes" to it.second) })
                        }
                        "takeShare" -> {
                            val share = pendingShare
                            pendingShare = null
                            result.success(share)
                        }
                        "takeTarget" -> {
                            val target = pendingTarget
                            pendingTarget = null
                            result.success(target)
                        }
                        else -> result.notImplemented()
                    }
                }
            }
        OcrChannel(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        scan = ScanChannel(this, flutterEngine.dartExecutor.binaryMessenger)
        calendar = DeviceCalendar(this, flutterEngine.dartExecutor.binaryMessenger)
        backupFolder = BackupFolderChannel(this, flutterEngine.dartExecutor.binaryMessenger)
        AppUpdateChannel(this, flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "famio/location")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "status" -> result.success(status())
                    "requestPermission" -> requestPermission(
                        call.argument<Boolean>("background") ?: false,
                        result,
                    )
                    "start" -> {
                        val prefs = prefs()
                        LocationSecrets.migrate(this)
                        val secrets = LocationSecrets.prefs(this)
                        val url = call.argument<String>("url")
                        val token = call.argument<String>("token")
                        // Positions buffered for another server or account
                        // must not go to this one.
                        val sameSession = secrets.getString("url", null) == url &&
                            secrets.getString("token", null) == token
                        val saved = LocationSecrets.save(
                            secrets,
                            url,
                            token,
                            call.argument<String>("pin"),
                            call.argument<String>("device"),
                            keepPending = sameSession,
                        )
                        if (!saved) {
                            // Not on disk: sharing would end with the next
                            // restart without a word (#621).
                            result.error("not_saved", null, null)
                            return@setMethodCallHandler
                        }
                        val wasEnabled = prefs.getBoolean("enabled", false)
                        prefs.edit()
                            .putBoolean("enabled", true)
                            .putLong("alertsSince", System.currentTimeMillis())
                            .apply {
                                if (!wasEnabled) {
                                    for (key in locationDiagnosticKeys) remove(key)
                                }
                            }
                            .apply()
                        LocationService.start(this)
                        result.success(null)
                    }
                    "stop" -> {
                        prefs().edit().clear().apply()
                        LocationSecrets.clear(this)
                        LocationService.stop(this)
                        result.success(null)
                    }
                    "token" -> {
                        LocationSecrets.migrate(this)
                        result.success(LocationSecrets.prefs(this).getString("token", null))
                    }
                    // iOS uses system geofences for its low-power background
                    // strategy. Android already has a foreground location
                    // service and deliberately keeps this as a no-op.
                    "setRegions" -> result.success(null)
                    "openBatterySettings" -> {
                        openBatterySettings()
                        result.success(null)
                    }
                    "openAppSettings" -> {
                        startActivity(
                            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                                .setData(Uri.parse("package:$packageName")),
                        )
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        // The language chosen in Famio, so notification channels, widgets
        // and the system settings follow it (Android 13 and later).
        // With the app lock on: no screenshots, blank in the app overview.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "famio/privacy")
            .setMethodCallHandler { call, result ->
                if (call.method != "setSecure") return@setMethodCallHandler result.notImplemented()
                if (call.arguments == true) {
                    window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                } else {
                    window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                }
                result.success(null)
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "famio/language")
            .setMethodCallHandler { call, result ->
                if (call.method != "set") return@setMethodCallHandler result.notImplemented()
                if (Build.VERSION.SDK_INT >= 33) {
                    val tag = call.argument<String>("language")
                    getSystemService(android.app.LocaleManager::class.java).applicationLocales =
                        if (tag.isNullOrEmpty()) {
                            android.os.LocaleList.getEmptyLocaleList()
                        } else {
                            android.os.LocaleList.forLanguageTags(tag)
                        }
                }
                result.success(null)
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "famio/reminders")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "schedule" -> {
                        val reminder = Reminder(
                            id = call.argument<Int>("id") ?: 0,
                            at = (call.argument<Number>("at") ?: 0).toLong(),
                            title = call.argument<String>("title") ?: "",
                            body = call.argument<String>("body") ?: "",
                            target = call.argument<String>("target"),
                            exact = call.argument<Boolean>("exact") ?: true,
                        )
                        result.success(ReminderAlarms.schedule(this, reminder))
                    }
                    "cancel" -> {
                        ReminderAlarms.cancel(this, call.argument<Int>("id") ?: 0)
                        result.success(null)
                    }
                    "cancelAll" -> {
                        ReminderAlarms.cancelAll(this)
                        result.success(null)
                    }
                    "planned" -> result.success(
                        ReminderStore(ReminderAlarms.prefs(this)).all().map {
                            mapOf("id" to it.id, "title" to it.title)
                        },
                    )
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "famio/notices")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "list" -> result.success(NoticeBundle.list(this))
                    "take" -> {
                        NoticeBundle.take(this, call.argument<List<Int>>("ids").orEmpty())
                        result.success(null)
                    }
                    "tap" -> {
                        NoticeBundle.tap(this, call.argument<Int>("id") ?: 0)
                        result.success(null)
                    }
                    // One the app showed itself, through the plugin.
                    "posted" -> {
                        NoticeBundle.posted(this, call.argument<Int>("id") ?: 0)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "famio/widget")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "save" -> {
                        val rows = call.argument<List<Map<String, String?>>>("rows").orEmpty()
                            .map { WidgetData.Row(it["kind"], it["lead"], it["text"] ?: "") }
                        result.success(
                            WidgetData.save(this, call.argument<String>("date") ?: "", rows),
                        )
                    }
                    "clear" -> {
                        WidgetData.clear(this)
                        result.success(null)
                    }
                    "placed" -> result.success(WidgetData.ids(this).isNotEmpty())
                    "read" -> {
                        val (date, rows) = WidgetData.read(this)
                        result.success(
                            mapOf(
                                "date" to date,
                                "rows" to rows.map {
                                    mapOf("kind" to it.kind, "lead" to it.lead, "text" to it.text)
                                },
                            ),
                        )
                    }
                    else -> result.notImplemented()
                }
            }
        // What runs right now as a Live Update (#629).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "famio/live")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "supported" -> result.success(LiveUpdates.allowed(this))
                    // Every Android has them; off where the user muted them.
                    "status" -> result.success(if (LiveUpdates.allowed(this)) "on" else "off")
                    "active" -> result.success(LiveUpdates.active(this))
                    "start", "update" -> {
                        val item = (call.arguments as? Map<*, *>)?.let { LiveUpdate.fromMap(it) }
                        result.success(item != null && LiveUpdates.show(this, item))
                    }
                    "end" -> {
                        LiveUpdates.end(this, call.argument<String>("id") ?: "")
                        result.success(true)
                    }
                    "endAll" -> {
                        LiveUpdates.endAll(this)
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "famio/notify")
            .setMethodCallHandler { call, result ->
                val notify = getSharedPreferences(NotifyService.PREFS, Context.MODE_PRIVATE)
                // Null without access to the encrypted store (the keystore).
                val secrets = runCatching {
                    NotifySecrets.migrate(this)
                    NotifySecrets.prefs(this)
                }.getOrNull()
                when (call.method) {
                    "status" -> result.success(
                        mapOf(
                            "enabled" to notify.getBoolean("enabled", false),
                            "notifications" to (Build.VERSION.SDK_INT < 33 ||
                                granted(Manifest.permission.POST_NOTIFICATIONS)),
                            "batteryUnrestricted" to (getSystemService(Context.POWER_SERVICE) as PowerManager)
                                .isIgnoringBatteryOptimizations(packageName),
                        ),
                    )
                    "requestPermission" -> {
                        if (Build.VERSION.SDK_INT >= 33 &&
                            !granted(Manifest.permission.POST_NOTIFICATIONS)
                        ) {
                            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 4712)
                        }
                        result.success(null)
                    }
                    "start" -> {
                        val url = call.argument<String>("url")
                        val sameServer = secrets?.getString("url", null) == url
                        val saved = secrets != null && NotifySecrets.save(
                            secrets,
                            url,
                            call.argument<String>("token"),
                            call.argument<String>("pin"),
                        )
                        if (!saved) {
                            // Not on disk: after a restart the service would
                            // find nothing and stay off without a word.
                            result.error("not_saved", null, null)
                            return@setMethodCallHandler
                        }
                        notify.edit()
                            .putBoolean("enabled", true)
                            .putBoolean("details", call.argument<Boolean>("details") ?: true)
                            .apply {
                                // Another server: start at its newest notification.
                                if (!sameServer) remove("last")
                            }
                            .apply()
                        NotifyService.start(this)
                        result.success(null)
                    }
                    "stop" -> {
                        notify.edit().clear().apply()
                        secrets?.edit()?.clear()?.apply()
                        NotifyService.stop(this)
                        result.success(null)
                    }
                    "token" -> result.success(secrets?.getString("token", null))
                    else -> result.notImplemented()
                }
            }
    }

    private fun prefs() = getSharedPreferences(LocationService.PREFS, Context.MODE_PRIVATE)

    private fun granted(permission: String) =
        checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

    private fun status(): Map<String, Any?> {
        val prefs = prefs()
        val locations = getSystemService(Context.LOCATION_SERVICE) as LocationManager
        val power = getSystemService(Context.POWER_SERVICE) as PowerManager
        val background = Build.VERSION.SDK_INT < 29 ||
            granted(Manifest.permission.ACCESS_BACKGROUND_LOCATION)
        return mapOf(
            "enabled" to prefs.getBoolean("enabled", false),
            "permission" to when {
                !LocationService.hasPermission(this) -> "none"
                !background -> "foreground"
                else -> "always"
            },
            "precise" to granted(Manifest.permission.ACCESS_FINE_LOCATION),
            "locationOn" to (Build.VERSION.SDK_INT < 28 || locations.isLocationEnabled),
            "batteryUnrestricted" to power.isIgnoringBatteryOptimizations(packageName),
            "notifications" to (Build.VERSION.SDK_INT < 33 ||
                granted(Manifest.permission.POST_NOTIFICATIONS)),
            "lastFixAt" to prefs.timeOrNull("lastFixAt"),
            "lastSuccessfulUploadAt" to prefs.timeOrNull("lastSuccessfulUploadAt"),
            "lastServerResponseAt" to prefs.timeOrNull("lastServerResponseAt"),
            "lastServerStatus" to prefs.getString("lastServerStatus", null),
            "lastErrorAt" to prefs.timeOrNull("lastErrorAt"),
            "lastError" to prefs.getString("lastError", null),
        )
    }

    private fun android.content.SharedPreferences.timeOrNull(key: String): Long? =
        getLong(key, 0).takeIf { it > 0 }

    private val locationDiagnosticKeys = listOf(
        "lastFixAt",
        "lastSuccessfulUploadAt",
        "lastServerResponseAt",
        "lastServerStatus",
        "lastErrorAt",
        "lastError",
    )

    /**
     * Android asks in two steps: first "while using the app", then (on its
     * own settings page) "all the time", which sharing in the background
     * needs after a restart.
     */
    private fun requestPermission(background: Boolean, result: MethodChannel.Result) {
        if (permissionResult != null) {
            result.error("busy", getString(R.string.permission_busy), null)
            return
        }
        val wanted = if (background && Build.VERSION.SDK_INT >= 29) {
            arrayOf(Manifest.permission.ACCESS_BACKGROUND_LOCATION)
        } else {
            listOfNotNull(
                Manifest.permission.ACCESS_FINE_LOCATION,
                Manifest.permission.ACCESS_COARSE_LOCATION,
                if (Build.VERSION.SDK_INT >= 33) Manifest.permission.POST_NOTIFICATIONS else null,
            ).toTypedArray()
        }
        permissionResult = result
        requestPermissions(wanted, 4711)
    }

    @Deprecated("Flutter's activity still delivers results this way")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (scan?.onActivityResult(requestCode, resultCode, data) == true) return
        if (backupFolder?.onActivityResult(requestCode, resultCode, data) == true) return
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (sos?.onPermissionResult(requestCode) == true) return
        if (calendar?.onPermissionResult(requestCode) == true) return
        if (requestCode != 4711) return
        permissionResult?.success(status())
        permissionResult = null
    }

    private fun openBatterySettings() {
        try {
            startActivity(
                Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS)
                    .setData(Uri.parse("package:$packageName")),
            )
        } catch (e: Exception) {
            startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
        }
    }
}
