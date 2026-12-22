package com.openbitcointracker.app

import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.graphics.Matrix
import android.media.ExifInterface
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.roundToInt

class MainActivity : FlutterFragmentActivity() {
    private val imageExecutor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Allow content to render behind the display cutout (front camera) on
        // all edges. ALWAYS (API 31+) covers landscape edges too; SHORT_EDGES
        // only covers the short sides and misses the cutout in landscape on
        // some devices. Must reassign via window.attributes = ... for the
        // change to take effect — mutating the object in place is not enough.
        val attrs = window.attributes
        attrs.layoutInDisplayCutoutMode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
        } else {
            WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
        }
        window.attributes = attrs
    }

    override fun onDestroy() {
        imageExecutor.shutdown()
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.openbitcointracker.app/platform_security",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                // Monotonic ms since boot (counts through deep sleep). Used to
                // anchor the PIN cooldown so changing the wall clock in
                // Settings can't bypass it.
                "elapsedRealtime" -> result.success(SystemClock.elapsedRealtime())
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.openbitcointracker.app/platform_device",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "setKeepScreenOn" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    runOnUiThread {
                        if (enabled) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                        result.success(null)
                    }
                }
                "getAppVersion" -> {
                    val version = try {
                        val info = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            packageManager.getPackageInfo(
                                packageName,
                                PackageManager.PackageInfoFlags.of(0),
                            )
                        } else {
                            @Suppress("DEPRECATION")
                            packageManager.getPackageInfo(packageName, 0)
                        }
                        info.versionName ?: ""
                    } catch (_: Exception) {
                        ""
                    }
                    result.success(version)
                }
                "openExternalUrl" -> {
                    val url = call.argument<String>("url")
                    if (url.isNullOrBlank()) {
                        result.success(false)
                    } else {
                        try {
                            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(intent)
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }
                }
                "processStackImage" -> {
                    val bytes = call.argument<ByteArray>("bytes")
                    val cropLeft = call.argument<Double>("cropLeft") ?: 0.0
                    val cropTop = call.argument<Double>("cropTop") ?: 0.0
                    val cropWidth = call.argument<Double>("cropWidth") ?: 1.0
                    val cropHeight = call.argument<Double>("cropHeight") ?: 1.0
                    val outputSize = call.argument<Int>("outputSize") ?: 256
                    val quality = call.argument<Int>("quality") ?: 85
                    if (bytes == null || bytes.isEmpty() || outputSize <= 0) {
                        result.error("DECODE_FAILED", "Invalid image arguments", null)
                    } else {
                        imageExecutor.execute {
                            try {
                                val jpeg = processImage(
                                    bytes = bytes,
                                    cropLeft = cropLeft,
                                    cropTop = cropTop,
                                    cropWidth = cropWidth,
                                    cropHeight = cropHeight,
                                    outputSize = outputSize,
                                    quality = quality,
                                )
                                mainHandler.post { result.success(jpeg) }
                            } catch (e: Exception) {
                                mainHandler.post {
                                    result.error("DECODE_FAILED", e.message, null)
                                }
                            }
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun processImage(
        bytes: ByteArray,
        cropLeft: Double,
        cropTop: Double,
        cropWidth: Double,
        cropHeight: Double,
        outputSize: Int,
        quality: Int,
    ): ByteArray {
        val decoded = decodeOrientedBitmap(bytes, maxDim = 2048)
            ?: throw IllegalArgumentException("Could not decode image")

        var cropped: Bitmap? = null
        var scaled: Bitmap? = null
        try {
            val w = decoded.width
            val h = decoded.height
            val left = (cropLeft * w).roundToInt().coerceIn(0, max(0, w - 1))
            val top = (cropTop * h).roundToInt().coerceIn(0, max(0, h - 1))
            val width = (cropWidth * w).roundToInt().coerceIn(1, max(1, w - left))
            val height = (cropHeight * h).roundToInt().coerceIn(1, max(1, h - top))

            cropped = if (left == 0 && top == 0 && width == w && height == h) {
                decoded
            } else {
                Bitmap.createBitmap(decoded, left, top, width, height)
            }
            scaled = if (cropped.width == outputSize && cropped.height == outputSize) {
                cropped
            } else {
                Bitmap.createScaledBitmap(cropped, outputSize, outputSize, true)
            }

            val out = ByteArrayOutputStream()
            val ok = scaled.compress(Bitmap.CompressFormat.JPEG, quality.coerceIn(1, 100), out)
            if (!ok) throw IllegalStateException("JPEG compress failed")
            return out.toByteArray()
        } finally {
            if (scaled != null && scaled !== cropped && scaled !== decoded) {
                scaled.recycle()
            }
            if (cropped != null && cropped !== decoded) {
                cropped.recycle()
            }
            if (!decoded.isRecycled) {
                decoded.recycle()
            }
        }
    }

    private fun decodeOrientedBitmap(bytes: ByteArray, maxDim: Int): Bitmap? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val source = ImageDecoder.createSource(ByteBuffer.wrap(bytes))
            return ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
                decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                val longest = max(info.size.width, info.size.height)
                if (longest > maxDim) {
                    var sample = 1
                    while (longest / sample > maxDim) {
                        sample *= 2
                    }
                    decoder.setTargetSampleSize(sample)
                }
            }
        }

        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        val longest = max(bounds.outWidth, bounds.outHeight)
        var sample = 1
        if (longest > maxDim) {
            while (longest / (sample * 2) >= maxDim) {
                sample *= 2
            }
        }
        val opts = BitmapFactory.Options().apply { inSampleSize = sample }
        val raw = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts) ?: return null
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return raw

        val orientation = try {
            ByteArrayInputStream(bytes).use { stream ->
                ExifInterface(stream).getAttributeInt(
                    ExifInterface.TAG_ORIENTATION,
                    ExifInterface.ORIENTATION_NORMAL,
                )
            }
        } catch (_: Exception) {
            ExifInterface.ORIENTATION_NORMAL
        }
        val matrix = Matrix()
        when (orientation) {
            ExifInterface.ORIENTATION_ROTATE_90 -> matrix.postRotate(90f)
            ExifInterface.ORIENTATION_ROTATE_180 -> matrix.postRotate(180f)
            ExifInterface.ORIENTATION_ROTATE_270 -> matrix.postRotate(270f)
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.postScale(-1f, 1f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> matrix.postScale(1f, -1f)
            ExifInterface.ORIENTATION_TRANSPOSE -> {
                matrix.postRotate(90f)
                matrix.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_TRANSVERSE -> {
                matrix.postRotate(270f)
                matrix.postScale(-1f, 1f)
            }
            else -> return raw
        }
        val rotated = Bitmap.createBitmap(raw, 0, 0, raw.width, raw.height, matrix, true)
        if (rotated !== raw) raw.recycle()
        return rotated
    }
}
