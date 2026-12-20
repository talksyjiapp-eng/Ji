package com.example.ji_agent

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "com.example.ji_agent/control"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName).setMethodCallHandler { call, result ->
            var replied = false
            fun ok(value: Any?) {
                if (!replied) {
                    replied = true
                    result.success(value)
                }
            }

            when (call.method) {
                "isServiceEnabled" -> ok(JiAccessibilityService.instance != null)
                "getScreenSnapshot" -> ok(JiAccessibilityService.instance?.dumpScreenSnapshot() ?: "{\"package\":\"\",\"elements\":[]}")
                "isOnOwnApp" -> ok(JiAccessibilityService.instance?.isOnOwnApp() ?: true)
                "openAccessibilitySettings" -> {
                    startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    ok(true)
                }
                "canDrawOverlays" -> ok(
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) Settings.canDrawOverlays(this) else true
                )
                "requestOverlayPermission" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && !Settings.canDrawOverlays(this)) {
                        val intent = Intent(
                            Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                            Uri.parse("package:$packageName")
                        ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(intent)
                    }
                    ok(true)
                }
                "requestBatteryUnrestricted" -> {
                    try {
                        val pm = getSystemService(PowerManager::class.java)
                        if (pm != null && !pm.isIgnoringBatteryOptimizations(packageName)) {
                            val intent = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
                                data = Uri.parse("package:$packageName")
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(intent)
                        }
                    } catch (_: Exception) {}
                    ok(true)
                }
                "startKeepAlive" -> {
                    val status = call.argument<String>("status") ?: "Ji running"
                    val intent = Intent(this, AgentKeepAliveService::class.java).putExtra("status", status)
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) startForegroundService(intent)
                    else startService(intent)
                    ok(true)
                }
                "stopKeepAlive" -> {
                    stopService(Intent(this, AgentKeepAliveService::class.java))
                    ok(true)
                }
                "startMascot" -> {
                    val intent = Intent(this, JiMascotOverlayService::class.java)
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) startForegroundService(intent)
                    else startService(intent)
                    ok(true)
                }
                "stopMascot" -> {
                    stopService(Intent(this, JiMascotOverlayService::class.java))
                    ok(true)
                }
                "mascotSpeak" -> {
                    val text = call.argument<String>("text") ?: ""
                    JiMascotOverlayService.instance?.speak(text)
                    ok(true)
                }
                "mascotGlideAndTap" -> {
                    val dot = (call.argument<Number>("dot")?.toInt() ?: 120).coerceIn(1, 240)
                    val speakText = call.argument<String>("speak") ?: ""
                    val metrics = resources.displayMetrics
                    val idx = dot - 1
                    val col = idx % 10
                    val row = idx / 10
                    val x = (((col + 0.5f) / 10f) * metrics.widthPixels).toInt()
                    val y = (((row + 0.5f) / 24f) * metrics.heightPixels).toInt()
                    val mascot = JiMascotOverlayService.instance
                    if (mascot != null) {
                        mascot.glideAndTap(x, y, speakText) { done ->
                            runOnUiThread { ok(done) }
                        }
                    } else {
                        ok(JiAccessibilityService.instance?.tapAt(x.toFloat(), y.toFloat()) ?: false)
                    }
                }
                "mascotGlideAndSwipe" -> {
                    val dir = call.argument<String>("direction") ?: "up"
                    val speakText = call.argument<String>("speak") ?: ""
                    val mascot = JiMascotOverlayService.instance
                    if (mascot != null) {
                        mascot.glideAndSwipe(dir, speakText) { done ->
                            runOnUiThread { ok(done) }
                        }
                    } else {
                        val metrics = resources.displayMetrics
                        val cx = metrics.widthPixels * 0.5f
                        val h = metrics.heightPixels.toFloat()
                        val done = when (dir) {
                            "down" -> JiAccessibilityService.instance?.swipe(cx, h * 0.25f, cx, h * 0.75f) ?: false
                            "left" -> JiAccessibilityService.instance?.swipe(metrics.widthPixels * 0.85f, h * 0.5f, metrics.widthPixels * 0.15f, h * 0.5f) ?: false
                            "right" -> JiAccessibilityService.instance?.swipe(metrics.widthPixels * 0.15f, h * 0.5f, metrics.widthPixels * 0.85f, h * 0.5f) ?: false
                            else -> JiAccessibilityService.instance?.swipe(cx, h * 0.75f, cx, h * 0.25f) ?: false
                        }
                        ok(done)
                    }
                }
                "tapDot" -> {
                    val dot = (call.argument<Number>("dot")?.toInt() ?: 120).coerceIn(1, 240)
                    val metrics = resources.displayMetrics
                    val idx = dot - 1
                    val x = (((idx % 10) + 0.5f) / 10f) * metrics.widthPixels
                    val y = (((idx / 10) + 0.5f) / 24f) * metrics.heightPixels
                    ok(JiAccessibilityService.instance?.tapAt(x, y) ?: false)
                }
                "swipe" -> {
                    val dir = call.argument<String>("direction") ?: "up"
                    val metrics = resources.displayMetrics
                    val cx = metrics.widthPixels * 0.5f
                    val h = metrics.heightPixels.toFloat()
                    val done = when (dir) {
                        "down" -> JiAccessibilityService.instance?.swipe(cx, h * 0.25f, cx, h * 0.75f) ?: false
                        "left" -> JiAccessibilityService.instance?.swipe(metrics.widthPixels * 0.85f, h * 0.5f, metrics.widthPixels * 0.15f, h * 0.5f) ?: false
                        "right" -> JiAccessibilityService.instance?.swipe(metrics.widthPixels * 0.15f, h * 0.5f, metrics.widthPixels * 0.85f, h * 0.5f) ?: false
                        else -> JiAccessibilityService.instance?.swipe(cx, h * 0.75f, cx, h * 0.25f) ?: false
                    }
                    ok(done)
                }
                "inputText" -> ok(JiAccessibilityService.instance?.inputText(call.argument<String>("text") ?: "") ?: false)
                "pressEnter" -> ok(JiAccessibilityService.instance?.pressEnter() ?: false)
                "globalAction" -> {
                    val act = call.argument<String>("action") ?: "back"
                    val globalId = if (act == "home") android.accessibilityservice.AccessibilityService.GLOBAL_ACTION_HOME
                    else android.accessibilityservice.AccessibilityService.GLOBAL_ACTION_BACK
                    ok(JiAccessibilityService.instance?.performGlobalAction(globalId) ?: false)
                }
                "launchApp" -> {
                    val pkg = call.argument<String>("package") ?: ""
                    val intent = packageManager.getLaunchIntentForPackage(pkg)?.apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    if (intent != null) {
                        startActivity(intent)
                        ok(true)
                    } else ok(false)
                }
                else -> result.notImplemented()
            }
        }
    }
}
