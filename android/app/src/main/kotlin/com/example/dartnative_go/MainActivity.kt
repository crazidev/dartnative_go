package com.example.dartnative_go

import android.graphics.Bitmap
import android.graphics.Canvas
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.view.PixelCopy
import com.dartnative.runtime.DartNativeActivity
import java.io.ByteArrayOutputStream
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

data class CapturedWindowPng(
    val pngBytes: ByteArray,
    val width: Int,
    val height: Int,
)

class MainActivity : DartNativeActivity() {
    // The base class registers the root view, starts Dart, and wires
    // safe-area/IME insets. Override the lifecycle methods (calling super)
    // to customize.

    /**
     * Captures the current Activity window as PNG bytes using [PixelCopy] on
     * Android 8.0 (API 26)+ with a software [Canvas] fallback if [PixelCopy]
     * fails or is unavailable.
     */
    fun captureWindowPng(timeoutMs: Long = 3000L): CapturedWindowPng? {
        val currentWindow = window ?: return null
        val decorView = currentWindow.decorView
        val width = decorView.width
        val height = decorView.height
        if (width <= 0 || height <= 0) return null

        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        var copied = false

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val latch = CountDownLatch(1)
            val callbackThread = HandlerThread("dn-pixelcopy")
            try {
                callbackThread.start()
                val callbackHandler = Handler(callbackThread.looper)
                PixelCopy.request(
                    currentWindow,
                    bitmap,
                    { result ->
                        copied = (result == PixelCopy.SUCCESS)
                        latch.countDown()
                    },
                    callbackHandler,
                )
                latch.await(timeoutMs, TimeUnit.MILLISECONDS)
            } catch (_: Throwable) {
                copied = false
            } finally {
                callbackThread.quitSafely()
            }
        }

        if (!copied) {
            try {
                val drawOnMain: () -> Unit = {
                    val canvas = Canvas(bitmap)
                    decorView.draw(canvas)
                    copied = true
                }
                if (Looper.myLooper() == Looper.getMainLooper()) {
                    drawOnMain()
                } else {
                    val drawLatch = CountDownLatch(1)
                    runOnUiThread {
                        try {
                            drawOnMain()
                        } finally {
                            drawLatch.countDown()
                        }
                    }
                    drawLatch.await(timeoutMs, TimeUnit.MILLISECONDS)
                }
            } catch (_: Throwable) {
                copied = false
            }
        }

        return try {
            if (!copied) return null
            val out = ByteArrayOutputStream()
            if (!bitmap.compress(Bitmap.CompressFormat.PNG, 100, out)) {
                return null
            }
            val bytes = out.toByteArray()
            if (bytes.isEmpty()) return null
            CapturedWindowPng(pngBytes = bytes, width = width, height = height)
        } finally {
            bitmap.recycle()
        }
    }
}

