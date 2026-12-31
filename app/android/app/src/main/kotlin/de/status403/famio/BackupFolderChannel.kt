package de.status403.famio

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileNotFoundException
import java.io.IOException
import java.util.concurrent.Executors

/**
 * The folder for the automatic backups of Famio without a server
 * (`famio/backup_folder`, #711): one the person chose in the system's own
 * picker, on the phone or of a cloud app that offers its folders there.
 * Android grants this folder alone, without a storage permission, and keeps
 * the grant over restarts until Famio gives it back.
 */
class BackupFolderChannel(private val activity: Activity, messenger: BinaryMessenger) {
    private var pending: MethodChannel.Result? = null
    private val resolver: ContentResolver get() = activity.contentResolver

    /** Copies take a while, and a cloud may be slow to answer. */
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    init {
        MethodChannel(messenger, "famio/backup_folder").setMethodCallHandler { call, result ->
            when (call.method) {
                "pick" -> pick(result)
                "open", "list", "write", "read", "delete" -> worker.execute {
                    val answer = runCatching { answer(call) }
                    main.post {
                        answer.fold(result::success) { result.error(code(it), it.message, null) }
                    }
                }
                "release" -> {
                    release(call.argument<String>("folder"))
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    /** Nothing new starts; a copy on its way still ends. */
    fun dispose() = worker.shutdown()

    private fun pick(result: MethodChannel.Result) {
        if (pending != null) {
            result.error("busy", null, null)
            return
        }
        pending = result
        try {
            @Suppress("DEPRECATION")
            activity.startActivityForResult(
                Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).addFlags(GRANT or KEEP),
                REQUEST,
            )
        } catch (e: ActivityNotFoundException) {
            // A device without the system's file picker.
            pending = null
            result.error("unavailable", e.message, null)
        }
    }

    /** From [MainActivity.onActivityResult]; true if it was the folder's. */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST) return false
        val result = pending ?: return true
        pending = null
        val tree = data?.data?.takeIf { resultCode == Activity.RESULT_OK }
        if (tree == null) {
            result.success(null)
            return true
        }
        worker.execute {
            val answer = runCatching {
                resolver.takePersistableUriPermission(tree, GRANT)
                describe(tree)
            }
            main.post {
                answer.fold(result::success) { result.error(code(it), it.message, null) }
            }
        }
        return true
    }

    private fun release(token: String?) {
        val tree = token?.let(Uri::parse) ?: return
        // Withdrawn in the settings already: nothing to give back.
        runCatching { resolver.releasePersistableUriPermission(tree, GRANT) }
    }

    private fun answer(call: MethodCall): Any? {
        val tree = Uri.parse(call.argument<String>("folder") ?: throw Gone())
        val granted = resolver.persistedUriPermissions
            .any { it.uri == tree && it.isReadPermission && it.isWritePermission }
        if (!granted) throw Gone()
        val folder = describe(tree)
        val name = call.argument<String>("name").orEmpty()
        when (call.method) {
            "open" -> return folder
            "list" -> return children(tree).map { it.first }
            "write" -> write(tree, File(call.argument<String>("source").orEmpty()), name)
            "read" -> read(tree, name, File(call.argument<String>("target").orEmpty()))
            else -> if (!DocumentsContract.deleteDocument(resolver, find(tree, name))) {
                throw IOException("Not deleted: $name")
            }
        }
        return null
    }

    private fun root(tree: Uri): Uri = DocumentsContract.buildDocumentUriUsingTree(
        tree,
        DocumentsContract.getTreeDocumentId(tree),
    )

    /** The folder for Dart; [Gone] if it was deleted, or its card is out. */
    private fun describe(tree: Uri): Map<String, String> {
        val columns = arrayOf(Document.COLUMN_DISPLAY_NAME, Document.COLUMN_MIME_TYPE)
        val name = runCatching {
            resolver.query(root(tree), columns, null, null, null)?.use { row ->
                if (!row.moveToFirst() || row.getString(1) != Document.MIME_TYPE_DIR) null
                else row.getString(0).orEmpty()
            }
        }.getOrNull() ?: throw Gone()
        return mapOf(
            "folder" to tree.toString(),
            "name" to name.ifEmpty { tree.lastPathSegment.orEmpty() },
        )
    }

    /** Name and address of what is in the folder. */
    private fun children(tree: Uri): List<Pair<String, Uri>> {
        val all = DocumentsContract.buildChildDocumentsUriUsingTree(
            tree,
            DocumentsContract.getTreeDocumentId(tree),
        )
        val columns = arrayOf(Document.COLUMN_DISPLAY_NAME, Document.COLUMN_DOCUMENT_ID)
        val found = mutableListOf<Pair<String, Uri>>()
        val rows = resolver.query(all, columns, null, null, null) ?: throw Gone()
        rows.use {
            while (it.moveToNext()) {
                val name = it.getString(0) ?: continue
                found += name to DocumentsContract.buildDocumentUriUsingTree(tree, it.getString(1))
            }
        }
        return found
    }

    private fun find(tree: Uri, name: String): Uri =
        children(tree).firstOrNull { it.first == name }?.second
            ?: throw FileNotFoundException(name)

    /**
     * Copies [source] into the folder. Until that is done the copy has
     * another name, so half a one is never taken for a backup; where a
     * provider cannot rename, it gets its name from the start.
     */
    private fun write(tree: Uri, source: File, name: String) {
        val partial = copy(tree, source, name + PARTIAL)
        val renamed = runCatching {
            DocumentsContract.renameDocument(resolver, partial, name)
        }.getOrNull()
        if (renamed == null) discard(partial)
        check(tree, renamed ?: copy(tree, source, name), name)
    }

    private fun copy(tree: Uri, source: File, name: String): Uri {
        val made = DocumentsContract.createDocument(resolver, root(tree), MIME, name)
            ?: throw IOException("Not created: $name")
        try {
            val out = resolver.openOutputStream(made, "w") ?: throw IOException("Not opened: $name")
            out.use { source.inputStream().use { input -> input.copyTo(it, 256 * 1024) } }
        } catch (e: Exception) {
            discard(made)
            throw e
        }
        return made
    }

    /** A provider may give another name than asked for ("… (1)"). */
    private fun check(tree: Uri, document: Uri, name: String) {
        val given = runCatching {
            resolver.query(document, arrayOf(Document.COLUMN_DISPLAY_NAME), null, null, null)
                ?.use { row -> if (row.moveToFirst()) row.getString(0) else null }
        }.getOrNull()
        if (given == name || (given == null && children(tree).any { it.first == name })) return
        discard(document)
        throw IOException("Not named as asked: $name")
    }

    private fun discard(document: Uri) {
        runCatching { DocumentsContract.deleteDocument(resolver, document) }
    }

    private fun read(tree: Uri, name: String, target: File) {
        val input = resolver.openInputStream(find(tree, name)) ?: throw FileNotFoundException(name)
        input.use { target.outputStream().use { out -> it.copyTo(out, 256 * 1024) } }
    }

    /** The folder is not there, or Famio may no longer use it. */
    class Gone : Exception()

    companion object {
        private const val REQUEST = 4714
        private const val MIME = "application/octet-stream"
        private const val PARTIAL = ".partial"
        private const val GRANT =
            Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
        private const val KEEP = Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION

        /** What Dart calls [error] (see backup_folder.dart). */
        fun code(error: Throwable): String = when {
            error is Gone || error is SecurityException -> "gone"
            generateSequence(error) { it.cause }.take(5)
                .any { it.message?.contains("ENOSPC") == true } -> "full"
            else -> "failed"
        }
    }
}
