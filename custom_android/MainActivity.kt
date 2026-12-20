package com.example.ji_agent

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val CHANNEL = "com.example.ji_agent/control"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            val service = JiAccessibilityService.instance

            when (call.method) {
                "isServiceEnabled" -> result.success(service != null)

                "checkAllPermissions" -> {
                    val acc = service != null
                    val overlay = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        Settings.canDrawOverlays(this)
                    } else true
                    val mic = ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
                    result.success(mapOf("accessibility" to acc, "overlay" to overlay, "mic" to mic))
                }

                "requestRuntimePermissions" -> {
                    if (ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
                        ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.RECORD_AUDIO), 101)
                    }
                    result.success(true)
                }

                "openOverlaySettings" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && !Settings.canDrawOverlays(this)) {
                        val intent = Intent(
                            Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                            Uri.parse("package:$packageName")
                        ).apply { flags = Intent.FLAG_ACTIVITY_NEW_TASK }
                        startActivity(intent)
                    }
                    result.success(true)
                }

                "openAccessibilitySettings" -> {
                    val intent = Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS).apply {
                        flags = Intent.FLAG_ACTIVITY_NEW_TASK
                    }
                    startActivity(intent)
                    result.success(true)
                }

                "showBubble" -> {
                    service?.showSystemFloatingBubble()
                    result.success(true)
                }

                "setCallAudioMode" -> {
                    val active = call.argument<Boolean>("active") ?: false
                    val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                    if (active) {
                        am.mode = AudioManager.MODE_IN_COMMUNICATION
                        am.isSpeakerphoneOn = true
                    } else {
                        am.mode = AudioManager.MODE_NORMAL
                    }
                    result.success(true)
                }

                "launchApp" -> {
                    if (service == null) result.error("NO_SERVICE", "Off", null)
                    else result.success(service.launchAppByName(call.argument<String>("appName") ?: ""))
                }

                "dumpScreenMap" -> {
                    if (service == null) result.error("NO_SERVICE", "Off", null)
                    else result.success(service.dumpScreenMap())
                }

                "captureScreenBase64" -> {
                    if (service == null) result.error("NO_SERVICE", "Off", null)
                    else service.captureScreenBase64 { b64 -> runOnUiThread { result.success(b64) } }
                }

                "executePathGesture" -> {
                    if (service == null) result.error("NO_SERVICE", "Off", null)
                    else {
                        val rawPoints = call.argument<List<List<Number>>>("points") ?: emptyList()
                        val duration = (call.argument<Number>("duration") ?: 350).toLong()
                        val points = rawPoints.map { Pair(it[0].toFloat(), it[1].toFloat()) }
                        service.executePathGesture(points, duration) { ok -> runOnUiThread { result.success(ok) } }
                    }
                }

                "drawStrokes" -> {
                    if (service == null) result.error("NO_SERVICE", "Off", null)
                    else {
                        val rawStrokes = call.argument<List<List<List<Number>>>>("strokes") ?: emptyList()
                        val dur = (call.argument<Number>("duration") ?: 300).toLong()
                        val strokes = rawStrokes.map { st -> st.map { pt -> Pair(pt[0].toFloat(), pt[1].toFloat()) } }
                        service.executeMultiStrokeDrawing(strokes, dur) { ok -> runOnUiThread { result.success(ok) } }
                    }
                }

                "pinch" -> {
                    if (service == null) result.error("NO_SERVICE", "Off", null)
                    else {
                        val cx = (call.argument<Number>("x") ?: 540).toFloat()
                        val cy = (call.argument<Number>("y") ?: 1200).toFloat()
                        val zoomIn = call.argument<Boolean>("zoomIn") ?: true
                        service.executePinchGesture(cx, cy, zoomIn) { ok -> runOnUiThread { result.success(ok) } }
                    }
                }

                "tapDot" -> {
                    if (service == null) result.error("NO_SERVICE", "Off", null)
                    else {
                        val pt = service.dotToCoordinates((call.argument<Number>("dot") ?: 120).toInt())
                        service.executePathGesture(listOf(pt), 90) { ok -> runOnUiThread { result.success(ok) } }
                    }
                }

                "setClipboard" -> {
                    if (service == null) result.error("NO_SERVICE", "Off", null)
                    else result.success(service.setClipboardText(call.argument<String>("text") ?: ""))
                }

                "smartScroll" -> {
                    if (service == null) result.error("NO_SERVICE", "Off", null)
                    else {
                        val dir = call.argument<String>("direction") ?: "down"
                        service.smartScroll(dir) { ok -> runOnUiThread { result.success(ok) } }
                    }
                }

                "systemAction" -> {
                    if (service == null) result.error("NO_SERVICE", "Off", null)
                    else result.success(service.performSystemAction(call.argument<String>("action") ?: "back"))
                }

                "smartType" -> {
                    if (service == null) result.error("NO_SERVICE", "Off", null)
                    else {
                        val txt = call.argument<String>("text") ?: ""
                        val clear = call.argument<Boolean>("clear") ?: false
                        val enter = call.argument<Boolean>("enter") ?: true
                        result.success(service.smartUniversalType(txt, clear, enter))
                    }
                }

                "startTeaching" -> {
                    if (service == null) result.error("NO_SERVICE", "Off", null)
                    else {
                        service.startTeaching()
                        result.success(true)
                    }
                }

                "stopTeaching" -> {
                    if (service == null) result.error("NO_SERVICE", "Off", null)
                    else result.success(service.stopTeachingAndExportJson())
                }

                else -> result.notImplemented()
            }
        }
    }
}
