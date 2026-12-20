package com.example.ji_agent

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Path
import android.graphics.Rect
import android.os.Build
import android.os.Bundle
import android.util.Base64
import android.view.Display
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

class JiAccessibilityService : AccessibilityService() {

    companion object {
        var instance: JiAccessibilityService? = null
        var isRecording: Boolean = false
        val recordedSteps = mutableListOf<JSONObject>()
    }

    override fun onServiceConnected() {
        super.onServiceConnected()
        instance = this
    }

    override fun onUnbind(intent: Intent?): Boolean {
        instance = null
        return super.onUnbind(intent)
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
                    put("timestamp", System.currentTimeMillis())
                }
                recordedSteps.add(step)
            }
            AccessibilityEvent.TYPE_VIEW_TEXT_CHANGED -> {
                val step = JSONObject().apply {
                    put("action", "type")
                    put("text", event.text?.joinToString("") ?: "")
                    put("viewId", source.viewIdResourceName ?: "")
                    put("timestamp", System.currentTimeMillis())
                }
                recordedSteps.add(step)
            }
        }
    }

    override fun onInterrupt() {}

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
                val prev = points[i - 1]
                val curr = points[i]
                val midX = (prev.first + curr.first) / 2f
                val midY = (prev.second + curr.second) / 2f
                path.quadTo(prev.first, prev.second, midX, midY)
            }
            val last = points.last()
            path.lineTo(last.first, last.second)
        }

        val safeDuration = durationMs.coerceIn(50L, 5000L)
        val stroke = GestureDescription.StrokeDescription(path, 0L, safeDuration)
        val gesture = GestureDescription.Builder().addStroke(stroke).build()

        dispatchGesture(gesture, object : GestureResultCallback() {
            override fun onCompleted(gestureDescription: GestureDescription?) {
                onComplete?.invoke(true)
            }

            override fun onCancelled(gestureDescription: GestureDescription?) {
                onComplete?.invoke(false)
            }
        }, null)
    }

    fun launchAppByName(appName: String): Boolean {
        val pm = packageManager
        val intent = Intent(Intent.ACTION_MAIN, null).apply {
            addCategory(Intent.CATEGORY_LAUNCHER)
        }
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

    fun inputTextOnFocusedNode(text: String, pressEnter: Boolean = true): Boolean {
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

        val args = Bundle().apply {
            putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text)
        }
        val typed = target.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)

        if (typed && pressEnter && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            target.performAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_IME_ENTER.id)
        }
        return typed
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
            val isClickable = node.isClickable || node.isEditable

            if (isClickable || text.isNotEmpty() || desc.isNotEmpty()) {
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

            for (i in 0 until node.childCount) {
                traverse(node.getChild(i))
            }
        }

        traverse(root)
        val result = JSONObject().apply {
            put("package", pkgName)
            put("elements", elements)
        }
        return result.toString()
    }

    fun captureScreenBase64(onResult: (String?) -> Unit) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            onResult(null)
            return
        }
        takeScreenshot(
            Display.DEFAULT_DISPLAY,
            Executors.newSingleThreadExecutor(),
            object : TakeScreenshotCallback {
                override fun onSuccess(screenshot: ScreenshotResult) {
                    try {
                        val hwBuffer = screenshot.hardwareBuffer
                        val colorSpace = screenshot.colorSpace
                        val bitmap = Bitmap.wrapHardwareBuffer(hwBuffer, colorSpace)
                        hwBuffer.close()
                        if (bitmap != null) {
                            val softBitmap = bitmap.copy(Bitmap.Config.ARGB_8888, false)
                            val scaled = Bitmap.createScaledBitmap(softBitmap, 480, 1040, true)
                            val out = ByteArrayOutputStream()
                            scaled.compress(Bitmap.CompressFormat.JPEG, 60, out)
                            val b64 = Base64.encodeToString(out.toByteArray(), Base64.NO_WRAP)
                            onResult(b64)
                        } else {
                            onResult(null)
                        }
                    } catch (e: Exception) {
                        onResult(null)
                    }
                }

                override fun onFailure(errorCode: Int) {
                    onResult(null)
                }
            }
        )
    }

    fun startTeaching() {
        recordedSteps.clear()
        isRecording = true
    }

    fun stopTeachingAndExportJson(): String {
        isRecording = false
        val array = JSONArray()
        recordedSteps.forEach { array.put(it) }
        return array.toString()
    }

    fun dotToCoordinates(dot: Int): Pair<Float, Float> {
        val dm = resources.displayMetrics
        val d = dot.coerceIn(1, 240) - 1
        return Pair((dm.widthPixels / 10f) * (d % 10 + 0.5f), (dm.heightPixels / 24f) * (d / 10 + 0.5f))
    }

    fun setClipboardText(text: String): Boolean {
        return try {
            val cb = getSystemService(android.content.Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager
            cb.setPrimaryClip(android.content.ClipData.newPlainText("Ji", text))
            true
        } catch (_: Exception) {
            false
        }
    }

    // --- ADVANCED MULTI-STROKE DRAWING (Pen lift + multiple connected strokes) ---
    fun executeMultiStrokeDrawing(
        strokesList: List<List<Pair<Float, Float>>>,
        strokeDurationMs: Long = 350L,
        onComplete: ((Boolean) -> Unit)? = null
    ) {
        if (strokesList.isEmpty()) { onComplete?.invoke(false); return }
        val builder = GestureDescription.Builder()
        var currentStartTime = 0L
        val safeDur = strokeDurationMs.coerceIn(60L, 3000L)

        for (pts in strokesList) {
            if (pts.isEmpty()) continue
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
            // Note: Android allows up to 20 strokes per GestureDescription
            builder.addStroke(GestureDescription.StrokeDescription(path, currentStartTime, safeDur))
            currentStartTime += safeDur + 60L
        }

        dispatchGesture(builder.build(), object : GestureResultCallback() {
            override fun onCompleted(g: GestureDescription?) { onComplete?.invoke(true) }
            override fun onCancelled(g: GestureDescription?) { onComplete?.invoke(false) }
        }, null)
    }

    // --- TWO-FINGER PINCH ZOOM IN / OUT ---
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

    // --- 3-LAYER UNIVERSAL TYPING ENGINE (Works on standard, custom, and WebView boxes) ---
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

        // Layer 1: Direct SET_TEXT
        val args = Bundle().apply {
            putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text)
        }
        var success = target.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)

        // Layer 2: Clipboard + ACTION_PASTE fallback (for WebViews & custom chat inputs)
        if (!success) {
            setClipboardText(text)
            success = target.performAction(AccessibilityNodeInfo.ACTION_PASTE)
        }

        // Submit / Enter key
        if (success && pressEnter && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            target.performAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_IME_ENTER.id)
        }
        return success
    }
}
