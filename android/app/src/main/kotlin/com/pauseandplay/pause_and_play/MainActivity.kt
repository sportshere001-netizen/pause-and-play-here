package com.pauseandplay.pause_and_play

import android.Manifest
import android.app.PictureInPictureParams
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import android.util.Rational
import android.view.WindowManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "pause_and_play/android_native"
        private const val PERM_REQUEST_CODE = 4201
    }

    private var pendingPermResult: MethodChannel.Result? = null
    private var initialIntentPath: String? = null
    private var methodChannel: MethodChannel? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        initialIntentPath = resolveIntentMedia(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val path = resolveIntentMedia(intent)
        if (!path.isNullOrEmpty()) {
            methodChannel?.invokeMethod("onExternalMediaIntent", path)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        methodChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "hasMediaPermission" -> result.success(hasMediaPermission())
                "requestMediaPermission" -> requestMediaPermission(result)
                "openAppSettings" -> {
                    val intent = Intent(
                        Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                        Uri.fromParts("package", packageName, null)
                    )
                    startActivity(intent)
                    result.success(true)
                }
                "scanMediaLibrary" -> {
                    if (!hasMediaPermission()) {
                        result.success(emptyList<Any>())
                    } else {
                        Thread {
                            val items = queryAllMedia()
                            runOnUiThread { result.success(items) }
                        }.start()
                    }
                }
                "setKeepScreenOn" -> {
                    val on = call.argument<Boolean>("on") ?: false
                    runOnUiThread {
                        if (on) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                    }
                    result.success(true)
                }
                "setHardwareBrightness" -> {
                    val value = (call.argument<Double>("value") ?: -1.0).toFloat()
                    runOnUiThread {
                        val lp = window.attributes
                        lp.screenBrightness = if (value < 0f) {
                            WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                        } else {
                            value.coerceIn(0.02f, 1.0f)
                        }
                        window.attributes = lp
                    }
                    result.success(true)
                }
                "enterPipMode" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                        packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
                    ) {
                        val w = (call.argument<Int>("width") ?: 16).coerceAtLeast(1)
                        val h = (call.argument<Int>("height") ?: 9).coerceAtLeast(1)
                        val params = PictureInPictureParams.Builder()
                            .setAspectRatio(Rational(w, h))
                            .build()
                        result.success(enterPictureInPictureMode(params))
                    } else {
                        result.success(false)
                    }
                }
                "consumeInitialIntent" -> {
                    val path = initialIntentPath
                    initialIntentPath = null
                    result.success(path)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun requiredPermissions(): Array<String> {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            arrayOf(
                Manifest.permission.READ_MEDIA_VIDEO,
                Manifest.permission.READ_MEDIA_AUDIO
            )
        } else {
            arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)
        }
    }

    private fun hasMediaPermission(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            val selected = ContextCompat.checkSelfPermission(
                this, Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED
            ) == PackageManager.PERMISSION_GRANTED
            val video = ContextCompat.checkSelfPermission(
                this, Manifest.permission.READ_MEDIA_VIDEO
            ) == PackageManager.PERMISSION_GRANTED
            val audio = ContextCompat.checkSelfPermission(
                this, Manifest.permission.READ_MEDIA_AUDIO
            ) == PackageManager.PERMISSION_GRANTED
            return video || audio || selected
        }
        return requiredPermissions().any {
            ContextCompat.checkSelfPermission(this, it) == PackageManager.PERMISSION_GRANTED
        }
    }

    private fun requestMediaPermission(result: MethodChannel.Result) {
        if (hasMediaPermission()) {
            result.success(true)
            return
        }
        pendingPermResult = result
        ActivityCompat.requestPermissions(this, requiredPermissions(), PERM_REQUEST_CODE)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == PERM_REQUEST_CODE) {
            pendingPermResult?.success(hasMediaPermission())
            pendingPermResult = null
        }
    }

    private fun queryAllMedia(): List<Any> {
        val out = ArrayList<Any>()
        queryCollection(
            uri = MediaStore.Video.Media.EXTERNAL_CONTENT_URI,
            isVideo = true,
            out = out
        )
        queryCollection(
            uri = MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
            isVideo = false,
            out = out
        )
        return out
    }

    @Suppress("DEPRECATION")
    private fun queryCollection(
        uri: Uri,
        isVideo: Boolean,
        out: MutableList<Any>
    ) {
        val cols = mutableListOf(
            MediaStore.MediaColumns._ID,
            MediaStore.MediaColumns.DISPLAY_NAME,
            MediaStore.MediaColumns.DATA,
            MediaStore.MediaColumns.SIZE,
            MediaStore.MediaColumns.DATE_MODIFIED,
            MediaStore.MediaColumns.DURATION
        )
        if (isVideo) {
            cols.add(MediaStore.Video.Media.WIDTH)
            cols.add(MediaStore.Video.Media.HEIGHT)
            cols.add(MediaStore.Video.Media.BUCKET_DISPLAY_NAME)
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            cols.add(MediaStore.MediaColumns.BUCKET_DISPLAY_NAME)
        }

        try {
            contentResolver.query(
                uri,
                cols.toTypedArray(),
                null,
                null,
                "${MediaStore.MediaColumns.DATE_MODIFIED} DESC"
            )?.use { cursor ->
                val idxName = cursor.getColumnIndex(MediaStore.MediaColumns.DISPLAY_NAME)
                val idxData = cursor.getColumnIndex(MediaStore.MediaColumns.DATA)
                val idxSize = cursor.getColumnIndex(MediaStore.MediaColumns.SIZE)
                val idxMod = cursor.getColumnIndex(MediaStore.MediaColumns.DATE_MODIFIED)
                val idxDur = cursor.getColumnIndex(MediaStore.MediaColumns.DURATION)
                val idxW = if (isVideo) cursor.getColumnIndex(MediaStore.Video.Media.WIDTH) else -1
                val idxH = if (isVideo) cursor.getColumnIndex(MediaStore.Video.Media.HEIGHT) else -1
                val idxBucket = cursor.getColumnIndex(MediaStore.MediaColumns.BUCKET_DISPLAY_NAME)

                while (cursor.moveToNext()) {
                    val path = if (idxData >= 0) cursor.getString(idxData) else null
                    if (path.isNullOrEmpty() || !File(path).exists()) continue
                    val name = if (idxName >= 0) cursor.getString(idxName) ?: File(path).name else File(path).name
                    val folder = (if (idxBucket >= 0) cursor.getString(idxBucket) else null)
                        ?: File(path).parentFile?.name
                        ?: "Storage"

                    out.add(
                        mapOf(
                            "path" to path,
                            "title" to name,
                            "folder" to folder,
                            "isVideo" to isVideo,
                            "sizeBytes" to if (idxSize >= 0) cursor.getLong(idxSize) else 0L,
                            "durationMs" to if (idxDur >= 0) cursor.getLong(idxDur) else 0L,
                            "modifiedSec" to if (idxMod >= 0) cursor.getLong(idxMod) else 0L,
                            "width" to if (idxW >= 0) cursor.getInt(idxW) else 0,
                            "height" to if (idxH >= 0) cursor.getInt(idxH) else 0
                        )
                    )
                }
            }
        } catch (_: Exception) {
            // Skip unreadable collection safely
        }
    }

    @Suppress("DEPRECATION")
    private fun resolveIntentMedia(intent: Intent?): String? {
        if (intent?.action != Intent.ACTION_VIEW) return null
        val uri = intent.data ?: return null
        if (uri.scheme == "file") return uri.path
        if (uri.scheme == "content") {
            try {
                contentResolver.query(uri, arrayOf(MediaStore.MediaColumns.DATA), null, null, null)?.use { c ->
                    if (c.moveToFirst()) {
                        val path = c.getString(0)
                        if (!path.isNullOrEmpty() && File(path).exists()) return path
                    }
                }
            } catch (_: Exception) {
            }
            // Fallback: copy read-only stream to app cache if provider hides raw path
            return try {
                var name = "shared_media"
                contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                    if (c.moveToFirst()) name = c.getString(0) ?: name
                }
                val safeName = name.replace(Regex("[^a-zA-Z0-9._-]"), "_")
                val dest = File(cacheDir, "intent_$safeName")
                contentResolver.openInputStream(uri)?.use { input ->
                    dest.outputStream().use { output -> input.copyTo(output) }
                }
                dest.absolutePath
            } catch (_: Exception) {
                null
            }
        }
        return null
    }
}
