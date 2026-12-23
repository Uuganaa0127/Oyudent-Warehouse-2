package com.oyudent.oyudent_warehouse

import android.app.Activity
import android.content.Intent
import android.net.Uri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.IOException
import kotlin.concurrent.thread

class MainActivity : FlutterActivity() {
    private data class Selection(val result: MethodChannel.Result, val count: Int, val bytes: Int)
    private class OversizedPhoto : IOException()
    private val requestPhotos = 5371
    private var pending: Selection? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "oyudent/warehouse/photos")
            .setMethodCallHandler { call, result ->
                when {
                    call.method != "pickPhotos" -> result.notImplemented()
                    pending != null -> result.error("busy", "A picker is already open.", null)
                    else -> {
                        pending = Selection(
                            result,
                            call.argument<Int>("maxCount") ?: 4,
                            call.argument<Int>("maxBytes") ?: (12 * 1024 * 1024)
                        )
                        // Read access is granted only to the URIs the user chooses.
                        val picker = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "image/*"
                            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                            putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("image/jpeg", "image/png", "image/webp"))
                        }
                        try {
                            startActivityForResult(picker, requestPhotos)
                        } catch (error: Exception) {
                            pending = null
                            result.error("picker_error", "Could not open the image picker.", null)
                        }
                    }
                }
            }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != requestPhotos) return
        val selection = pending ?: return
        pending = null
        if (resultCode == Activity.RESULT_CANCELED) {
            selection.result.success(emptyList<ByteArray>())
            return
        }
        val clip = data?.clipData
        if (clip != null && clip.itemCount > selection.count) {
            selection.result.error("too_many", "Choose up to four images.", null)
            return
        }
        val urls = if (clip != null) {
            List(clip.itemCount) { clip.getItemAt(it).uri }.filterNotNull()
        } else {
            listOfNotNull(data?.data)
        }
        if (resultCode != Activity.RESULT_OK || urls.isEmpty() ||
            (clip != null && urls.size != clip.itemCount)) {
            selection.result.error("picker_error", "Could not select an image.", null)
            return
        }
        thread(name = "ReadWarehousePhotos") {
            try {
                val bytes = urls.map { readPhoto(it, selection.bytes) }
                runOnUiThread { selection.result.success(bytes) }
            } catch (error: OversizedPhoto) {
                runOnUiThread {
                    selection.result.error("too_large", "Each image must be 12 MiB or smaller.", null)
                }
            } catch (error: Exception) {
                runOnUiThread {
                    selection.result.error("read_error", "Could not read the selected image.", null)
                }
            }
        }
    }

    private fun readPhoto(uri: Uri, maxBytes: Int): ByteArray {
        // Some providers do not report a size. Bound the stream itself.
        val input = contentResolver.openInputStream(uri) ?: throw IOException()
        return input.use {
            val output = ByteArrayOutputStream()
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val count = it.read(buffer)
                if (count == -1) break
                if (output.size() + count > maxBytes) throw OversizedPhoto()
                output.write(buffer, 0, count)
            }
            output.toByteArray()
        }
    }
}
