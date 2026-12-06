package com.orailnoor.privateagent

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import android.os.Handler
import android.os.Looper
import android.util.Base64
import java.io.ByteArrayOutputStream
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Turns a MediaProjection frame into either a compact JPEG for the LLM or a
 * list of OCR lines. Coordinates always stay in real screen pixels.
 */
object ScreenUnderstanding {
    private const val MAX_IMAGE_EDGE = 1024
    private const val JPEG_QUALITY = 70
    private const val MAX_OCR_EDGE = 1600
    private const val MAX_MARKS = 99

    private data class Region(
        val left: Int,
        val top: Int,
        val right: Int,
        val bottom: Int,
    ) {
        val width: Int get() = right - left
        val height: Int get() = bottom - top
    }

    private data class MarkableNode(
        val left: Int,
        val top: Int,
        val right: Int,
        val bottom: Int,
        val text: String,
    ) {
        val centerX: Int get() = (left + right) / 2
        val centerY: Int get() = (top + bottom) / 2
    }

    fun captureImage(
        context: Context,
        regionRaw: List<Int>?,
        withMarks: Boolean,
    ): Map<String, Any?> {
        val full = ScreenCaptureManager.captureBitmap(context)
            ?: return if (ScreenCaptureManager.hasPermission()) {
                mapOf("ok" to false, "code" to "capture_failed")
            } else {
                mapOf("ok" to false, "code" to "permission_missing")
            }

        try {
            val region = parseRegion(regionRaw, full.width, full.height)
                ?: Region(0, 0, full.width, full.height)
            val cropped =
                if (region.left == 0 && region.top == 0 &&
                    region.width == full.width && region.height == full.height
                ) {
                    full
                } else {
                    Bitmap.createBitmap(full, region.left, region.top, region.width, region.height)
                }

            try {
                if (isAlmostBlack(cropped)) {
                    return mapOf("ok" to false, "code" to "capture_blocked")
                }

                val scale = min(
                    1.0,
                    MAX_IMAGE_EDGE.toDouble() / max(cropped.width, cropped.height),
                )
                val outWidth = max(1, (cropped.width * scale).roundToInt())
                val outHeight = max(1, (cropped.height * scale).roundToInt())
                val scaled = Bitmap.createScaledBitmap(cropped, outWidth, outHeight, true)
                val output = if (withMarks) {
                    scaled.copy(Bitmap.Config.ARGB_8888, true) ?: scaled
                } else {
                    scaled
                }

                try {
                    val marks = mutableListOf<Map<String, Any?>>()
                    if (withMarks) {
                        drawMarks(output, region, scale, marks)
                    }

                    val jpeg = ByteArrayOutputStream()
                    output.compress(Bitmap.CompressFormat.JPEG, JPEG_QUALITY, jpeg)
                    val base64 = Base64.encodeToString(jpeg.toByteArray(), Base64.NO_WRAP)

                    return mapOf(
                        "ok" to true,
                        "image" to base64,
                        "mime" to "image/jpeg",
                        "width" to output.width,
                        "height" to output.height,
                        "screenWidth" to full.width,
                        "screenHeight" to full.height,
                        "marks" to marks,
                    )
                } finally {
                    if (output !== scaled) output.recycle()
                    if (scaled !== cropped) scaled.recycle()
                }
            } finally {
                if (cropped !== full) cropped.recycle()
            }
        } finally {
            full.recycle()
        }
    }

    fun captureOcr(context: Context, regionRaw: List<Int>?): Map<String, Any?> {
        val full = ScreenCaptureManager.captureBitmap(context)
            ?: return if (ScreenCaptureManager.hasPermission()) {
                mapOf("ok" to false, "code" to "capture_failed")
            } else {
                mapOf("ok" to false, "code" to "permission_missing")
            }

        try {
            val region = parseRegion(regionRaw, full.width, full.height)
                ?: Region(0, 0, full.width, full.height)
            val cropped =
                if (region.left == 0 && region.top == 0 &&
                    region.width == full.width && region.height == full.height
                ) {
                    full
                } else {
                    Bitmap.createBitmap(full, region.left, region.top, region.width, region.height)
                }

            try {
                if (isAlmostBlack(cropped)) {
                    return mapOf("ok" to false, "code" to "capture_blocked")
                }

                val scale = min(
                    1.0,
                    MAX_OCR_EDGE.toDouble() / max(cropped.width, cropped.height),
                )
                val ocrWidth = max(1, (cropped.width * scale).roundToInt())
                val ocrHeight = max(1, (cropped.height * scale).roundToInt())
                val ocrBitmap = if (scale < 1.0) {
                    Bitmap.createScaledBitmap(cropped, ocrWidth, ocrHeight, true)
                } else {
                    cropped
                }

                try {
                    val scaleX = cropped.width.toDouble() / ocrBitmap.width
                    val scaleY = cropped.height.toDouble() / ocrBitmap.height
                    val lines = OcrEngine.recognize(
                        ocrBitmap,
                        offsetX = region.left,
                        offsetY = region.top,
                        scaleX = scaleX,
                        scaleY = scaleY,
                    )
                    return mapOf(
                        "ok" to true,
                        "lines" to lines,
                        "note" to if (lines.isEmpty()) {
                            "Không tìm thấy chữ nào trên màn hình."
                        } else {
                            null
                        },
                    )
                } finally {
                    if (ocrBitmap !== cropped) ocrBitmap.recycle()
                }
            } finally {
                if (cropped !== full) cropped.recycle()
            }
        } catch (e: Exception) {
            return mapOf("ok" to false, "code" to "ocr_failed")
        } finally {
            full.recycle()
        }
    }

    private fun parseRegion(raw: List<Int>?, width: Int, height: Int): Region? {
        if (raw == null || raw.size != 4 || width <= 0 || height <= 0) return null
        val left = raw[0].coerceIn(0, width - 1)
        val top = raw[1].coerceIn(0, height - 1)
        val right = raw[2].coerceIn(left + 1, width)
        val bottom = raw[3].coerceIn(top + 1, height)
        if (right <= left || bottom <= top) return null
        return Region(left, top, right, bottom)
    }

    /**
     * A secure (FLAG_SECURE) window is rendered as black into the projection.
     * Treat an essentially all-black frame as blocked instead of sending it to
     * the model.
     */
    private fun isAlmostBlack(bitmap: Bitmap): Boolean {
        if (bitmap.width <= 0 || bitmap.height <= 0) return true
        val stepX = max(1, bitmap.width / 240)
        val stepY = max(1, bitmap.height / 480)
        var sampled = 0
        var nonBlack = 0
        var luminance = 0L
        var y = 0
        while (y < bitmap.height) {
            var x = 0
            while (x < bitmap.width) {
                val color = bitmap.getPixel(x, y)
                val r = Color.red(color)
                val g = Color.green(color)
                val b = Color.blue(color)
                if (r > 6 || g > 6 || b > 6) nonBlack++
                luminance += (r + g + b) / 3
                sampled++
                x += stepX
            }
            y += stepY
        }
        if (sampled == 0) return true
        val nonBlackRatio = nonBlack.toDouble() / sampled
        val averageLuminance = luminance.toDouble() / sampled
        return nonBlackRatio < 0.002 && averageLuminance < 8.0
    }

    private fun drawMarks(
        bitmap: Bitmap,
        region: Region,
        scale: Double,
        marks: MutableList<Map<String, Any?>>,
    ) {
        val nodes = clickableNodes()
            .filter {
                it.right > region.left && it.left < region.right &&
                    it.bottom > region.top && it.top < region.bottom
            }
            .distinctBy { "${it.left},${it.top},${it.right},${it.bottom}" }
            .sortedWith(compareBy({ it.top }, { it.left }))

        if (nodes.isEmpty()) return

        val canvas = Canvas(bitmap)
        val radius = max(12f, min(bitmap.width, bitmap.height) * 0.018f)
        val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.rgb(220, 38, 38)
            style = Paint.Style.FILL
        }
        val ring = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.WHITE
            style = Paint.Style.STROKE
            strokeWidth = max(2f, radius * 0.12f)
        }
        val label = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.WHITE
            textAlign = Paint.Align.CENTER
            textSize = radius * 1.1f
            typeface = Typeface.DEFAULT_BOLD
        }

        var id = 0
        for (node in nodes) {
            if (id >= MAX_MARKS) break
            val cx = ((node.centerX - region.left) * scale).toFloat()
            val cy = ((node.centerY - region.top) * scale).toFloat()
            if (cx < 0f || cy < 0f || cx >= bitmap.width || cy >= bitmap.height) continue

            id++
            canvas.drawCircle(cx, cy, radius, fill)
            canvas.drawCircle(cx, cy, radius, ring)
            val baseline = cy - (label.descent() + label.ascent()) / 2f
            canvas.drawText(id.toString(), cx, baseline, label)
            marks.add(
                mapOf(
                    "id" to id,
                    "text" to node.text,
                    "bounds" to listOf(node.left, node.top, node.right, node.bottom),
                    "center" to listOf(node.centerX, node.centerY),
                ),
            )
        }
    }

    private fun clickableNodes(): List<MarkableNode> {
        val raw = dumpNodesOnMainThread()
        return raw.mapNotNull { node ->
            if (node["isClickable"] != true) return@mapNotNull null
            val bounds = node["bounds"] as? Map<*, *> ?: return@mapNotNull null
            val left = (bounds["left"] as? Number)?.toInt() ?: return@mapNotNull null
            val top = (bounds["top"] as? Number)?.toInt() ?: return@mapNotNull null
            val right = (bounds["right"] as? Number)?.toInt() ?: return@mapNotNull null
            val bottom = (bounds["bottom"] as? Number)?.toInt() ?: return@mapNotNull null
            if (right <= left || bottom <= top) return@mapNotNull null
            val text = (node["text"] as? String)?.takeIf { it.isNotBlank() }
                ?: (node["contentDescription"] as? String)?.takeIf { it.isNotBlank() }
                ?: ""
            MarkableNode(left, top, right, bottom, text.take(80))
        }
    }

    private fun dumpNodesOnMainThread(): List<Map<String, Any?>> {
        val service = AgentAccessibilityService.instance ?: return emptyList()
        if (Looper.myLooper() == Looper.getMainLooper()) {
            return service.dumpScreen()
        }
        var nodes: List<Map<String, Any?>> = emptyList()
        val latch = CountDownLatch(1)
        Handler(Looper.getMainLooper()).post {
            try {
                nodes = AgentAccessibilityService.instance?.dumpScreen() ?: emptyList()
            } finally {
                latch.countDown()
            }
        }
        latch.await(1500, TimeUnit.MILLISECONDS)
        return nodes
    }
}
