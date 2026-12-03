package lk.xtrack.app

import android.app.Activity
import android.content.Intent
import android.os.Bundle
import android.view.WindowManager
import android.net.Uri
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.TimeZone

class MainActivity : FlutterFragmentActivity() {
    private var pending: MethodChannel.Result? = null
    private var payload: ByteArray? = null
    private var cameraUri: Uri? = null
    override fun onCreate(savedInstanceState: Bundle?) {
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        super.onCreate(savedInstanceState)
    }
    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        MethodChannel(engine.dartExecutor.binaryMessenger, "xtrack/device").setMethodCallHandler { call, reply ->
            when (call.method) {
                "zone" -> reply.success(TimeZone.getDefault().id)
                "report", "save", "open", "pickWorkoutImage", "takeWorkoutImage" -> {
                    if (pending != null) { reply.error("busy","File picker is open",null); return@setMethodCallHandler }
                    val report = call.method == "report"
                    val pickImage = call.method == "pickWorkoutImage"
                    val takeImage = call.method == "takeWorkoutImage"
                    val save = call.method == "save" || report
                    pending = reply
                    payload = if (report) call.argument<ByteArray>("bytes") else call.arguments as? ByteArray
                    try {
                        if (takeImage) {
                            val directory = java.io.File(filesDir, "workout_banners")
                            require(directory.exists() || directory.mkdirs())
                            val photo = java.io.File(directory, "camera-${System.currentTimeMillis()}.jpg")
                            cameraUri = FileProvider.getUriForFile(this, "${applicationContext.packageName}.fileprovider", photo)
                            val intent = Intent(android.provider.MediaStore.ACTION_IMAGE_CAPTURE)
                            intent.putExtra(android.provider.MediaStore.EXTRA_OUTPUT, cameraUri)
                            intent.addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            startActivityForResult(intent, 704)
                        } else {
                            val intent = Intent(if (save) Intent.ACTION_CREATE_DOCUMENT else Intent.ACTION_OPEN_DOCUMENT)
                            intent.addCategory(Intent.CATEGORY_OPENABLE)
                            intent.putExtra(Intent.EXTRA_LOCAL_ONLY, true)
                            intent.type = when {
                                pickImage -> "image/*"
                                report -> call.argument<String>("mime")
                                save -> "application/octet-stream"
                                else -> "*/*"
                            }
                            if (save) intent.putExtra(Intent.EXTRA_TITLE, if (report) call.argument<String>("name") else "XTrack.xtb")
                            startActivityForResult(intent, when { save -> 701; pickImage -> 703; else -> 702 })
                        }
                    }
                    catch (e: Exception) { pending = null; payload = null; reply.error("picker",e.message,null) }
                }
                else -> reply.notImplemented()
            }
        }
    }
    @Deprecated("Activity result bridge")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode,resultCode,data)
        if (requestCode !in 701..704) return
        val reply = pending ?: return
        val bytes = payload
        pending = null
        payload = null
        val uri = data?.data
        val capturedUri = cameraUri
        cameraUri = null
        if (requestCode == 704) {
            if (resultCode != Activity.RESULT_OK || capturedUri == null) { reply.success(null); return }
            val fileName = capturedUri.lastPathSegment
            val absolute = if (fileName != null) java.io.File(filesDir, "workout_banners/$fileName").absolutePath else null
            reply.success(absolute)
            return
        }
        if (resultCode != Activity.RESULT_OK || uri == null) { reply.success(null); return }
        Thread {
            try {
                val result: Any = when (requestCode) {
                    701 -> {
                        requireNotNull(contentResolver.openOutputStream(uri,"wt")).use { it.write(requireNotNull(bytes)) }
                        true
                    }
                    702 -> requireNotNull(contentResolver.openInputStream(uri)).use { stream ->
                        val out = java.io.ByteArrayOutputStream()
                        val buf = ByteArray(8192)
                        while (true) {
                            val count = stream.read(buf)
                            if (count == -1) break
                            require(out.size() + count <= 32 * 1024 * 1024) { "Backup exceeds 32 MB" }
                            out.write(buf,0,count)
                        }
                        out.toByteArray()
                    }
                    else -> {
                        val directory = java.io.File(filesDir, "workout_banners")
                        require(directory.exists() || directory.mkdirs()) { "Could not create workout image folder" }
                        val ext = when (contentResolver.getType(uri)) {
                            "image/jpeg" -> "jpg"
                            "image/png" -> "png"
                            "image/webp" -> "webp"
                            "image/gif" -> "gif"
                            "image/heic" -> "heic"
                            "image/heif" -> "heif"
                            else -> "img"
                        }
                        val target = java.io.File(directory, "banner-${System.currentTimeMillis()}.$ext")
                        try {
                            requireNotNull(contentResolver.openInputStream(uri)).use { input ->
                                target.outputStream().use { output ->
                                    val buf = ByteArray(8192)
                                    var total = 0
                                    while (true) {
                                        val count = input.read(buf)
                                        if (count == -1) break
                                        total += count
                                        require(total <= 32 * 1024 * 1024) { "Image exceeds 32 MB" }
                                        output.write(buf,0,count)
                                    }
                                }
                            }
                        } catch (e: Exception) { target.delete(); throw e }
                        target.absolutePath
                    }
                }
                runOnUiThread { reply.success(result) }
            } catch (e: Exception) { runOnUiThread { reply.error("file",e.message,null) } }
        }.start()
    }
}
