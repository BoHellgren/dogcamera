package se.ndssoft.dog_camera

import android.content.Context
import android.graphics.*
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import android.util.Log
import androidx.exifinterface.media.ExifInterface
import com.google.mediapipe.framework.image.BitmapImageBuilder
import com.google.mediapipe.tasks.core.BaseOptions
import com.google.mediapipe.tasks.core.Delegate
import com.google.mediapipe.tasks.vision.imageclassifier.ImageClassifier
import com.google.mediapipe.tasks.vision.objectdetector.ObjectDetector
import java.io.ByteArrayOutputStream
import java.io.File

/** Still-image work runs on the photo worker while the live camera is paused. */
object ImageLab {
    private const val TAG = "DogImageTest"
    private const val DOG_THRESHOLD = 0.20f
    // MPImage.close() recycles the bitmap it owns. Each inference must own a
    // separate copy; the source is still needed for detection, crops and previews.
    private fun inferenceImage(bitmap: Bitmap) = BitmapImageBuilder(
        checkNotNull(bitmap.copy(Bitmap.Config.ARGB_8888, false)) {
            "Could not copy image for inference"
        }
    ).build()

    fun decode(file: File, maxSide: Int = Int.MAX_VALUE): Bitmap {
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.path, options)
        require(options.outWidth > 0 && options.outHeight > 0) { "Cannot decode image" }
        var sample = 1
        while (maxOf(options.outWidth, options.outHeight) / sample > maxSide) sample *= 2
        val raw = BitmapFactory.decodeFile(file.path, BitmapFactory.Options().apply { inSampleSize = sample })
            ?: error("Cannot decode image")
        val exif = ExifInterface(file)
        val matrix = Matrix().apply {
            postRotate(exif.rotationDegrees.toFloat())
            if (exif.isFlipped) postScale(-1f, 1f)
        }
        val upright = Bitmap.createBitmap(raw, 0, 0, raw.width, raw.height, matrix, true)
        if (upright !== raw) raw.recycle()
        return upright
    }

    fun annotate(path: String, lines: List<String>) {
        if (lines.isEmpty()) return
        val source = decode(File(path))
        val bitmap = source.copy(Bitmap.Config.ARGB_8888, true)
        source.recycle()
        try {
            val scale = bitmap.width / 400f
            val margin = 16 * scale
            val padding = 14 * scale
            val paint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = Color.WHITE; textSize = 18 * scale; typeface = Typeface.DEFAULT_BOLD
            }
            val layout = StaticLayout.Builder.obtain(lines.take(6).joinToString("\n"), 0,
                lines.take(6).joinToString("\n").length, paint,
                (bitmap.width - 2 * margin - 2 * padding).toInt().coerceAtLeast(1))
                .setAlignment(Layout.Alignment.ALIGN_NORMAL).setIncludePad(false).build()
            val canvas = Canvas(bitmap)
            canvas.drawRoundRect(margin, margin, bitmap.width - margin,
                margin + layout.height + 2 * padding, 12 * scale, 12 * scale,
                Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.argb(166, 0, 0, 0) })
            canvas.save(); canvas.translate(margin + padding, margin + padding); layout.draw(canvas); canvas.restore()
            File(path).outputStream().use { check(bitmap.compress(Bitmap.CompressFormat.JPEG, 95, it)) }
        } finally { bitmap.recycle() }
    }

    private fun preview(bitmap: Bitmap): ByteArray {
        val ratio = minOf(1f, 900f / maxOf(bitmap.width, bitmap.height))
        val small = Bitmap.createScaledBitmap(bitmap, (bitmap.width * ratio).toInt(), (bitmap.height * ratio).toInt(), true)
        return try { ByteArrayOutputStream().use { stream ->
            small.compress(Bitmap.CompressFormat.JPEG, 92, stream); stream.toByteArray()
        } } finally { if (small !== bitmap) small.recycle() }
    }

    fun test(context: Context, file: File): Map<String, Any> {
        val metadata = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.path, metadata)
        val exif = ExifInterface(file)
        val source = decode(file, 2048)
        Log.i(TAG, "START original=${metadata.outWidth}x${metadata.outHeight}, " +
            "EXIF rotation=${exif.rotationDegrees}, flipped=${exif.isFlipped}, " +
            "upright=${source.width}x${source.height}, delegate=CPU, threshold=$DOG_THRESHOLD")
        try {
            val classifier = ImageClassifier.createFromOptions(context,
                ImageClassifier.ImageClassifierOptions.builder().setBaseOptions(BaseOptions.builder()
                    .setDelegate(Delegate.CPU).setModelAssetPath("dogs_metadata.tflite").build()).setMaxResults(2).build())
            try {
                fun classify(bitmap: Bitmap): List<Map<String, Any>> {
                    val input = inferenceImage(bitmap)
                    return try { classifier.classify(input).classificationResult().classifications()
                        .flatMap { it.categories() }.sortedByDescending { it.score() }.take(2)
                        .map { mapOf("breed" to it.categoryName().replace(Regex("^n[0-9]+\\s+"), "")
                            .replace('_', ' ').replaceFirstChar { c -> c.uppercase() }, "score" to it.score()) }
                    } finally { input.close() }
                }
                val answer = mutableMapOf<String, Any>("original" to preview(source), "fullResults" to classify(source),
                    "size" to "${source.width} × ${source.height}")
                val detector = ObjectDetector.createFromOptions(context,
                    ObjectDetector.ObjectDetectorOptions.builder().setBaseOptions(BaseOptions.builder()
                        .setDelegate(Delegate.CPU).setModelAssetPath("efficientdet_lite0.tflite").build())
                        // Retain low-score model outputs for diagnostics; the
                        // 0.20 acceptance threshold is applied below, before selection.
                        .setScoreThreshold(0f).setMaxResults(90).build())
                val input = inferenceImage(source)
                val box = try {
                    val detections = detector.detect(input).detections()
                    val ranked = detections.flatMap { d -> d.categories().map { c -> d to c } }
                        .sortedByDescending { it.second.score() }
                    Log.i(TAG, "Returned ${detections.size} detections (postprocessed model outputs, not raw logits)")
                    ranked.take(15).forEachIndexed { index, (d, c) ->
                        Log.i(TAG, "TOP ${index + 1}: class=${c.categoryName()}, index=${c.index()}, " +
                            "score=${c.score()}, box=${d.boundingBox()}, " +
                            "passesThreshold=${c.score() >= DOG_THRESHOLD}")
                    }
                    // The detector can mistake a dog for these visually similar classes.
                    // Prefer an actual dog; use alternatives only when no dog passes.
                    val possibleDog = setOf("dog", "cat", "bear", "teddy bear", "sheep")
                    val candidates = ranked.filter { it.second.categoryName() in possibleDog }
                    candidates.forEach { (d, c) ->
                        Log.i(TAG, "CANDIDATE class=${c.categoryName()}, score=${c.score()}, " +
                            "box=${d.boundingBox()}, passesThreshold=${c.score() >= DOG_THRESHOLD}")
                    }
                    val eligible = candidates.filter { it.second.score() >= DOG_THRESHOLD }
                    val dogs = eligible.filter { it.second.categoryName() == "dog" }
                    val pool = dogs.ifEmpty { eligible }
                    val selected = pool.take(5)
                        .maxByOrNull { (d, _) -> d.boundingBox().width() * d.boundingBox().height() }
                    when {
                        selected != null -> Log.i(TAG, "ACCEPT class=${selected.second.categoryName()}, " +
                            "score=${selected.second.score()}, fallback=${dogs.isEmpty()}, " +
                            "box=${selected.first.boundingBox()}")
                        candidates.isEmpty() -> Log.i(TAG, "REJECT: no possible-dog category in returned outputs; " +
                            "best class=${ranked.firstOrNull()?.second?.categoryName()}, " +
                            "score=${ranked.firstOrNull()?.second?.score()}. " +
                            "Absence does not prove zero probability; model postprocessing limits outputs.")
                        else -> Log.i(TAG, "REJECT: best candidate class=${candidates.first().second.categoryName()}, " +
                            "score=${candidates.first().second.score()} below $DOG_THRESHOLD")
                    }
                    selected?.first?.boundingBox()
                } finally { input.close(); detector.close() }
                if (box != null) {
                    val crop = BreedInput.prepare(source, box)
                    try {
                        // Lossless preview of the exact pixels supplied to the classifier.
                        answer["crop"] = ByteArrayOutputStream().use { stream ->
                            check(crop.compress(Bitmap.CompressFormat.PNG, 100, stream))
                            stream.toByteArray()
                        }
                        answer["cropResults"] = classify(crop)
                    } finally { crop.recycle() }
                }
                return answer
            } finally { classifier.close() }
        } finally { source.recycle() }
    }
}
