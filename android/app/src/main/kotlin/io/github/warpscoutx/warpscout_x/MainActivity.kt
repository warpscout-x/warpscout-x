package io.github.warpscoutx.warpscout_x

import android.app.Activity
import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private data class PendingExport(val bytes: ByteArray, val result: MethodChannel.Result)

    private val saveDocumentRequest = 9824
    private var pendingExport: PendingExport? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "warpscout_x/documents")
            .setMethodCallHandler { call, result ->
                if (call.method != "save") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val name = call.argument<String>("name")
                val type = call.argument<String>("type")
                val bytes = call.argument<ByteArray>("bytes")
                if (name == null || type == null || bytes == null) {
                    result.error("invalid_export", "Missing document data", null)
                } else {
                    saveDocument(name, type, bytes, result)
                }
            }
    }

    @Suppress("DEPRECATION")
    private fun saveDocument(name: String, mime: String, bytes: ByteArray, result: MethodChannel.Result) {
        if (pendingExport != null) {
            result.error("export_busy", "A document picker is already open", null)
            return
        }
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = mime
            putExtra(Intent.EXTRA_TITLE, name)
        }
        pendingExport = PendingExport(bytes, result)
        try {
            startActivityForResult(intent, saveDocumentRequest)
        } catch (_: RuntimeException) {
            pendingExport = null
            result.error("picker_unavailable", "Could not open the document picker", null)
        }
    }

    @Deprecated("Receives results for the document picker launched by FlutterActivity")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != saveDocumentRequest) return
        val export = pendingExport ?: return
        pendingExport = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            export.result.success(false)
            return
        }
        Thread {
            try {
                val stream = contentResolver.openOutputStream(uri)
                    ?: throw java.io.IOException("No document stream")
                stream.use { it.write(export.bytes) }
                export.result.success(true)
            } catch (_: Exception) {
                export.result.error("export_failed", "Could not write the document", null)
            }
        }.start()
    }
}
