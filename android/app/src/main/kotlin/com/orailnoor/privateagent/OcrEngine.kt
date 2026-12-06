package com.orailnoor.privateagent

import android.graphics.Bitmap
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.TextRecognizer
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import java.util.concurrent.TimeUnit
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * On-device OCR using the bundled ML Kit Latin text recognizer.
 *
 * The bundled artifact ships its model inside the APK, so it works offline and
 * does not depend on Google Play Services downloading a model at runtime. It
 * includes armeabi-v7a native libraries for 32-bit ARM devices.
 */
object OcrEngine {
    private data class OcrLine(
        val text: String,
        val left: Int,
        val top: Int,
        val right: Int,
        val bottom: Int,
    )

    private val recognizer: TextRecognizer by lazy {
        TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
    }

    /**
     * Recognizes [bitmap] and returns lines in real screen coordinates.
     *
     * [offsetX]/[offsetY] is the top-left of the captured region on screen and
     * [scaleX]/[scaleY] map bitmap pixels back to screen pixels.
     */
    fun recognize(
        bitmap: Bitmap,
        offsetX: Int,
        offsetY: Int,
        scaleX: Double,
        scaleY: Double,
    ): List<Map<String, Any>> {
        val input = InputImage.fromBitmap(bitmap, 0)
        val recognized = Tasks.await(recognizer.process(input), 20, TimeUnit.SECONDS)

        val rawLines = mutableListOf<OcrLine>()
        for (block in recognized.textBlocks) {
            for (line in block.lines) {
                val box = line.boundingBox ?: continue
                val content = line.text.trim()
                if (content.isEmpty()) continue
                rawLines.add(
                    OcrLine(
                        text = content,
                        left = offsetX + (box.left * scaleX).roundToInt(),
                        top = offsetY + (box.top * scaleY).roundToInt(),
                        right = offsetX + (box.right * scaleX).roundToInt(),
                        bottom = offsetY + (box.bottom * scaleY).roundToInt(),
                    ),
                )
            }
        }

        val merged = mergeLines(rawLines)
            .distinctBy { "${it.text}|${it.left},${it.top},${it.right},${it.bottom}" }
            .take(MAX_LINES)

        return merged.map {
            mapOf(
                "text" to it.text,
                "bounds" to listOf(it.left, it.top, it.right, it.bottom),
            )
        }
    }

    private const val MAX_LINES = 150

    /** Joins boxes that sit on the same visual line into a single line. */
    private fun mergeLines(lines: List<OcrLine>): List<OcrLine> {
        val sorted = lines.sortedWith(compareBy({ it.top }, { it.left }))
        val merged = mutableListOf<OcrLine>()
        for (line in sorted) {
            val previous = merged.lastOrNull()
            if (previous != null && sameVisualLine(previous, line)) {
                merged[merged.lastIndex] = previous.copy(
                    text = "${previous.text} ${line.text}".trim(),
                    left = min(previous.left, line.left),
                    top = min(previous.top, line.top),
                    right = max(previous.right, line.right),
                    bottom = max(previous.bottom, line.bottom),
                )
            } else {
                merged.add(line)
            }
        }
        return merged
    }

    private fun sameVisualLine(a: OcrLine, b: OcrLine): Boolean {
        val overlap = min(a.bottom, b.bottom) - max(a.top, b.top)
        val minHeight = min(a.bottom - a.top, b.bottom - b.top).coerceAtLeast(1)
        if (overlap < minHeight * 0.5) return false
        val gap = b.left - a.right
        return gap >= -minHeight && gap <= max(24, minHeight)
    }
}
