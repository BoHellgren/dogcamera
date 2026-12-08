package se.ndssoft.dog_camera

import android.content.Context
import android.graphics.Bitmap
import android.graphics.RectF
import android.os.Process
import android.os.SystemClock
import android.util.Log
import com.google.mediapipe.framework.image.BitmapImageBuilder
import com.google.mediapipe.tasks.core.BaseOptions
import com.google.mediapipe.tasks.core.Delegate
import com.google.mediapipe.tasks.vision.imageclassifier.ImageClassifier
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/** Called by the detection worker; inference never blocks that worker. */
class BreedClassifier(private val context: Context) {
    private val worker = Executors.newSingleThreadExecutor { task ->
        Thread({ Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND); task.run() }, "DogBreeds")
    }
    private val busy = AtomicBoolean(false)
    private var classifier: ImageClassifier? = null
    @Volatile private var generation = 0L
    @Volatile private var latest: Prediction? = null
    @Volatile private var failed = false
    private var view = ""
    private var lastDogSeen = 0L
    @Volatile private var nextStart = 0L
    private var sequence = 0L // Only written by the classification worker.
    private var previousBox: RectF? = null
    private data class Prediction(val generation: Long, val id: Long, val rows: List<Map<String, Any>>)

    private fun snapshot(): Map<String, Any> {
        val prediction = latest?.takeIf { it.generation == generation }
        return mapOf("breedGeneration" to generation, "breedId" to (prediction?.id ?: -1L),
            "breeds" to (prediction?.rows ?: emptyList()))
    }

    fun update(image: Bitmap, box: RectF?, viewKey: String): Map<String, Any> {
        val now = SystemClock.elapsedRealtime()
        // Conservative spatial continuity, not individual dog identification.
        val previous = previousBox
        val changedSubject = box != null && previous != null &&
            (!RectF.intersects(box, previous) ||
                box.width() * box.height() / (previous.width() * previous.height()) !in 0.25f..4f)
        // A missed detection or a moving box does not mean a different dog.
        if (view != viewKey || changedSubject || (lastDogSeen != 0L && now - lastDogSeen >= 3000)) {
            generation++
            latest = null
            lastDogSeen = 0L
            previousBox = null
        }
        view = viewKey
        if (box == null) return snapshot()
        previousBox = RectF(box)
        lastDogSeen = now
        if (!failed && now >= nextStart && busy.compareAndSet(false, true)) {
            val token = generation
            // Copy only the 224-pixel input before the detector recycles its frame.
            val owned = try { BreedInput.prepare(image, box) } catch (error: Exception) {
                busy.set(false)
                throw error
            }
            nextStart = now + 1000 // At most once a second; no queued frames.
            worker.execute {
                val start = SystemClock.elapsedRealtime()
                try {
                    val task = classifier ?: ImageClassifier.createFromOptions(context,
                        ImageClassifier.ImageClassifierOptions.builder()
                            .setBaseOptions(BaseOptions.builder().setDelegate(Delegate.CPU)
                                .setModelAssetPath("dogs_metadata.tflite").build())
                            // Omit maxResults to return every category. The Android
                            // builder rejects non-positive values, including -1.
                            .setScoreThreshold(0f).build()).also { classifier = it }
                    val input = BitmapImageBuilder(owned).build()
                    try {
                        val rows = task.classify(input).classificationResult().classifications()
                            .flatMap { it.categories() }.sortedByDescending { it.score() }
                            .map { mapOf<String, Any>("breed" to it.categoryName()
                                .replace(Regex("^n[0-9]+\\s+"), "").replace('_', ' ')
                                .replaceFirstChar { char -> char.uppercase() }, "score" to it.score()) }
                        if (generation == token && rows.isNotEmpty()) latest = Prediction(token, ++sequence, rows)
                        Log.d("DogBreeds", "CPU classification ${SystemClock.elapsedRealtime() - start} ms")
                    } finally { input.close() }
                } catch (error: Exception) {
                    failed = true
                    Log.e("DogBreeds", "Breed classification unavailable; detection continues", error)
                } finally {
                    // Leave CPU idle between classifications, even on slower phones.
                    nextStart = SystemClock.elapsedRealtime() + 1000
                    owned.recycle(); busy.set(false)
                }
            }
        }
        return snapshot()
    }

    fun close() {
        generation++
        worker.execute { classifier?.close(); classifier = null }
        worker.shutdown()
    }
}
