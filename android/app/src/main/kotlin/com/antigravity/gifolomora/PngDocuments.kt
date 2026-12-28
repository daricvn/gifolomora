package com.antigravity.gifolomora

import android.content.ContentResolver
import android.net.Uri
import android.provider.DocumentsContract
import java.io.File

/** SAF tree operations. Callers run these methods on the PNG IO executor. */
internal class PngDocuments(private val resolver: ContentResolver) {
    private data class Child(val uri: Uri, val name: String, val mime: String)
    fun copyLimited(uri: Uri, output: File, limit: Int) {
        output.parentFile?.mkdirs()
        var total = 0L
        try {
            resolver.openInputStream(uri)?.use { input ->
                output.outputStream().use { out ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        val n = input.read(buffer)
                        if (n < 0) break
                        total += n
                        if (total > limit) throw Exception("too_large")
                        out.write(buffer, 0, n)
                    }
                }
            } ?: throw Exception("Cannot read document")
        } catch (e: Exception) {
            output.delete()
            throw e
        }
    }

    fun copyFileToUri(file: File, uri: Uri) {
        resolver.openOutputStream(uri, "w")?.use { out -> file.inputStream().use { it.copyTo(out) } }
            ?: throw Exception("Cannot write document")
    }

    fun scanTree(root: Uri, recursive: Boolean): List<Map<String, Any>> {
        val rows = mutableListOf<Map<String, Any>>()
        val visited = mutableSetOf<String>()
        fun walk(parent: Uri, parts: List<String>) {
            if (!visited.add(DocumentsContract.getDocumentId(parent))) return
            for (child in children(root, parent)) {
                val uri = child.uri
                val name = child.name
                val isDir = child.mime == DocumentsContract.Document.MIME_TYPE_DIR
                if (isDir && recursive) walk(uri, parts + name)
                else if (!isDir && name.endsWith(".png", true)) rows.add(
                    mapOf("id" to uri.toString(), "uri" to uri.toString(), "segments" to (parts + name)),
                )
            }
        }
        val rootDoc = DocumentsContract.buildDocumentUriUsingTree(
            root,
            DocumentsContract.getTreeDocumentId(root),
        )
        walk(rootDoc, emptyList())
        rows.sortBy { (it["segments"] as List<*>).joinToString("/").lowercase() }
        return rows
    }

    fun saveTree(root: Uri, segments: List<String>, file: File, source: Uri): String {
        require(segments.isNotEmpty() && segments.all {
            it.isNotBlank() && it != "." && it != ".." && !it.contains('/') && !it.contains('\\')
        })
        var parent = DocumentsContract.buildDocumentUriUsingTree(
            root,
            DocumentsContract.getTreeDocumentId(root),
        )
        for (part in segments.dropLast(1)) {
            val existing = children(root, parent).firstOrNull { it.name == part && it.mime == DocumentsContract.Document.MIME_TYPE_DIR }
            parent = existing?.uri ?: DocumentsContract.createDocument(
                resolver, parent, DocumentsContract.Document.MIME_TYPE_DIR, part,
            ) ?: throw Exception("Cannot create folder")
        }
        val name = segments.last()
        val dot = name.lastIndexOf('.')
        val stem = if (dot > 0) name.substring(0, dot) else name
        val ext = if (dot > 0) name.substring(dot) else ""
        var i = 0
        while (true) {
            val candidate = if (i == 0) name else "$stem ($i)$ext"
            if (children(root, parent).none { it.name == candidate }) {
                val doc = DocumentsContract.createDocument(resolver, parent, "image/png", candidate)
                    ?: throw Exception("Cannot create document")
                if (sameDocument(doc, source)) throw Exception("Refusing to overwrite source")
                try {
                    copyFileToUri(file, doc)
                    return doc.toString()
                } catch (e: Exception) {
                    DocumentsContract.deleteDocument(resolver, doc)
                    throw e
                }
            }
            i++
        }
    }

    fun displayName(uri: Uri): String {
        val cursor = resolver.query(
            uri,
            arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME),
            null,
            null,
            null,
        ) ?: throw Exception("Cannot read document name")
        cursor.use {
            if (it.moveToFirst()) return it.getString(0)
        }
        throw Exception("Document has no name")
    }

    fun sameDocument(first: Uri, second: Uri): Boolean {
        if (first == second) return true
        return try {
            first.authority == second.authority &&
                DocumentsContract.getDocumentId(first) == DocumentsContract.getDocumentId(second)
        } catch (_: IllegalArgumentException) {
            false
        }
    }

    private fun children(tree: Uri, parent: Uri): List<Child> {
        val id = DocumentsContract.getDocumentId(parent)
        val queryUri = DocumentsContract.buildChildDocumentsUriUsingTree(tree, id)
        val result = mutableListOf<Child>()
        val cursor = resolver.query(
            queryUri,
            arrayOf(
                DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                DocumentsContract.Document.COLUMN_MIME_TYPE,
            ),
            null,
            null,
            null,
        ) ?: throw Exception("Cannot list folder")
        cursor.use { rows ->
            while (rows.moveToNext()) {
                val docId = rows.getString(0)
                result.add(
                    Child(
                        DocumentsContract.buildDocumentUriUsingTree(tree, docId),
                        rows.getString(1),
                        rows.getString(2),
                    ),
                )
            }
        }
        return result
    }
}
