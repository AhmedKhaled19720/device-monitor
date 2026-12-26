package com.sysutils.device_monitor

import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.os.BatteryManager
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.ParcelFileDescriptor
import android.os.StatFs
import android.provider.Settings
import android.system.Os
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.PBEKeySpec
import kotlin.concurrent.thread

class MainActivity : FlutterActivity() {
    private val channelName = "com.sysutils.device_monitor/native"

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.setFlags(
            WindowManager.LayoutParams.FLAG_SECURE,
            WindowManager.LayoutParams.FLAG_SECURE
        )
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getDeviceStats" -> {
                        result.success(collectDeviceStats())
                    }
                    "derivePbkdf2" -> {
                        val secret = call.argument<String>("secret")
                        val salt = call.argument<ByteArray>("salt")
                        val iterations = call.argument<Int>("iterations") ?: 120000
                        if (secret == null || salt == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
                            result.success(null)
                            return@setMethodCallHandler
                        }
                        thread {
                            try {
                                val factory = SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256")
                                val spec = PBEKeySpec(secret.toCharArray(), salt, iterations, 256)
                                val derived = factory.generateSecret(spec).encoded
                                spec.clearPassword()
                                runOnUiThread { result.success(derived) }
                            } catch (_: Exception) {
                                runOnUiThread { result.success(null) }
                            }
                        }
                    }
                    "playEncryptedVideo" -> {
                        val path = call.argument<String>("path")
                        val key = call.argument<ByteArray>("key")
                        if (path == null || key == null) {
                            result.error("INVALID_ARGS", "Missing path or key", null)
                            return@setMethodCallHandler
                        }
                        val intent = Intent(this, SecureVideoActivity::class.java).apply {
                            putExtra("path", path)
                            putExtra("key", key)
                        }
                        startActivity(intent)
                        result.success(true)
                    }
                    "getPdfPageCount" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        if (bytes == null) {
                            result.error("INVALID_ARGS", "Missing PDF bytes", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val count = withPdfRenderer(bytes) { renderer -> renderer.pageCount }
                            result.success(count)
                        } catch (e: Exception) {
                            result.error("PDF_ERROR", e.message, null)
                        }
                    }
                    "renderPdfPage" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        val pageIndex = call.argument<Int>("pageIndex") ?: 0
                        if (bytes == null) {
                            result.error("INVALID_ARGS", "Missing PDF bytes", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val png = withPdfRenderer(bytes) { renderer ->
                                val page = renderer.openPage(pageIndex)
                                val scale = 2
                                val bitmap = Bitmap.createBitmap(
                                    page.width * scale,
                                    page.height * scale,
                                    Bitmap.Config.ARGB_8888
                                )
                                bitmap.eraseColor(Color.WHITE)
                                page.render(
                                    bitmap,
                                    null,
                                    null,
                                    PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY
                                )
                                page.close()
                                val out = ByteArrayOutputStream()
                                bitmap.compress(Bitmap.CompressFormat.PNG, 95, out)
                                bitmap.recycle()
                                out.toByteArray()
                            }
                            result.success(png)
                        } catch (e: Exception) {
                            result.error("PDF_ERROR", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun <T> withPdfRenderer(pdfBytes: ByteArray, block: (PdfRenderer) -> T): T {
        var pfd: ParcelFileDescriptor? = null
        var fallbackFile: File? = null
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                val fd = Os.memfd_create("dm_pdf", 0)
                FileOutputStream(fd).use { it.write(pdfBytes) }
                Os.lseek(fd, 0, android.system.OsConstants.SEEK_SET)
                pfd = ParcelFileDescriptor.dup(fd)
                Os.close(fd)
            } else {
                fallbackFile = File.createTempFile("dm_", ".tmp", cacheDir)
                fallbackFile.writeBytes(pdfBytes)
                pfd = ParcelFileDescriptor.open(fallbackFile, ParcelFileDescriptor.MODE_READ_ONLY)
            }
            val renderer = PdfRenderer(pfd!!)
            renderer.use { return block(it) }
        } finally {
            pfd?.close()
            fallbackFile?.delete()
        }
    }

    private fun collectDeviceStats(): Map<String, Any> {
        val batteryIntent = registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        val level = batteryIntent?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = batteryIntent?.getIntExtra(BatteryManager.EXTRA_SCALE, 100) ?: 100
        val status = batteryIntent?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1
        val tempTenths = batteryIntent?.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, 0) ?: 0
        val voltageMv = batteryIntent?.getIntExtra(BatteryManager.EXTRA_VOLTAGE, 0) ?: 0
        val healthCode = batteryIntent?.getIntExtra(BatteryManager.EXTRA_HEALTH, BatteryManager.BATTERY_HEALTH_UNKNOWN)
            ?: BatteryManager.BATTERY_HEALTH_UNKNOWN
        val tech = batteryIntent?.getStringExtra(BatteryManager.EXTRA_TECHNOLOGY) ?: "Li-ion"
        val batteryPct = if (level >= 0 && scale > 0) (level * 100) / scale else 0
        val isCharging = status == BatteryManager.BATTERY_STATUS_CHARGING ||
            status == BatteryManager.BATTERY_STATUS_FULL
        val batteryHealth = when (healthCode) {
            BatteryManager.BATTERY_HEALTH_GOOD -> "Good"
            BatteryManager.BATTERY_HEALTH_OVERHEAT -> "Overheat"
            BatteryManager.BATTERY_HEALTH_DEAD -> "Dead"
            BatteryManager.BATTERY_HEALTH_OVER_VOLTAGE -> "Over Voltage"
            BatteryManager.BATTERY_HEALTH_COLD -> "Cold"
            else -> "Normal"
        }

        val actManager = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val memInfo = ActivityManager.MemoryInfo()
        actManager.getMemoryInfo(memInfo)

        val statFs = StatFs(Environment.getDataDirectory().path)
        val totalStorage = statFs.blockCountLong * statFs.blockSizeLong
        val freeStorage = statFs.availableBlocksLong * statFs.blockSizeLong

        val adbEnabled = try {
            Settings.Global.getInt(contentResolver, Settings.Global.ADB_ENABLED, 0) == 1
        } catch (_: Exception) {
            false
        }
        val isRooted = checkSuBinary()

        val uptimeSec = android.os.SystemClock.elapsedRealtime() / 1000L
        val cpuCores = Runtime.getRuntime().availableProcessors()
        val abi = Build.SUPPORTED_ABIS.firstOrNull() ?: "arm64-v8a"
        val securityPatch = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            Build.VERSION.SECURITY_PATCH
        } else {
            "N/A"
        }

        return mapOf(
            "batteryPct" to batteryPct,
            "isCharging" to isCharging,
            "batteryTempC" to (tempTenths / 10.0),
            "batteryVoltageMv" to voltageMv,
            "batteryHealth" to batteryHealth,
            "batteryTech" to tech,
            "totalRamBytes" to memInfo.totalMem,
            "availRamBytes" to memInfo.availMem,
            "lowMemory" to memInfo.lowMemory,
            "totalStorageBytes" to totalStorage,
            "freeStorageBytes" to freeStorage,
            "model" to "${Build.MANUFACTURER} ${Build.MODEL}",
            "androidVersion" to "Android ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})",
            "cpuCores" to cpuCores,
            "abi" to abi,
            "hardware" to Build.HARDWARE,
            "uptimeSeconds" to uptimeSec,
            "securityPatch" to securityPatch,
            "adbEnabled" to adbEnabled,
            "isRooted" to isRooted
        )
    }

    private fun checkSuBinary(): Boolean {
        val paths = arrayOf(
            "/system/bin/su",
            "/system/xbin/su",
            "/sbin/su",
            "/system/su",
            "/system/bin/.ext/.su"
        )
        return paths.any { File(it).exists() }
    }
}
