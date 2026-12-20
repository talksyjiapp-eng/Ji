package com.example.ji_agent

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.Path
import android.graphics.PixelFormat
import android.graphics.Rect
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.util.Base64
import android.view.Display
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.TextView
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors
import kotlin.math.abs

class JiAccessibilityService : AccessibilityService() {

    companion object {
        var instance: JiAccessibilityService? = null
        var isRecording: Boolean = false
        val recordedSteps = mutableListOf<JSONObject>()
    }

    private var windowManager: WindowManager? = null
    private var floatingBubbleView: View? = null

    override fun onServiceConnected() {
        super.onServiceConnected()
        instance = this
        showSystemFloatingBubble()
    }

    override fun onUnbind(intent: Intent?): Boolean {
        removeSystemFloatingBubble()
        instance = null
        return super.onUnbind(intent)
    }

    fun showSystemFloatingBubble() {
        if (floatingBubbleView != null) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && !Settings.canDrawOverlays(this)) return

        try {
            windowManager = getSystemService(WINDOW_SERVICE) as WindowManager
            val bg = android.graphics.drawable.GradientDrawable().apply {
                shape = android.graphics.drawable.GradientDrawable.OVAL
                setColor(Color.parseColor("#E60B0F24"))
                setStroke(4, Color.parseColor("#00E5FF"))
            }
            val bubble = TextView(this).apply {
                text = "Ji"
                textSize = 16f
                typeface = android.graphics.Typeface.DEFAULT_BOLD
                setTextColor(Color.WHITE)
                gravity = Gravity.CENTER
                background = bg
                width = 128
                height = 128
            }

            val layoutType = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
            } else {
                @Suppress("DEPRECATION")
                WindowManager.LayoutParams.TYPE_PHONE
            }

            val params = WindowManager.LayoutParams(
                WindowManager.LayoutParams.WRAP_CONTENT,
                WindowManager.LayoutParams.WRAP_CONTENT,
                layoutType,
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE,
                PixelFormat.TRANSLUCENT
            ).apply {
                gravity = Gravity.TOP or Gravity.END
                x = 16
                y = 260
            }

            var initialX = 0
            var initialY = 0
            var touchX = 0f
            var touchY = 0f

            bubble.setOnTouchListener { _, event ->
                when (event.action) {
                    MotionEvent.ACTION_DOWN -> {
                        initialX = params.x
                        initialY = params.y
                        touchX = event.rawX
                        touchY = event.rawY
                        true
                    }
                    MotionEvent.ACTION_MOVE -> {
                        params.x = initialX - (event.rawX - touchX).toInt()
                        params.y = initialY + (event.rawY - touchY).toInt()
                        windowManager?.updateViewLayout(bubble, params)
                        true
                    }
                    MotionEvent.ACTION_UP -> {
                        if (abs(event.rawX - touchX) < 12 && abs(event.rawY - touchY) < 12) {
                            val launch = packageManager.getLaunchIntentForPackage(packageName)?.apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                            }
                            if (launch != null) startActivity(launch)
                        }
                        true
                    }
                    else -> false
                }
            }

            windowManager?.addView(bubble, params)
            floatingBubbleView = bubble
        } catch (_: Exception) {}
    }

    private fun removeSystemFloatingBubble() {
        try {
            if (floatingBubbleView != null) {
                windowManager?.removeView(floatingBubbleView)
                floatingBubbleView = null
            }
        } catch (_: Exception) {}
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (!isRecording || event == null) return
        val source = event.source ?: return
        val bounds = Rect()
        source.getBoundsInScreen(bounds)

        when (event.eventType) {
            AccessibilityEvent.TYPE_VIEW_CLICKED -> {
                val step = JSONObject().apply {
                    put("action", "tap")
                    put("x", bounds.centerX())
                    put("y", bounds.centerY())
                    put("text", source.text?.toString()?.trim() ?: "")
                    put("desc", source.contentDescription?.toString()?.trim() ?: "")
                    put("viewId", source.viewIdResourceName ?: "")
                    put("package", event.packageName?.toString() ?: "")
                }
                recordedSteps.add(step)
            }
            AccessibilityEvent.TYPE_VIEW_TEXT_CHANGED -> {
                val step = JSONObject().apply {
                    put("action", "type")
                    put("text", event.text?.joinToString("") ?: "")
                    put("viewId", source.viewIdResourceName ?: "")
                }
                recordedSteps.add(step)
            }
        }
    }

    override fun onInterrupt() {}

    fun dotToCoordinates(dot: Int): Pair<Float, Float> {
        val dm = resources.displayMetrics
        val d = dot.coerceIn(1, 240) - 1
        return Pair((dm.widthPixels / 10f) * (d % 10 + 0.5f), (dm.heightPixels / 24f) * (d / 10 + 0.5f))
    }

    fun setClipboardText(text: String): Boolean {
        return try {
            val cb = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
            cb.setPrimaryClip(ClipData.newPlainText("Ji", text))
            true
        } catch (_: Exception) {
            false
        }
    }

    fun executePathGesture(
        points: List<Pair<Float, Float>>,
        durationMs: Long = 350L,
        onComplete: ((Boolean) -> Unit)? = null
    ) {
        if (points.isEmpty()) {
            onComplete?.invoke(false)
            return
        }
        val path = Path()
        path.moveTo(points[0].first, points[0].second)
        if (points.size == 1) {
            path.lineTo(points[0].first + 1.5f, points[0].second + 1.5f)
        } else {
            for (i in 1 until points.size) {
                val p = points[i - 1]
                val c = points[i]
                path.quadTo(p.first, p.second, (p.first + c.first) / 2f, (p.second + c.second) / 2f)
            }
            path.lineTo(points.last().first, points.last().second)
        }
        val stroke = GestureDescription.StrokeDescription(path, 0L, durationMs.coerceIn(50L, 5000L))
        val gesture = GestureDescription.Builder().addStroke(stroke).build()
        dispatchGesture(gesture, object : GestureResultCallback() {
            override fun onCompleted(g: GestureDescription?) { onComplete?.invoke(true) }
            override fun onCancelled(g: GestureDescription?) { onComplete?.invoke(false) }
        }, null)
    }

    fun executeMultiStrokeDrawing(
        strokesList: List<List<Pair<Float, Float>>>,
        strokeDurationMs: Long = 300L,
        onComplete: ((Boolean) -> Unit)? = null
    ) {
        val safeStrokes = strokesList.filter { it.isNotEmpty() }.take(20)
        if (safeStrokes.isEmpty()) {
            onComplete?.invoke(false)
            return
        }
        val builder = GestureDescription.Builder()
        var startTime = 0L
        val safeDur = strokeDurationMs.coerceIn(60L, 2500L)

        for (pts in safeStrokes) {
            val path = Path()
            path.moveTo(pts[0].first, pts[0].second)
            if (pts.size == 1) {
                path.lineTo(pts[0].first + 1.5f, pts[0].second + 1.5f)
            } else {
                for (i in 1 until pts.size) {
                    val p = pts[i - 1]
                    val c = pts[i]
                    path.quadTo(p.first, p.second, (p.first + c.first) / 2f, (p.second + c.second) / 2f)
                }
                path.lineTo(pts.last().first, pts.last().second)
            }
            builder.addStroke(GestureDescription.StrokeDescription(path, startTime, safeDur))
            startTime += safeDur + 50L
        }

        dispatchGesture(builder.build(), object : GestureResultCallback() {
            override fun onCompleted(g: GestureDescription?) { onComplete?.invoke(true) }
            override fun onCancelled(g: GestureDescription?) { onComplete?.invoke(false) }
        }, null)
    }

    fun executePinchGesture(centerX: Float, centerY: Float, zoomIn: Boolean, onComplete: ((Boolean) -> Unit)? = null) {
        val startOffset = if (zoomIn) 60f else 280f
        val endOffset = if (zoomIn) 280f else 60f

        val p1 = Path().apply {
            moveTo(centerX - startOffset, centerY - startOffset)
            lineTo(centerX - endOffset, centerY - endOffset)
        }
        val p2 = Path().apply {
            moveTo(centerX + startOffset, centerY + startOffset)
            lineTo(centerX + endOffset, centerY + endOffset)
        }

        val gesture = GestureDescription.Builder()
            .addStroke(GestureDescription.StrokeDescription(p1, 0L, 400L))
            .addStroke(GestureDescription.StrokeDescription(p2, 0L, 400L))
            .build()

        dispatchGesture(gesture, object : GestureResultCallback() {
            override fun onCompleted(g: GestureDescription?) { onComplete?.invoke(true) }
            override fun onCancelled(g: GestureDescription?) { onComplete?.invoke(false) }
        }, null)
    }

    fun launchAppByName(appName: String): Boolean {
        val pm = packageManager
        val intent = Intent(Intent.ACTION_MAIN, null).apply { addCategory(Intent.CATEGORY_LAUNCHER) }
        val apps = pm.queryIntentActivities(intent, 0)
        val query = appName.lowercase().trim()
        for (resolveInfo in apps) {
            val label = resolveInfo.loadLabel(pm).toString().lowercase()
            val pkg = resolveInfo.activityInfo.packageName.lowercase()
            if (label.contains(query) || pkg.contains(query)) {
                val launchIntent = pm.getLaunchIntentForPackage(resolveInfo.activityInfo.packageName)
                if (launchIntent != null) {
                    launchIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    startActivity(launchIntent)
                    return true
                }
            }
        }
        return false
    }

    fun performSystemAction(actionName: String): Boolean {
        val actionId = when (actionName.lowercase()) {
            "back" -> GLOBAL_ACTION_BACK
            "home" -> GLOBAL_ACTION_HOME
            "recents" -> GLOBAL_ACTION_RECENTS
            "notifications" -> GLOBAL_ACTION_NOTIFICATIONS
            else -> return false
        }
        return performGlobalAction(actionId)
    }

    fun smartUniversalType(text: String, clearFirst: Boolean = false, pressEnter: Boolean = true): Boolean {
        val root = rootInActiveWindow ?: return false
        var target = root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
        if (target == null) {
            fun findEditable(node: AccessibilityNodeInfo?): AccessibilityNodeInfo? {
                if (node == null) return null
                if (node.isEditable) return node
                for (i in 0 until node.childCount) {
                    val found = findEditable(node.getChild(i))
                    if (found != null) return found
                }
                return null
            }
            target = findEditable(root)
        }
        if (target == null) return false

        target.performAction(AccessibilityNodeInfo.ACTION_FOCUS)

        if (clearFirst) {
            val clearArgs = Bundle().apply {
                putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, "")
            }
            target.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, clearArgs)
        }

        val args = Bundle().apply {
            putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text)
        }
        var success = target.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)

        if (!success) {
            setClipboardText(text)
            success = target.performAction(AccessibilityNodeInfo.ACTION_PASTE)
        }

        if (success && pressEnter && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            target.performAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_IME_ENTER.id)
        }
        return success
    }

    fun dumpScreenMap(): String {
        val root = rootInActiveWindow ?: return "{\"package\":\"unknown\",\"elements\":[]}"
        val pkgName = root.packageName?.toString() ?: "unknown"
        val elements = JSONArray()
        var index = 1
        fun traverse(node: AccessibilityNodeInfo?) {
            if (node == null || !node.isVisibleToUser) return
            val text = node.text?.toString()?.trim() ?: ""
            val desc = node.contentDescription?.toString()?.trim() ?: ""
            val viewId = node.viewIdResourceName?.substringAfterLast("/") ?: ""
            if (node.isClickable || node.isEditable || text.isNotEmpty() || desc.isNotEmpty()) {
                val rect = Rect()
                node.getBoundsInScreen(rect)
                if (rect.width() > 5 && rect.height() > 5 && index <= 65) {
                    val item = JSONObject().apply {
                        put("id", index++)
                        if (text.isNotEmpty()) put("text", text)
                        if (desc.isNotEmpty()) put("desc", desc)
                        if (viewId.isNotEmpty()) put("vid", viewId)
                        if (node.isClickable) put("click", true)
                        if (node.isEditable) put("edit", true)
                        put("x", rect.centerX())
                        put("y", rect.centerY())
                    }
                    elements.put(item)
                }
            }
            for (i in 0 until node.childCount) traverse(node.getChild(i))
        }
        traverse(root)
        return JSONObject().apply {
            put("package", pkgName)
            put("elements", elements)
        }.toString()
    }

    fun captureScreenBase64(onResult: (String?) -> Unit) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) { onResult(null); return }
        takeScreenshot(Display.DEFAULT_DISPLAY, Executors.newSingleThreadExecutor(), object : TakeScreenshotCallback {
            override fun onSuccess(screenshot: ScreenshotResult) {
                try {
                    val hwBuffer = screenshot.hardwareBuffer
                    val bitmap = Bitmap.wrapHardwareBuffer(hwBuffer, screenshot.colorSpace)
                    hwBuffer.close()
                    if (bitmap != null) {
                        val softBitmap = bitmap.copy(Bitmap.Config.ARGB_8888, false)
                        val scaled = Bitmap.createScaledBitmap(softBitmap, 480, 1040, true)
                        val out = ByteArrayOutputStream()
                        scaled.compress(Bitmap.CompressFormat.JPEG, 60, out)
                        onResult(Base64.encodeToString(out.toByteArray(), Base64.NO_WRAP))
                    } else onResult(null)
                } catch (_: Exception) { onResult(null) }
            }
            override fun onFailure(errorCode: Int) { onResult(null) }
        })
    }

    fun startTeaching() { recordedSteps.clear(); isRecording = true }
    fun stopTeachingAndExportJson(): String {
        isRecording = false
        return JSONArray().apply { recordedSteps.forEach { put(it) } }.toString()
    }

    fun smartScroll(direction: String, onComplete: ((Boolean) -> Unit)? = null) {
        val dm = resources.displayMetrics
        val w = dm.widthPixels.toFloat()
        val h = dm.heightPixels.toFloat()
        val pts = when (direction.lowercase()) {
            "down" -> listOf(Pair(w * 0.5f, h * 0.75f), Pair(w * 0.5f, h * 0.25f))
            "up" -> listOf(Pair(w * 0.5f, h * 0.25f), Pair(w * 0.5f, h * 0.75f))
            "left" -> listOf(Pair(w * 0.85f, h * 0.5f), Pair(w * 0.15f, h * 0.5f))
            "right" -> listOf(Pair(w * 0.15f, h * 0.5f), Pair(w * 0.85f, h * 0.5f))
            else -> listOf(Pair(w * 0.5f, h * 0.70f), Pair(w * 0.5f, h * 0.30f))
        }
        executePathGesture(pts, 320L, onComplete)
    }
}
