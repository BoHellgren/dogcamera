package se.ndssoft.dog_camera

import android.content.ClipData
import android.content.ActivityNotFoundException
import android.content.ContentUris
import android.content.ContentValues
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private var imageTestResult: MethodChannel.Result? = null
    private var dogDetector: DogDetector? = null
    private val photoWorker = Executors.newSingleThreadExecutor()
    private val preferences by lazy { getSharedPreferences("photos", MODE_PRIVATE) }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        dogDetector = DogDetector(this, flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "se.ndssoft.dog_camera/photos")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getShutterSound" -> result.success(preferences.getBoolean("shutterSound", true))
                    "setShutterSound" -> {
                        preferences.edit().putBoolean("shutterSound", call.argument<Boolean>("enabled") ?: true).apply()
                        result.success(null)
                    }
                    "openWebLink" -> {
                        val uri = Uri.parse(call.argument<String>("url") ?: "")
                        if (uri.scheme != "https" || uri.host.isNullOrEmpty()) {
                            result.error("INVALID_URL", "Expected an HTTPS link", null)
                        } else try {
                            startActivity(Intent(Intent.ACTION_VIEW, uri))
                            result.success(null)
                        } catch (error: Exception) {
                            result.error("OPEN_FAILED", "Could not open this link", null)
                        }
                    }
                    "openWikipedia" -> {
                        val breed = call.argument<String>("breed")?.trim()
                        if (breed.isNullOrEmpty()) {
                            result.error("NO_BREED", "No breed selected", null)
                        } else try {
                            val uri = Uri.Builder().scheme("https").authority("en.wikipedia.org")
                                .appendPath("wiki").appendPath(breed.replace(' ', '_')).build()
                            startActivity(Intent(Intent.ACTION_VIEW, uri))
                            result.success(null)
                        } catch (error: Exception) {
                            result.error("OPEN_FAILED", "Could not open Wikipedia", null)
                        }
                    }
                    "testImage" -> {
                        if (imageTestResult != null) result.error("BUSY", "Image test already running", null)
                        else {
                            imageTestResult = result
                            try { startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                                type = "image/*"; addCategory(Intent.CATEGORY_OPENABLE)
                            }, 4021) } catch (error: Exception) {
                                imageTestResult = null; result.error("PICK_FAILED", error.message, null)
                            }
                        }
                    }
                    "annotatePhoto" -> photoWorker.execute {
                        try {
                            ImageLab.annotate(call.argument<String>("path")!!, call.argument<List<String>>("lines") ?: emptyList())
                            runOnUiThread { result.success(null) }
                        } catch (error: Exception) { runOnUiThread { result.error("ANNOTATE_FAILED", error.message, null) } }
                    }
                    "savePhoto" -> {
                        val path = call.argument<String>("path")
                        if (path == null) {
                            result.error("INVALID_PATH", "Missing photo path", null)
                        } else photoWorker.execute {
                            try {
                                val uri = savePhoto(path)
                                runOnUiThread { result.success(uri.toString()) }
                            } catch (error: Exception) {
                                runOnUiThread { result.error("SAVE_FAILED", error.message, null) }
                            }
                        }
                    }
                    "openLatestPhoto" -> photoWorker.execute {
                        try {
                            val uri = latestPhoto()
                            runOnUiThread {
                                try {
                                    if (uri == null) {
                                        result.error("NO_PHOTO", "Take a photo first, or the saved photo may have been deleted.", null)
                                    } else {
                                        val intent = Intent(Intent.ACTION_VIEW).apply {
                                            setDataAndType(uri, contentResolver.getType(uri) ?: "image/*")
                                            clipData = ClipData.newRawUri("Photo", uri)
                                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                        }
                                        // Use Samsung Gallery when available; other phones
                                        // use their default image viewer.
                                        try {
                                            startActivity(Intent(intent).setPackage("com.sec.android.gallery3d"))
                                        } catch (_: ActivityNotFoundException) {
                                            startActivity(intent)
                                        }
                                        result.success(null)
                                    }
                                } catch (error: Exception) {
                                    result.error("OPEN_FAILED", "No app could open this photo.", null)
                                }
                            }
                        } catch (error: Exception) {
                            runOnUiThread { result.error("OPEN_FAILED", error.message, null) }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun savePhoto(path: String): Uri {
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, "DogCamera_${UUID.randomUUID()}.jpg")
            put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
            if (Build.VERSION.SDK_INT >= 29) {
                put(MediaStore.Images.Media.RELATIVE_PATH, "Pictures/Dog Camera")
                put(MediaStore.Images.Media.IS_PENDING, 1)
            }
        }
        val uri = contentResolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
            ?: error("Could not create gallery photo")
        try {
            val output = contentResolver.openOutputStream(uri) ?: error("Cannot write photo")
            output.use { destination -> File(path).inputStream().use { it.copyTo(destination) } }
            if (Build.VERSION.SDK_INT >= 29) {
                contentResolver.update(uri, ContentValues().apply {
                    put(MediaStore.Images.Media.IS_PENDING, 0)
                }, null, null)
            }
        } catch (error: Exception) {
            contentResolver.delete(uri, null, null)
            throw error
        }
        preferences.edit().putString("latestUri", uri.toString()).apply()
        return uri
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != 4021) return
        val result = imageTestResult ?: return
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null) {
            imageTestResult = null; result.success(null); return
        }
        photoWorker.execute {
            val temp = File.createTempFile("breed_test_", ".image", cacheDir)
            try {
                contentResolver.openInputStream(uri)?.use { input -> temp.outputStream().use { input.copyTo(it) } }
                    ?: error("Cannot read selected image")
                val answer = ImageLab.test(this, temp)
                runOnUiThread { imageTestResult = null; result.success(answer) }
            } catch (error: Exception) {
                runOnUiThread { imageTestResult = null; result.error("TEST_FAILED", error.message, null) }
            } finally { temp.delete() }
        }
    }

    private fun readable(uri: Uri): Boolean = try {
        contentResolver.openAssetFileDescriptor(uri, "r")?.use { true } ?: false
    } catch (_: Exception) { false }

    private fun latestPhoto(): Uri? {
        preferences.getString("latestUri", null)?.let {
            val uri = Uri.parse(it)
            if (readable(uri)) return uri
        }
        // Recover photos saved by the earlier Gal-based build without requesting
        // access to unrelated images in the user's library.
        if (Build.VERSION.SDK_INT >= 29) {
            val collection = MediaStore.Images.Media.EXTERNAL_CONTENT_URI
            contentResolver.query(
                collection, arrayOf(MediaStore.Images.Media._ID),
                "${MediaStore.Images.Media.OWNER_PACKAGE_NAME} = ? AND ${MediaStore.Images.Media.IS_PENDING} = 0",
                arrayOf(packageName), "${MediaStore.Images.Media._ID} DESC"
            )?.use { cursor ->
                while (cursor.moveToNext()) {
                    val uri = ContentUris.withAppendedId(collection, cursor.getLong(0))
                    if (readable(uri)) return uri
                }
            }
        }
        return null
    }

    override fun onDestroy() {
        dogDetector?.close()
        photoWorker.shutdown()
        super.onDestroy()
    }
}
