package com.example.ji_agent

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.graphics.Path
import android.graphics.Rect
import android.os.Bundle
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import org.json.JSONArray
import org.json.JSONObject

class JiAccessibilityService : AccessibilityService() {

    companion object {
        var instance: JiAccessibilityService? = null
    }

    override fun onServiceConnected() {
        super.onServiceConnected()
        instance = this
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {}

    override fun onInterrupt() {
        instance = null
    }

    override fun onDestroy() {
        instance = null
        super.onDestroy()
    }

    fun tapAt(x: Float, y: Float): Boolean {
        val path = Path().apply { moveTo(x, y) }
        val stroke = GestureDescription.StrokeDescription(path, 0L, 60L)
        val gesture = GestureDescription.Builder().addStroke(stroke).build()
        return dispatchGesture(gesture, null, null)
    }

    fun swipe(x1: Float, y1: Float, x2: Float, y2: Float, durationMs: Long = 350L): Boolean {
        val path = Path().apply {
            moveTo(x1, y1)
            lineTo(x2, y2)
        }
        val stroke = GestureDescription.StrokeDescription(path, 0L, durationMs)
        val gesture = GestureDescription.Builder().addStroke(stroke).build()
        return dispatchGesture(gesture, null, null)
    }

    private fun getAllRoots(): List<AccessibilityNodeInfo> {
        val list = mutableListOf<AccessibilityNodeInfo>()
        try {
            windows?.forEach { win ->
                win.root?.let { list.add(it) }
            }
        } catch (_: Exception) {}
        if (list.isEmpty()) {
            rootInActiveWindow?.let { list.add(it) }
        }
        return list
    }

    private fun trySetOrPaste(target: AccessibilityNodeInfo, text: String, args: Bundle): Boolean {
        if (target.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)) return true
        return try {
            val cb = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
            cb.setPrimaryClip(ClipData.newPlainText("Ji", text))
            target.performAction(AccessibilityNodeInfo.ACTION_PASTE)
        } catch (_: Exception) {
            false
        }
    }

    fun inputText(text: String): Boolean {
        val args = Bundle().apply {
            putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text)
        }
        val roots = getAllRoots()
        for (root in roots) {
            val focused = root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
            if (focused != null && focused.isEditable && trySetOrPaste(focused, text, args)) return true
        }
        for (root in roots) {
            val editable = findEditableNode(root)
            if (editable != null && trySetOrPaste(editable, text, args)) return true
        }
        return false
    }

    fun pressEnter(): Boolean {
        for (root in getAllRoots()) {
            val target = root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT) ?: findEditableNode(root)
            if (target != null && android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.R) {
                if (target.performAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_IME_ENTER.id)) return true
            }
        }
        return false
    }

    private fun findEditableNode(node: AccessibilityNodeInfo?): AccessibilityNodeInfo? {
        if (node == null) return null
        if (node.isEditable && node.isVisibleToUser) return node
        for (i in 0 until node.childCount) {
            val found = findEditableNode(node.getChild(i))
            if (found != null) return found
        }
        return null
    }

    fun dumpScreenElements(): String {
        val root = rootInActiveWindow ?: getAllRoots().firstOrNull() ?: return "[]"
        val interactiveList = mutableListOf<JSONObject>()
        val labelList = mutableListOf<JSONObject>()
        val metrics = resources.displayMetrics
        val w = metrics.widthPixels.coerceAtLeast(1)
        val h = metrics.heightPixels.coerceAtLeast(1)

        fun traverse(node: AccessibilityNodeInfo?) {
            if (node == null || !node.isVisibleToUser) return
            val text = node.text?.toString()?.trim() ?: ""
            val desc = node.contentDescription?.toString()?.trim() ?: ""
            val isInteractive = node.isClickable || node.isEditable
            if (text.isNotEmpty() || desc.isNotEmpty() || isInteractive) {
                val rect = Rect()
                node.getBoundsInScreen(rect)
                val cx = rect.centerX().coerceIn(0, w - 1)
                val cy = rect.centerY().coerceIn(0, h - 1)
                val col = ((cx.toFloat() / w) * 10).toInt().coerceIn(0, 9)
                val row = ((cy.toFloat() / h) * 24).toInt().coerceIn(0, 23)
                val dot = row * 10 + col + 1

                val obj = JSONObject()
                obj.put("dot", dot)
                obj.put("x", cx)
                obj.put("y", cy)
                if (text.isNotEmpty()) obj.put("text", text.take(60))
                if (desc.isNotEmpty()) obj.put("desc", desc.take(60))
                obj.put("editable", node.isEditable)
                obj.put("clickable", node.isClickable)

                if (isInteractive && interactiveList.size < 30) {
                    interactiveList.add(obj)
                } else if (!isInteractive && labelList.size < 15) {
                    labelList.add(obj)
                }
            }
            for (i in 0 until node.childCount) {
                traverse(node.getChild(i))
            }
        }
        traverse(root)
        val arrOut = JSONArray()
        interactiveList.forEach { arrOut.put(it) }
        labelList.forEach { arrOut.put(it) }
        return arrOut.toString()
    }
}
