package se.ndssoft.dog_camera

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.RectF
import kotlin.math.ceil
import kotlin.math.floor

/** Shared live/file preprocessing. The caller owns the returned bitmap. */
object BreedInput {
    const val SIZE = 224

    fun prepare(image: Bitmap, box: RectF): Bitmap {
        require(box.width() > 0 && box.height() > 0) { "Empty dog bounds" }
        val marginX = box.width() * 0.2f
        val marginY = box.height() * 0.2f
        val left = floor((box.left - marginX).toDouble()).toInt().coerceIn(0, image.width - 1)
        val top = floor((box.top - marginY).toDouble()).toInt().coerceIn(0, image.height - 1)
        val right = ceil((box.right + marginX).toDouble()).toInt().coerceIn(left + 1, image.width)
        val bottom = ceil((box.bottom + marginY).toDouble()).toInt().coerceIn(top + 1, image.height)
        val source = Rect(left, top, right, bottom)
        val scale = SIZE.toFloat() / maxOf(source.width(), source.height())
        val width = source.width() * scale
        val height = source.height() * scale
        val x = (SIZE - width) / 2f
        val y = (SIZE - height) / 2f
        return Bitmap.createBitmap(SIZE, SIZE, Bitmap.Config.ARGB_8888).also { result ->
            Canvas(result).apply {
                drawColor(Color.rgb(128, 128, 128))
                drawBitmap(image, source, RectF(x, y, x + width, y + height),
                    Paint(Paint.FILTER_BITMAP_FLAG))
            }
        }
    }
}
