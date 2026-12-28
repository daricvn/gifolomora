package com.antigravity.gifolomora

import android.media.MediaMetadataRetriever
import android.net.Uri
import android.content.Intent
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
            when (call.method) {
                "pickFiles" -> launchPng(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE); type = "image/png"; putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                }, result) { data ->
                    if (data == null) result.success(null) else {
                        val uris = mutableListOf<Uri>()
                        data.clipData?.let { clip -> for (i in 0 until clip.itemCount) uris.add(clip.getItemAt(i).uri) }
                            ?: data.data?.let { uris.add(it) }
                        executePngIo(result) { complete ->
                            val rows = uris.map { uri ->
                                mapOf("uri" to uri.toString(), "name" to pngDocuments.displayName(uri))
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
                    val path = call.argument<String>("path") ?: ""
                    val source = Uri.parse(call.argument<String>("source") ?: "")
                    launchPng(Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE); type = "image/png"; putExtra(Intent.EXTRA_TITLE, name)
                    }, result) { data ->
                        val uri = data?.data ?: return@launchPng result.success(null)
                        pngIoResults.add(result)
                        io.execute {
                            try {
                                if (pngDocuments.sameDocument(uri, source)) throw Exception("Refusing to overwrite source")
                                pngDocuments.copyFileToUri(File(path), uri)
                                finishPngIo(result) { result.success(uri.toString()) }
                            } catch (e: Exception) {
                                if (!pngDocuments.sameDocument(uri, source)) try { android.provider.DocumentsContract.deleteDocument(contentResolver, uri) } catch (_: Exception) { }
                                finishPngIo(result) { result.error("access", e.message, null) }
                            }
                        }
                    }
                }
                "scan", "saveToFolder" -> {
                    val root = Uri.parse(call.argument<String>("root") ?: "")
                    if (call.method == "scan") {
                        val recursive = call.argument<Boolean>("recursive") ?: false
                        executePngIo(result) { complete ->
                            val rows = pngDocuments.scanTree(root, recursive)
                            complete { result.success(rows) }
                        }
                    } else {
                        val segments = call.argument<List<String>>("segments") ?: emptyList()
                        val source = Uri.parse(call.argument<String>("source") ?: "")
                        val path = call.argument<String>("path") ?: ""
                        executePngIo(result) { complete ->
                            val destination = pngDocuments.saveTree(root, segments, File(path), source)
                            complete { result.success(destination) }
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun launchPng(intent: Intent, result: MethodChannel.Result, done: (Intent?) -> Unit) {
        if (pngPending != null) { result.error("busy", "Document picker already active", null); return }
        pngPending = result; pngPendingAction = done
        try { startActivityForResult(intent, pngRequest) } catch (e: Exception) {
            pngPending = null; pngPendingAction = null; result.error("access", e.message, null)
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
