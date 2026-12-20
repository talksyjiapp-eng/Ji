package com.example.ji_agent

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val CHANNEL = "com.example.ji_agent/control"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            val svc = JiAccessibilityService.instance
            when (call.method) {
                "isServiceEnabled" -> {
                    result.success(svc != null)
                }
                "openAccessibilitySettings" -> {
                    startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    result.success(true)
                }
                "requestBatteryUnrestricted" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                        if (!pm.isIgnoringBatteryOptimizations(packageName)) {
                            val intent = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
                                data = Uri.parse("package:$packageName")
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(intent)
                        }
                    }
                    result.success(true)
                }
                "startKeepAlive" -> {
                    val status = call.argument<String>("status") ?: "Ji Agent Running"
                    val intent = Intent(this, AgentKeepAliveService::class.java).apply {
                        putExtra("status", status)
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        startForegroundService(intent)
                    } else {
                        startService(intent)
                    }
                    result.success(true)
                }
                "stopKeepAlive" -> {
                    stopService(Intent(this, AgentKeepAliveService::class.java))
                    result.success(true)
                }
                "getScreenElements" -> {
                    result.success(svc?.dumpScreenElements() ?: "[]")
                }
                "tapDot" -> {
                    val dot = (call.argument<Number>("dot")?.toInt() ?: 120).coerceIn(1, 240)
                    val metrics = resources.displayMetrics
                    val idx = dot - 1
                    val col = idx % 10
                    val row = idx / 10
                    val x = ((col + 0.5f) / 10f) * metrics.widthPixels
                    val y = ((row + 0.5f) / 24f) * metrics.heightPixels
                    result.success(svc?.tapAt(x, y) ?: false)
                }
                "tapXY" -> {
                    val x = call.argument<Number>("x")?.toFloat() ?: 0f
                    val y = call.argument<Number>("y")?.toFloat() ?: 0f
                    result.success(svc?.tapAt(x, y) ?: false)
                }
                "swipe" -> {
                    val dir = call.argument<String>("direction") ?: "up"
                    val metrics = resources.displayMetrics
                    val cx = metrics.widthPixels * 0.5f
                    val h = metrics.heightPixels.toFloat()
                    val ok = when (dir) {
                        "up" -> svc?.swipe(cx, h * 0.75f, cx, h * 0.25f) ?: false
                        "down" -> svc?.swipe(cx, h * 0.25f, cx, h * 0.75f) ?: false
                        "left" -> svc?.swipe(metrics.widthPixels * 0.85f, h * 0.5f, metrics.widthPixels * 0.15f, h * 0.5f) ?: false
                        "right" -> svc?.swipe(metrics.widthPixels * 0.15f, h * 0.5f, metrics.widthPixels * 0.85f, h * 0.5f) ?: false
                        else -> false
                    }
                    result.success(ok)
                }
                "inputText" -> {
                    val text = call.argument<String>("text") ?: ""
                    result.success(svc?.inputText(text) ?: false)
                }
                "pressEnter" -> {
                    result.success(svc?.pressEnter() ?: false)
                }
                "globalAction" -> {
                    val action = call.argument<String>("action") ?: "back"
                    val code = when (action) {
                        "home" -> android.accessibilityservice.AccessibilityService.GLOBAL_ACTION_HOME
                        "recents" -> android.accessibilityservice.AccessibilityService.GLOBAL_ACTION_RECENTS
                        else -> android.accessibilityservice.AccessibilityService.GLOBAL_ACTION_BACK
                    }
                    result.success(svc?.performGlobalAction(code) ?: false)
                }
                "launchApp" -> {
                    val pkg = call.argument<String>("package") ?: ""
                    val launchIntent = packageManager.getLaunchIntentForPackage(pkg)
                    if (launchIntent != null) {
                        launchIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(launchIntent)
                        result.success(true)
                    } else {
                        result.success(false)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }
}
