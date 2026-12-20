package com.example.ji_agent

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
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

                "launchApp" -> {
                    if (service == null) result.error("NO_SERVICE", "Service off", null)
                    else {
                        val appName = call.argument<String>("appName") ?: ""
                        result.success(service.launchAppByName(appName))
                    }
                }

                "dumpScreenMap" -> {
                    if (service == null) result.error("NO_SERVICE", "Service off", null)
                    else result.success(service.dumpScreenMap())
                }

                "captureScreenBase64" -> {
                    if (service == null) result.error("NO_SERVICE", "Service off", null)
                    else {
                        service.captureScreenBase64 { b64 ->
                            runOnUiThread { result.success(b64) }
                        }
                    }
                }

                "executePathGesture" -> {
                    if (service == null) result.error("NO_SERVICE", "Service off", null)
                    else {
                        val rawPoints = call.argument<List<List<num>>>("points") ?: emptyList()
                        val duration = (call.argument<num>("duration") ?: 350).toLong()
                        val points = rawPoints.map { Pair(it[0].toFloat(), it[1].toFloat()) }
                        service.executePathGesture(points, duration) { success ->
                            runOnUiThread { result.success(success) }
                        }
                    }
                }

                "systemAction" -> {
                    if (service == null) result.error("NO_SERVICE", "Service off", null)
                    else {
                        val action = call.argument<String>("action") ?: "back"
                        result.success(service.performSystemAction(action))
                    }
                }

                "inputText" -> {
                    if (service == null) result.error("NO_SERVICE", "Service off", null)
                    else {
                        val text = call.argument<String>("text") ?: ""
                        val enter = call.argument<Boolean>("enter") ?: true
                        result.success(service.inputTextOnFocusedNode(text, enter))
                    }
                }

                "startTeaching" -> {
                    if (service == null) result.error("NO_SERVICE", "Service off", null)
                    else {
                        service.startTeaching()
                        result.success(true)
                    }
                }

                "tapDot" -> {
                    if (service == null) result.error("NO_SERVICE", "Off", null)
                    else {
                        val dot = (call.argument<num>("dot") ?: 120).toInt()
                        val pt = service.dotToCoordinates(dot)
                        service.executePathGesture(listOf(pt), 90) { ok ->
                            runOnUiThread { result.success(ok) }
                        }
                    }
                }

                "setClipboard" -> {
                    if (service == null) result.error("NO_SERVICE", "Off", null)
                    else {
                        val txt = call.argument<String>("text") ?: ""
                        result.success(service.setClipboardText(txt))
                    }
                }

                "setCallAudioMode" -> {
                    val active = call.argument<Boolean>("active") ?: false
                    val am = getSystemService(android.content.Context.AUDIO_SERVICE) as android.media.AudioManager
                    if (active) {
                        am.mode = android.media.AudioManager.MODE_IN_COMMUNICATION
                        am.isSpeakerphoneOn = true
                    } else {
                        am.mode = android.media.AudioManager.MODE_NORMAL
                    }
                    result.success(true)
                }

                "drawStrokes" -> {
                    if (service == null) result.error("NO_SERVICE", "Off", null)
                    else {
                        val rawStrokes = call.argument<List<List<List<num>>>>("strokes") ?: emptyList()
                        val dur = (call.argument<num>("duration") ?: 300).toLong()
                        val strokes = rawStrokes.map { stroke ->
                            stroke.map { pt -> Pair(pt[0].toFloat(), pt[1].toFloat()) }
                        }
                        service.executeMultiStrokeDrawing(strokes, dur) { ok ->
                            runOnUiThread { result.success(ok) }
                        }
                    }
                }

                "pinch" -> {
                    if (service == null) result.error("NO_SERVICE", "Off", null)
                    else {
                        val cx = (call.argument<num>("x") ?: 540).toFloat()
                        val cy = (call.argument<num>("y") ?: 1200).toFloat()
                        val zoomIn = call.argument<Boolean>("zoomIn") ?: true
                        service.executePinchGesture(cx, cy, zoomIn) { ok ->
                            runOnUiThread { result.success(ok) }
                        }
                    }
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

                "stopTeaching" -> {
                    if (service == null) result.error("NO_SERVICE", "Service off", null)
                    else result.success(service.stopTeachingAndExportJson())
                }

                else -> result.notImplemented()
            }
        }
    }
}
