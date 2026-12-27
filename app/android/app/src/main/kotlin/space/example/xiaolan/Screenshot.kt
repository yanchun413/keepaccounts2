package space.example.xiaolan

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import java.io.ByteArrayOutputStream

internal fun compressScreenshot(path: String, limit: Int): ByteArray {
    val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeFile(path, options)
    require(options.outWidth > 0 && options.outHeight > 0)
    options.inJustDecodeBounds = false
    options.inSampleSize = 1
    while (options.outWidth.toLong() * options.outHeight / options.inSampleSize / options.inSampleSize > 8000000L) {
        options.inSampleSize *= 2
    }
    var bitmap = requireNotNull(BitmapFactory.decodeFile(path, options))
    try {
        val orientation = runCatching { ExifInterface(path).getAttributeInt(ExifInterface.TAG_ORIENTATION, 1) }.getOrDefault(1)
        val rotation = when (orientation) { 3,4 -> 180f; 5,6 -> 90f; 7,8 -> 270f; else -> 0f }
        if (orientation in 2..8) {
            val matrix = Matrix().apply {
                setRotate(rotation)
                if (orientation in listOf(2,4,5,7)) postScale(-1f, 1f)
            }
            val rotated = Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true)
            if (bitmap !== rotated) bitmap.recycle()
            bitmap = rotated
        }
        val buffer = ByteArrayOutputStream()
        while (true) {
            for (quality in listOf(92, 83, 74)) {
                buffer.reset()
                check(bitmap.compress(Bitmap.CompressFormat.JPEG, quality, buffer))
                if (buffer.size() <= limit) return buffer.toByteArray()
            }
            val small = Bitmap.createScaledBitmap(bitmap, maxOf(1, bitmap.width * 4 / 5), maxOf(1, bitmap.height * 4 / 5), true)
            check(small !== bitmap)
            bitmap.recycle()
            bitmap = small
        }
    } finally {
        bitmap.recycle()
    }
}
