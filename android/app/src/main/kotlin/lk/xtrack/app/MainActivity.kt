package lk.xtrack.app

import android.Manifest
import android.app.Activity
import android.content.ClipData
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Bundle
import android.provider.Settings
import android.util.Log
import android.view.WindowManager
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.TimeZone
import java.util.UUID

class MainActivity : FlutterFragmentActivity() {
    private var pending: MethodChannel.Result? = null
    private var payload: ByteArray? = null
    private var cameraUri: Uri? = null
    private val imagePreferences by lazy {
        getSharedPreferences("xtrack_image_picker", MODE_PRIVATE)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        super.onCreate(savedInstanceState)
        cameraUri = savedInstanceState?.getString("cameraUri")?.let(Uri::parse)
            ?: imagePreferences.getString("cameraUri", null)?.let(Uri::parse)
    }

    override fun onSaveInstanceState(outState: Bundle) {
        outState.putString("cameraUri", cameraUri?.toString())
        super.onSaveInstanceState(outState)
    }

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        MethodChannel(engine.dartExecutor.binaryMessenger, "xtrack/device")
            .setMethodCallHandler { call, reply ->
                when (call.method) {
                    "zone" -> reply.success(TimeZone.getDefault().id)
                    "applicationId" -> reply.success(applicationContext.packageName)
                    "openAppSettings" -> openAppSettings(reply)
                    "retrieveLostWorkoutImage" ->
                        reply.success(imagePreferences.getString("recoveredImage", null))
                    "acknowledgeRecoveredWorkoutImage" -> {
                        val path = call.argument<String>("path")
                        if (imagePreferences.getString("recoveredImage", null) == path) {
                            imagePreferences.edit().remove("recoveredImage").apply()
                        }
                        reply.success(true)
                    }
                    "deleteWorkoutImage" -> {
                        val path = call.argument<String>("path")
                        reply.success(path != null && deleteManagedImage(path))
                    }
                    "readReceipt" -> readReceipt(call.argument<String>("path"), reply)
                    "restoreReceipt" -> restoreReceipt(call.arguments as? ByteArray, reply)
                    "shareReport" -> shareReport(
                        call.argument<String>("name"), call.argument<String>("mime"),
                        call.argument<ByteArray>("bytes"), reply
                    )
                    "report", "save", "open", "pickWorkoutImage", "takeWorkoutImage" ->
                        launchFileAction(call, reply)
                    else -> reply.notImplemented()
                }
            }
    }

    private fun readReceipt(path: String?, reply: MethodChannel.Result) {
        try {
            val directory = File(filesDir, IMAGE_DIRECTORY).canonicalFile
            val file = path?.let { File(it).canonicalFile }
            if (file == null || file.parentFile != directory || !file.isFile) {
                reply.success(null)
                return
            }
            if (file.length() > MAX_BACKUP_RECEIPT_BYTES) {
                reply.error("receipt_size", "A receipt exceeds the 8 MB backup limit.", null)
                return
            }
            reply.success(file.readBytes())
        } catch (error: Exception) {
            Log.e(TAG, "Could not read managed receipt.", error)
            reply.error("receipt_read", "Could not read a managed receipt.", null)
        }
    }

    private fun restoreReceipt(bytes: ByteArray?, reply: MethodChannel.Result) {
        var file: File? = null
        try {
            require(bytes != null && bytes.isNotEmpty() && bytes.size <= MAX_BACKUP_RECEIPT_BYTES)
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
            require(bounds.outWidth > 0 && bounds.outHeight > 0)
            val directory = File(filesDir, IMAGE_DIRECTORY)
            check(directory.isDirectory || directory.mkdirs())
            file = File(directory, "receipt-${UUID.randomUUID()}.img")
            file.writeBytes(bytes)
            reply.success(file.absolutePath)
        } catch (error: Exception) {
            file?.delete()
            Log.e(TAG, "Could not restore managed receipt.", error)
            reply.error("receipt_restore", "The backup receipt could not be restored.", null)
        }
    }

    private fun shareReport(name: String?, mime: String?, bytes: ByteArray?, reply: MethodChannel.Result) {
        try {
            require(name != null && name.matches(Regex("[A-Za-z0-9._-]{1,100}")))
            require(name != "." && name != "..")
            require(mime == "text/csv" || mime == "application/pdf")
            require(bytes != null && bytes.isNotEmpty() && bytes.size <= 32 * 1024 * 1024)
            val directory = File(cacheDir, "finance_exports/${UUID.randomUUID()}")
            check(directory.mkdirs())
            val file = File(directory, name)
            file.writeBytes(bytes)
            val uri = FileProvider.getUriForFile(this, "${applicationContext.packageName}.fileprovider", file)
            val sharing = Intent(Intent.ACTION_SEND).apply {
                type = mime
                putExtra(Intent.EXTRA_STREAM, uri)
                clipData = ClipData.newRawUri("XTrack report", uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(Intent.createChooser(sharing, "Share XTrack report"))
            reply.success(true)
        } catch (error: Exception) {
            Log.e(TAG, "Could not open report sharing.", error)
            reply.error("share_report", "Could not open Android sharing.", null)
        }
    }

    private fun launchFileAction(
        call: io.flutter.plugin.common.MethodCall,
        reply: MethodChannel.Result
    ) {
        if (pending != null) {
            reply.error("busy", "Another file action is open.", null)
            return
        }
        val report = call.method == "report"
        val pickImage = call.method == "pickWorkoutImage"
        val takeImage = call.method == "takeWorkoutImage"
        if (pickImage || takeImage) {
            val recovered = imagePreferences.getString("recoveredImage", null)
            if (recovered != null && File(recovered).isFile) {
                reply.error(
                    "image_recovery_pending",
                    "Attach or discard the previously selected image first.",
                    null
                )
                return
            }
            if (recovered != null) {
                imagePreferences.edit().remove("recoveredImage").apply()
            }
        }
        val save = call.method == "save" || report
        pending = reply
        payload = if (report) call.argument<ByteArray>("bytes")
        else call.arguments as? ByteArray
        try {
            if (takeImage) {
                imagePreferences.edit().putBoolean("imageRequestPending", true).apply()
                if (checkSelfPermission(Manifest.permission.CAMERA) !=
                    PackageManager.PERMISSION_GRANTED
                ) {
                    requestPermissions(arrayOf(Manifest.permission.CAMERA), CAMERA_PERMISSION_REQUEST)
                } else {
                    launchCamera()
                }
                return
            }

            if (pickImage) {
                imagePreferences.edit().putBoolean("imageRequestPending", true).apply()
            }
            val intent = Intent(
                if (save) Intent.ACTION_CREATE_DOCUMENT else Intent.ACTION_OPEN_DOCUMENT
            )
            intent.addCategory(Intent.CATEGORY_OPENABLE)
            intent.putExtra(Intent.EXTRA_LOCAL_ONLY, true)
            intent.type = when {
                pickImage -> "image/*"
                report -> call.argument<String>("mime")
                save -> "application/octet-stream"
                else -> "*/*"
            }
            if (save) {
                intent.putExtra(
                    Intent.EXTRA_TITLE,
                    if (report) call.argument<String>("name") else "XTrack.xtb"
                )
            }
            startActivityForResult(
                intent,
                when {
                    save -> DOCUMENT_SAVE_REQUEST
                    pickImage -> IMAGE_PICK_REQUEST
                    else -> DOCUMENT_OPEN_REQUEST
                }
            )
        } catch (error: Exception) {
            Log.e(TAG, "Could not open the requested system picker.", error)
            clearPending()
            clearImageRequest()
            if (takeImage) {
                reply.error("camera_unavailable", "Could not open the camera.", null)
            } else if (pickImage) {
                reply.error("gallery_unavailable", "Could not open the photo library.", null)
            } else {
                reply.error("picker", "Could not open the file picker.", null)
            }
        }
    }

    private fun launchCamera() {
        val directory = File(filesDir, IMAGE_DIRECTORY)
        if (!directory.exists() && !directory.mkdirs()) {
            finishImageError("camera_capture_failed", "Could not prepare image storage.")
            return
        }
        val photo = File(directory, "camera-${UUID.randomUUID()}.jpg")
        try {
            cameraUri = FileProvider.getUriForFile(
                this,
                "${applicationContext.packageName}.fileprovider",
                photo
            )
            imagePreferences.edit()
                .putString("cameraUri", cameraUri.toString())
                .putBoolean("imageRequestPending", true)
                .apply()
            val intent = Intent(android.provider.MediaStore.ACTION_IMAGE_CAPTURE)
            intent.putExtra(android.provider.MediaStore.EXTRA_OUTPUT, cameraUri)
            intent.clipData = ClipData.newRawUri("XTrack camera output", cameraUri)
            intent.addFlags(
                Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                    Intent.FLAG_GRANT_READ_URI_PERMISSION
            )
            startActivityForResult(intent, CAMERA_CAPTURE_REQUEST)
        } catch (error: android.content.ActivityNotFoundException) {
            photo.delete()
            Log.e(TAG, "No camera application can handle image capture.", error)
            finishImageError("camera_unavailable", "No camera application is available.")
        } catch (error: Exception) {
            photo.delete()
            Log.e(TAG, "Could not start image capture.", error)
            finishImageError("camera_capture_failed", "Could not start the camera.")
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != CAMERA_PERMISSION_REQUEST) return
        if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) {
            launchCamera()
            return
        }

        val permanentlyDenied =
            !shouldShowRequestPermissionRationale(Manifest.permission.CAMERA)
        val result = pending
        clearPending()
        clearImageRequest()
        result?.error(
            if (permanentlyDenied) "camera_permission_permanently_denied"
            else "camera_permission_denied",
            if (permanentlyDenied) "Camera permission is disabled for XTrack."
            else "Camera permission was denied.",
            null
        )
    }

    private fun openAppSettings(reply: MethodChannel.Result) {
        if (pending != null) {
            reply.error("busy", "Another file action is open.", null)
            return
        }
        pending = reply
        try {
            val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                data = Uri.fromParts("package", packageName, null)
            }
            startActivityForResult(intent, APP_SETTINGS_REQUEST)
        } catch (error: Exception) {
            Log.e(TAG, "Could not open application settings.", error)
            clearPending()
            reply.error("settings_unavailable", "Could not open app settings.", null)
        }
    }

    @Deprecated("Activity result bridge")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == APP_SETTINGS_REQUEST) {
            val result = pending
            clearPending()
            result?.success(
                checkSelfPermission(Manifest.permission.CAMERA) ==
                    PackageManager.PERMISSION_GRANTED
            )
            return
        }
        if (requestCode !in DOCUMENT_SAVE_REQUEST..CAMERA_CAPTURE_REQUEST) return

        val result = pending
        val bytes = payload
        clearPending()
        val uri = data?.data
        val capturedUri = cameraUri
        cameraUri = null
        imagePreferences.edit().remove("cameraUri").apply()

        if (requestCode == CAMERA_CAPTURE_REQUEST) {
            handleCameraResult(resultCode, capturedUri, result)
            return
        }
        if (requestCode == IMAGE_PICK_REQUEST) {
            if (resultCode != Activity.RESULT_OK || uri == null) {
                clearImageRequest()
                result?.success(null)
                return
            }
            copyGalleryImage(uri, result)
            return
        }
        if (result == null || resultCode != Activity.RESULT_OK || uri == null) {
            result?.success(null)
            return
        }

        Thread {
            try {
                val value: Any = when (requestCode) {
                    DOCUMENT_SAVE_REQUEST -> {
                        requireNotNull(contentResolver.openOutputStream(uri, "wt"))
                            .use { it.write(requireNotNull(bytes)) }
                        true
                    }
                    DOCUMENT_OPEN_REQUEST ->
                        requireNotNull(contentResolver.openInputStream(uri)).use { input ->
                            val output = ByteArrayOutputStream()
                            val buffer = ByteArray(8192)
                            while (true) {
                                val count = input.read(buffer)
                                if (count < 0) break
                                require(output.size() + count <= MAX_FILE_BYTES) {
                                    "Backup exceeds 32 MB"
                                }
                                output.write(buffer, 0, count)
                            }
                            output.toByteArray()
                        }
                    else -> return@Thread
                }
                runOnUiThread { result.success(value) }
            } catch (error: Exception) {
                Log.e(TAG, "File operation failed.", error)
                runOnUiThread { result.error("file", "Could not read or write the file.", null) }
            }
        }.start()
    }

    private fun handleCameraResult(
        resultCode: Int,
        capturedUri: Uri?,
        result: MethodChannel.Result?
    ) {
        val file = capturedUri?.lastPathSegment?.let { File(File(filesDir, IMAGE_DIRECTORY), it) }
        if (resultCode != Activity.RESULT_OK) {
            file?.delete()
            clearImageRequest()
            result?.success(null)
            return
        }
        if (file == null ||
            !file.isFile ||
            file.length() == 0L ||
            file.length() > MAX_FILE_BYTES
        ) {
            file?.delete()
            clearImageRequest()
            if (result != null) {
                result.error("camera_capture_failed", "The camera did not save an image.", null)
            }
            return
        }
        finishImageSelection(file.absolutePath, result)
    }

    private fun copyGalleryImage(uri: Uri, result: MethodChannel.Result?) {
        Thread {
            var target: File? = null
            try {
                val directory = File(filesDir, IMAGE_DIRECTORY)
                require(directory.exists() || directory.mkdirs()) {
                    "Could not create image storage."
                }
                val extension = when (contentResolver.getType(uri)) {
                    "image/jpeg" -> "jpg"
                    "image/png" -> "png"
                    "image/webp" -> "webp"
                    "image/gif" -> "gif"
                    "image/heic" -> "heic"
                    "image/heif" -> "heif"
                    else -> "img"
                }
                val imageFile = File(directory, "image-${UUID.randomUUID()}.$extension")
                target = imageFile
                var total = 0L
                requireNotNull(contentResolver.openInputStream(uri)).use { input ->
                    imageFile.outputStream().use { output ->
                        val buffer = ByteArray(8192)
                        while (true) {
                            val count = input.read(buffer)
                            if (count < 0) break
                            total += count
                            require(total <= MAX_FILE_BYTES) { "Image exceeds 32 MB." }
                            output.write(buffer, 0, count)
                        }
                    }
                }
                require(imageFile.length() > 0) { "The selected image is empty." }
                runOnUiThread { finishImageSelection(imageFile.absolutePath, result) }
            } catch (error: Exception) {
                target?.delete()
                Log.e(TAG, "Could not copy the selected image.", error)
                clearImageRequest()
                runOnUiThread {
                    result?.error("image_file_error", "Could not load the selected image.", null)
                }
            }
        }.start()
    }

    private fun finishImageSelection(path: String, result: MethodChannel.Result?) {
        Thread {
            val saved = imagePreferences.edit()
                .putString("recoveredImage", path)
                .remove("cameraUri")
                .remove("imageRequestPending")
                .commit()
            if (!saved) deleteManagedImage(path)
            runOnUiThread {
                cameraUri = null
                if (saved) {
                    result?.success(path)
                } else {
                    Log.e(TAG, "Could not persist the pending image reference.")
                    result?.error(
                        "image_recovery_failed",
                        "Could not safely save the selected image.",
                        null
                    )
                }
            }
        }.start()
    }

    private fun finishImageError(code: String, message: String) {
        val result = pending
        clearPending()
        clearImageRequest()
        result?.error(code, message, null)
    }

    private fun clearPending() {
        pending = null
        payload = null
    }

    private fun clearImageRequest() {
        imagePreferences.edit()
            .remove("cameraUri")
            .remove("imageRequestPending")
            .apply()
        cameraUri = null
    }

    private fun deleteManagedImage(path: String): Boolean {
        return try {
            val directory = File(filesDir, IMAGE_DIRECTORY).canonicalFile
            val file = File(path).canonicalFile
            if (file.parentFile != directory) false
            else !file.exists() || file.delete()
        } catch (error: Exception) {
            Log.e(TAG, "Could not remove a managed image.", error)
            false
        }
    }

    companion object {
        private const val TAG = "XTrackImagePicker"
        private const val IMAGE_DIRECTORY = "workout_banners"
        private const val MAX_FILE_BYTES = 32L * 1024 * 1024
        private const val DOCUMENT_SAVE_REQUEST = 701
        private const val DOCUMENT_OPEN_REQUEST = 702
        private const val IMAGE_PICK_REQUEST = 703
        private const val MAX_BACKUP_RECEIPT_BYTES = 8 * 1024 * 1024
        private const val CAMERA_CAPTURE_REQUEST = 704
        private const val CAMERA_PERMISSION_REQUEST = 705
        private const val APP_SETTINGS_REQUEST = 706
    }
}
