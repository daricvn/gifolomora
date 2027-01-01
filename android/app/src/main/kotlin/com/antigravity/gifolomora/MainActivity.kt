package com.antigravity.gifolomora

import android.media.MediaMetadataRetriever
import android.net.Uri
import android.content.Intent
import android.os.StatFs
import android.webkit.MimeTypeMap
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.ConcurrentHashMap
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec

class MainActivity : FlutterActivity() {
    private val pngChannel = "gifolomora/png_documents"
    private val io = Executors.newSingleThreadExecutor()
    private val pngIoResults = ConcurrentHashMap.newKeySet<MethodChannel.Result>()
    private val pngDocuments by lazy { PngDocuments(contentResolver) }
    private var pngPending: MethodChannel.Result? = null
    private var pngPendingAction: ((Intent?) -> Unit)? = null
    private val pngRequest = 7391
    private val exportPrefs by lazy { getSharedPreferences("media_export", MODE_PRIVATE) }
    private fun markExportPending(pending: Boolean) {
        exportPrefs.edit().putBoolean("pending", pending).commit()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "gifolomora/media_metadata",
            StandardMethodCodec.INSTANCE,
            flutterEngine.dartExecutor.binaryMessenger.makeBackgroundTaskQueue(),
        ).setMethodCallHandler { call, result ->
            if (call.method != "videoRotationQuarterTurns") {
                result.notImplemented()
                return@setMethodCallHandler
            }

            val path = call.argument<String>("path")
            if (path.isNullOrBlank()) {
                result.success(null)
                return@setMethodCallHandler
            }

            val retriever = MediaMetadataRetriever()
            val turns = try {
                if (path.startsWith("content://")) {
                    retriever.setDataSource(applicationContext, Uri.parse(path))
                } else {
                    retriever.setDataSource(path)
                }
                val degrees = retriever.extractMetadata(
                    MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION,
                )?.toIntOrNull()
                degrees?.takeIf { it % 90 == 0 }?.let {
                    Math.floorMod(it / 90, 4)
                }
            } catch (_: Exception) {
                null
            } finally {
                try {
                    retriever.release()
                } catch (_: Exception) {
                    // Releasing metadata state must not fail the media probe.
                }
            }
            result.success(turns)
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, pngChannel).setMethodCallHandler { call, result ->
            val extensions = (call.argument<List<String>>("extensions") ?: listOf("png"))
                .intersect(setOf("jpg", "jpeg", "png", "webp", "bmp"))
            when (call.method) {
                "takeInterruptedExport" -> {
                    val pending = exportPrefs.getBoolean("pending", false)
                    markExportPending(false)
                    result.success(pending)
                }
                "exportMedia" -> {
                    val name = call.argument<String>("name") ?: ""
                    val path = call.argument<String>("path") ?: ""
                    if (name.isBlank() || path.isBlank() || name.contains('/') || name.contains('\\')) {
                        result.error("access", "Invalid export request", null)
                        return@setMethodCallHandler
                    }
                    val extension = name.substringAfterLast('.', "").lowercase()
                    val mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension)
                        ?: "application/octet-stream"
                    if (pngPending != null) {
                        result.error("busy", "Document picker already active", null)
                        return@setMethodCallHandler
                    }
                    markExportPending(true)
                    launchPng(Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = mime
                        putExtra(Intent.EXTRA_TITLE, name)
                    }, result, { markExportPending(false) }) { data ->
                        val uri = data?.data ?: run {
                            markExportPending(false)
                            return@launchPng result.success(null)
                        }
                        executePngIo(result, { markExportPending(false); "access" }) { complete ->
                            require(uri.scheme == "content") { "Invalid document URI" }
                            val source = File(path)
                            require(source.isFile) { "Export source unavailable" }
                            val actualName = pngDocuments.checkedName(uri, name)
                            pngDocuments.copyFileToUri(source, uri)
                            markExportPending(false)
                            complete { result.success(mapOf("uri" to uri.toString(), "name" to actualName)) }
                        }
                    }
                }
                "pickFiles" -> launchPng(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "*/*"
                    putExtra(Intent.EXTRA_MIME_TYPES, extensions.map(::mimeFor).distinct().toTypedArray())
                    putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                }, result) { data ->
                    if (data == null) result.success(null) else {
                        val uris = mutableListOf<Uri>()
                        data.clipData?.let { clip -> for (i in 0 until clip.itemCount) uris.add(clip.getItemAt(i).uri) }
                            ?: data.data?.let { uris.add(it) }
                        executePngIo(result) { complete ->
                            val rows = uris.mapNotNull { uri ->
                                val name = pngDocuments.displayName(uri)
                                if (extensions.any { name.endsWith(".$it", true) }) mapOf("uri" to uri.toString(), "name" to name) else null
                            }
                            complete { result.success(rows) }
                        }
                    }
                }
                "pickFolder", "pickDestination" -> launchPng(Intent(Intent.ACTION_OPEN_DOCUMENT_TREE), result) { data ->
                    val uri = data?.data
                    result.success(uri?.toString())
                }
                "stage" -> {
                    val uri = Uri.parse(call.argument<String>("uri") ?: "")
                    val path = call.argument<String>("path") ?: ""
                    val limit = call.argument<Int>("limit") ?: 33554432
                    executePngIo(result, { e -> if (e.message == "too_large") "too_large" else "access" }) { complete ->
                        pngDocuments.copyLimited(uri, File(path), limit)
                        complete { result.success(null) }
                    }
                }
                "saveAs" -> {
                    val name = call.argument<String>("name") ?: "optimised.png"
                    val source = Uri.parse(call.argument<String>("source") ?: "")
                    launchPng(Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE); type = mimeFor(name); putExtra(Intent.EXTRA_TITLE, name)
                    }, result) { data ->
                        val uri = data?.data ?: return@launchPng result.success(null)
                        if (pngDocuments.sameDocument(uri, source)) result.error("access", "Refusing to overwrite source", null)
                        else result.success(uri.toString())
                    }
                }
                "writeDocument" -> {
                    val uri = Uri.parse(call.argument<String>("uri") ?: "")
                    val source = Uri.parse(call.argument<String>("source") ?: "")
                    val path = call.argument<String>("path") ?: ""
                    val name = call.argument<String>("name") ?: "optimised.png"
                    executePngIo(result) { complete ->
                        if (pngDocuments.sameDocument(uri, source)) throw Exception("Refusing to overwrite source")
                        try {
                            val actualName = pngDocuments.checkedName(uri, name)
                            pngDocuments.copyFileToUri(File(path), uri)
                            complete { result.success(actualName) }
                        } catch (e: Exception) {
                            try { android.provider.DocumentsContract.deleteDocument(contentResolver, uri) } catch (_: Exception) { }
                            throw e
                        }
                    }
                }
                "discardDocument" -> {
                    val uri = Uri.parse(call.argument<String>("uri") ?: "")
                    val source = Uri.parse(call.argument<String>("source") ?: "")
                    executePngIo(result) { complete ->
                        if (pngDocuments.sameDocument(uri, source)) throw Exception("Refusing to delete source")
                        android.provider.DocumentsContract.deleteDocument(contentResolver, uri)
                        complete { result.success(null) }
                    }
                }
                "availableBytes" -> {
                    val path = call.argument<String>("path") ?: ""
                    executePngIo(result) { complete ->
                        val bytes = StatFs(path).availableBytes
                        complete { result.success(bytes) }
                    }
                }
                "scan", "saveToFolder" -> {
                    val root = Uri.parse(call.argument<String>("root") ?: "")
                    if (call.method == "scan") {
                        val recursive = call.argument<Boolean>("recursive") ?: false
                        executePngIo(result) { complete ->
                            val rows = pngDocuments.scanTree(root, recursive, extensions)
                            complete { result.success(rows) }
                        }
                    } else {
                        val segments = call.argument<List<String>>("segments") ?: emptyList()
                        val source = Uri.parse(call.argument<String>("source") ?: "")
                        val path = call.argument<String>("path") ?: ""
                        val name = call.argument<String>("outputName") ?: segments.lastOrNull() ?: "optimised.png"
                        executePngIo(result) { complete ->
                            val destination = pngDocuments.saveTree(root, segments, File(path), source, name, mimeFor(name))
                            complete { result.success(destination) }
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }

    }

    private fun mimeFor(name: String): String = when (name.substringAfterLast('.').lowercase()) {
        "jpg", "jpeg" -> "image/jpeg"
        "webp" -> "image/webp"
        "bmp" -> "image/bmp"
        else -> "image/png"
    }

    private fun launchPng(intent: Intent, result: MethodChannel.Result, onLaunchError: () -> Unit = {}, done: (Intent?) -> Unit) {
        if (pngPending != null) { result.error("busy", "Document picker already active", null); return }
        pngPending = result; pngPendingAction = done
        try { startActivityForResult(intent, pngRequest) } catch (e: Exception) {
            pngPending = null; pngPendingAction = null; onLaunchError(); result.error("access", e.message, null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != pngRequest) return
        val done = pngPendingAction; pngPendingAction = null; pngPending = null
        done?.invoke(if (resultCode == RESULT_OK) data else null)
    }

    override fun onDestroy() {
        pngPending?.error("cancelled", "Activity closed", null)
        pngPending = null; pngPendingAction = null
        pngIoResults.toList().forEach { pending ->
            pngIoResults.remove(pending)
            pending.error("cancelled", "Activity closed", null)
        }
        io.shutdown()
        super.onDestroy()
    }

    private fun finishPngIo(result: MethodChannel.Result, complete: () -> Unit) {
        runOnUiThread { if (pngIoResults.remove(result)) complete() }
    }

    private fun executePngIo(
        result: MethodChannel.Result,
        errorCode: (Exception) -> String = { "access" },
        action: (complete: (() -> Unit) -> Unit) -> Unit,
    ) {
        pngIoResults.add(result)
        io.execute {
            try {
                action { callback -> finishPngIo(result, callback) }
            } catch (e: Exception) {
                finishPngIo(result) { result.error(errorCode(e), e.message, null) }
            }
        }
    }

}
