package com.antigravity.gifolomora

import android.media.MediaMetadataRetriever
import android.net.Uri
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec

class MainActivity : FlutterActivity() {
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
    }
}
