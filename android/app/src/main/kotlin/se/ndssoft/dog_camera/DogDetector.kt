package se.ndssoft.dog_camera

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Matrix
import android.os.SystemClock
import android.util.Log
import com.google.mediapipe.framework.image.BitmapImageBuilder
import com.google.mediapipe.tasks.core.BaseOptions
import com.google.mediapipe.tasks.core.Delegate
import com.google.mediapipe.tasks.vision.core.RunningMode
import com.google.mediapipe.tasks.vision.objectdetector.ObjectDetector
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import android.os.Handler
import android.os.Looper
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.roundToInt

class DogDetector(context: Context, messenger: BinaryMessenger) {
    private val context = context.applicationContext
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val channel = MethodChannel(messenger, "se.ndssoft.dog_camera/detector")
    private var detector: ObjectDetector? = null
    private var delegate = Delegate.GPU
    private val breeds = BreedClassifier(this.context)
    private val possibleDog = setOf("dog", "cat", "bear", "teddy bear", "sheep")

    // Creation, inference and disposal must share a thread for the GPU delegate.
    private fun createDetector(): ObjectDetector = ObjectDetector.createFromOptions(context,
        ObjectDetector.ObjectDetectorOptions.builder()
            .setBaseOptions(BaseOptions.builder()
                .setDelegate(delegate)
                .setModelAssetPath("efficientdet_lite0.tflite").build())
            .setRunningMode(RunningMode.IMAGE)
            // Filter after inference: some GPU implementations cannot apply
            // a category allowlist. Keep all results so people cannot hide dogs.
            // .setScoreThreshold(0.4f).setMaxResults(90).build())
            .setScoreThreshold(0.25f).setMaxResults(90).build())
            // .setScoreThreshold(0.4f).setMaxResults(-1).build())

    private fun useCpu(error: Exception) {
        Log.w("DogDetector", "GPU unavailable; using CPU", error)
        runCatching { detector?.close() }
        detector = null
        delegate = Delegate.CPU
        detector = createDetector()
    }

    init {
        channel.setMethodCallHandler { call, result ->
            if (call.method != "detect") result.notImplemented()
            else worker.execute {
                try {
                    val answer = detect(call.arguments as Map<*, *>)
                    main.post { result.success(answer) }
                } catch (error: Exception) {
                    Log.e("DogDetector", "Detection failed", error)
                    main.post { result.error("DETECTION_FAILED", error.message, null) }
                }
            }
        }
    }

    private fun detect(args: Map<*, *>): Map<String, Any> {
        if (detector == null) {
            try {
                detector = createDetector()
            } catch (error: Exception) {
                if (delegate != Delegate.GPU) throw error
                useCpu(error)
            }
        }
        val preparationStart = SystemClock.elapsedRealtime()
        val width = args["width"] as Int
        val height = args["height"] as Int
        val planes = args["planes"] as List<*>
        require(planes.size == 3) { "Expected three YUV420 planes" }
        val maps = planes.map { it as Map<*, *> }
        val bytes = maps.map { it["bytes"] as ByteArray }
        val rows = maps.map { it["rowStride"] as Int }
        val pixels = maps.map { it["pixelStride"] as Int }
        // Convert directly to a bounded RGB image off the UI thread. Respect
        // each plane's row/pixel stride (including padded/interleaved chroma).
        val factor = 640.0 / max(width, height).coerceAtLeast(640)
        val w = (width * factor).roundToInt().coerceAtLeast(1)
        val h = (height * factor).roundToInt().coerceAtLeast(1)
        val rgb = IntArray(w * h)
        for (y in 0 until h) for (x in 0 until w) {
            val sx = x * width / w
            val sy = y * height / h
            val yy = (bytes[0][sy * rows[0] + sx * pixels[0]].toInt() and 255) - 16
            val u = (bytes[1][(sy / 2) * rows[1] + (sx / 2) * pixels[1]].toInt() and 255) - 128
            val v = (bytes[2][(sy / 2) * rows[2] + (sx / 2) * pixels[2]].toInt() and 255) - 128
            val c = yy.coerceAtLeast(0) * 298
            val r = ((c + 409 * v + 128) shr 8).coerceIn(0, 255)
            val g = ((c - 100 * u - 208 * v + 128) shr 8).coerceIn(0, 255)
            val b = ((c + 516 * u + 128) shr 8).coerceIn(0, 255)
            rgb[y * w + x] = (255 shl 24) or (r shl 16) or (g shl 8) or b
        }
        val raw = Bitmap.createBitmap(rgb, w, h, Bitmap.Config.ARGB_8888)
        val rotation = args["rotation"] as Int
        val upright = if (rotation == 0) raw else Bitmap.createBitmap(
            raw, 0, 0, w, h, Matrix().apply { postRotate(rotation.toFloat()) }, true)
        val image = BitmapImageBuilder(upright).build()
        try {
            val inferenceStart = SystemClock.elapsedRealtime()
            val detections = try {
                detector!!.detect(image)
            } catch (error: Exception) {
                if (delegate != Delegate.GPU) throw error
                useCpu(error)
                detector!!.detect(image)
            }
            val inferenceMs = SystemClock.elapsedRealtime() - inferenceStart
            // All returned categories already pass the detector's 0.25 threshold.
            // Prefer dogs; otherwise reuse similar-animal detections as candidates.
            val candidates = detections.detections().mapNotNull { detection ->
                val category = detection.categories()
                    .filter { it.categoryName() in possibleDog }
                    .maxByOrNull { it.score() }
                category?.let { detection to it }
            }
            val dogs = candidates.filter { it.second.categoryName() == "dog" }
            val dog = dogs.ifEmpty { candidates }
                .sortedByDescending { it.second.score() }
                .take(5).maxByOrNull { (detection, _) ->
                    detection.boundingBox().width() * detection.boundingBox().height()
                }?.first
            val result = mutableMapOf<String, Any>("width" to upright.width, "height" to upright.height)
            result["delegate"] = delegate.name
            result["preparationMs"] = inferenceStart - preparationStart
            result["inferenceMs"] = inferenceMs
            result.putAll(try {
                breeds.update(upright, dog?.boundingBox(), "${args["revision"]}:$rotation")
            } catch (error: Exception) {
                Log.e("DogBreeds", "Unable to prepare crop; detection continues", error)
                mapOf<String, Any>("breeds" to emptyList<Map<String, Any>>())
            })
            dog?.boundingBox()?.let { box ->
                result["box"] = listOf(box.left, box.top, box.right, box.bottom)
            }
            return result
        } finally {
            image.close()
            if (upright !== raw) upright.recycle()
            raw.recycle()
        }
    }

    fun close() {
        channel.setMethodCallHandler(null)
        worker.execute { detector?.close(); detector = null; breeds.close() }
        worker.shutdown()
    }
}
