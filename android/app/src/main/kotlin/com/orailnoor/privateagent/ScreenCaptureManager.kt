package com.orailnoor.privateagent

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.PixelFormat
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.Image
import android.media.ImageReader
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.SystemClock
import android.util.DisplayMetrics
import android.view.WindowManager

/**
 * Owns the MediaProjection session used to capture the screen on Android 10.
 *
 * AccessibilityService.takeScreenshot() only exists on API 30+, so API 29
 * devices must go through MediaProjection. The projection is created from the
 * consent Intent exactly once and kept alive by ScreenCaptureService.
 */
object ScreenCaptureManager {
    private val lock = Any()

    private var appContext: Context? = null
    private var mediaProjection: MediaProjection? = null
    private var imageReader: ImageReader? = null
    private var virtualDisplay: VirtualDisplay? = null
    private var captureThread: HandlerThread? = null
    private var captureHandler: Handler? = null
    private var captureWidth = 0
    private var captureHeight = 0
    private var captureDensity = 0
    private var releasing = false

    fun hasPermission(): Boolean = synchronized(lock) { mediaProjection != null }

    fun attach(context: Context, resultCode: Int, data: Intent) {
        synchronized(lock) {
            appContext = context.applicationContext
            if (mediaProjection != null) return
            val manager = context.getSystemService(Context.MEDIA_PROJECTION_SERVICE)
                as MediaProjectionManager
            val projection = manager.getMediaProjection(resultCode, data) ?: return
            mediaProjection = projection
            projection.registerCallback(
                object : MediaProjection.Callback() {
                    override fun onStop() {
                        val shouldStopService = synchronized(lock) {
                            mediaProjection = null
                            releaseVirtualDisplayLocked()
                            !releasing
                        }
                        if (shouldStopService) {
                            appContext?.let { ScreenCaptureService.stop(it) }
                        }
                    }
                },
                Handler(Looper.getMainLooper()),
            )
        }
    }

    /**
     * Captures the whole display at its real resolution.
     * Returns null when there is no permission or no frame was produced.
     */
    fun captureBitmap(context: Context): Bitmap? {
        synchronized(lock) {
            val projection = mediaProjection ?: return null
            val metrics = screenMetrics(context)
            ensureVirtualDisplayLocked(projection, metrics)
            val reader = imageReader ?: return null

            var image: Image? = null
            val deadline = SystemClock.uptimeMillis() + 2500
            while (SystemClock.uptimeMillis() < deadline) {
                image = reader.acquireLatestImage()
                if (image != null) break
                try {
                    Thread.sleep(40)
                } catch (_: InterruptedException) {
                    break
                }
            }
            val captured = image ?: return null

            return try {
                val plane = captured.planes[0]
                val pixelStride = plane.pixelStride
                val rowStride = plane.rowStride
                val rowPadding = rowStride - pixelStride * captureWidth
                val paddedWidth = captureWidth + rowPadding / pixelStride
                val padded = Bitmap.createBitmap(
                    paddedWidth,
                    captureHeight,
                    Bitmap.Config.ARGB_8888,
                )
                padded.copyPixelsFromBuffer(plane.buffer)
                val cropped = Bitmap.createBitmap(padded, 0, 0, captureWidth, captureHeight)
                if (cropped !== padded) padded.recycle()
                cropped
            } finally {
                captured.close()
            }
        }
    }

    fun release() {
        var projection: MediaProjection? = null
        synchronized(lock) {
            projection = mediaProjection
            mediaProjection = null
            releaseVirtualDisplayLocked()
            releasing = projection != null
        }
        if (projection != null) {
            try {
                projection.stop()
            } finally {
                synchronized(lock) { releasing = false }
            }
        }
    }

    private fun screenMetrics(context: Context): DisplayMetrics {
        val windowManager = context.getSystemService(Context.WINDOW_SERVICE) as WindowManager
        val metrics = DisplayMetrics()
        @Suppress("DEPRECATION")
        windowManager.defaultDisplay.getRealMetrics(metrics)
        if (metrics.widthPixels <= 0 || metrics.heightPixels <= 0) {
            metrics.widthPixels = context.resources.displayMetrics.widthPixels
            metrics.heightPixels = context.resources.displayMetrics.heightPixels
        }
        metrics.densityDpi = context.resources.displayMetrics.densityDpi
        return metrics
    }

    private fun ensureVirtualDisplayLocked(
        projection: MediaProjection,
        metrics: DisplayMetrics,
    ) {
        if (virtualDisplay != null &&
            captureWidth == metrics.widthPixels &&
            captureHeight == metrics.heightPixels
        ) {
            return
        }

        releaseVirtualDisplayLocked()
        captureWidth = metrics.widthPixels
        captureHeight = metrics.heightPixels
        captureDensity = metrics.densityDpi

        val thread = HandlerThread("PrivateAgentScreenCapture").also { it.start() }
        captureThread = thread
        captureHandler = Handler(thread.looper)
        imageReader = ImageReader.newInstance(
            captureWidth,
            captureHeight,
            PixelFormat.RGBA_8888,
            2,
        )
        virtualDisplay = projection.createVirtualDisplay(
            "PrivateAgentCapture",
            captureWidth,
            captureHeight,
            captureDensity,
            DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,
            imageReader?.surface,
            null,
            captureHandler,
        )
    }

    private fun releaseVirtualDisplayLocked() {
        virtualDisplay?.release()
        virtualDisplay = null
        imageReader?.close()
        imageReader = null
        captureHandler = null
        captureThread?.quitSafely()
        captureThread = null
        captureWidth = 0
        captureHeight = 0
        captureDensity = 0
    }
}
