package com.example.ji_agent

import android.animation.ValueAnimator
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.PixelFormat
import android.graphics.RectF
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.view.animation.AccelerateDecelerateInterpolator
import java.util.Locale
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.sin

class JiMascotOverlayService : Service(), TextToSpeech.OnInitListener {

    companion object {
        var instance: JiMascotOverlayService? = null
    }

    private lateinit var wm: WindowManager
    private lateinit var params: WindowManager.LayoutParams
    private lateinit var mascotView: LivingMascotView
    private val mainHandler = Handler(Looper.getMainLooper())
    private var tts: TextToSpeech? = null
    private var ttsReady = false

    private var posX = 650
    private var posY = 320
    private var activeAnimator: ValueAnimator? = null
    private var gestureMode = "idle"

    override fun onCreate() {
        super.onCreate()
        instance = this
        wm = getSystemService(Context.WINDOW_SERVICE) as WindowManager
        tts = TextToSpeech(this, this)
        createChannel()

        val sizePx = dp(88)
        val metrics = resources.displayMetrics
        posX = (metrics.widthPixels - sizePx - dp(12)).coerceAtLeast(0)
        posY = (metrics.heightPixels * 0.25f).toInt()

        val overlayType = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        } else {
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE
        }

        params = WindowManager.LayoutParams(
            sizePx,
            sizePx,
            overlayType,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = posX
            y = posY
        }

        mascotView = LivingMascotView(this)
        setupDrag()
        try {
            wm.addView(mascotView, params)
        } catch (_: Exception) {}

        startForegroundCompact("Ji zinda overlay active")
    }

    override fun onInit(status: Int) {
        if (status == TextToSpeech.SUCCESS) {
            val res = tts?.setLanguage(Locale("hi", "IN"))
            if (res == TextToSpeech.LANG_MISSING_DATA || res == TextToSpeech.LANG_NOT_SUPPORTED) {
                tts?.language = Locale.US
            }
            ttsReady = true
        }
    }

    private fun setupDrag() {
        var downX = 0
        var downY = 0
        var touchX = 0f
        var touchY = 0f
        var moved = false

        mascotView.setOnTouchListener { _, ev ->
            when (ev.action) {
                MotionEvent.ACTION_DOWN -> {
                    activeAnimator?.cancel()
                    downX = params.x
                    downY = params.y
                    touchX = ev.rawX
                    touchY = ev.rawY
                    moved = false
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = (ev.rawX - touchX).toInt()
                    val dy = (ev.rawY - touchY).toInt()
                    if (abs(dx) > 8 || abs(dy) > 8) moved = true
                    params.x = downX + dx
                    params.y = downY + dy
                    posX = params.x
                    posY = params.y
                    safeUpdateView()
                    true
                }
                MotionEvent.ACTION_UP -> {
                    if (!moved) {
                        speak("Ji sun raha hai")
                        openJiApp()
                    }
                    true
                }
                else -> false
            }
        }
    }

    fun speak(text: String) {
        if (text.isBlank()) return
        mainHandler.post {
            mascotView.setSpeaking(true)
            if (ttsReady) {
                tts?.speak(text, TextToSpeech.QUEUE_FLUSH, null, "ji_line")
            }
            mainHandler.postDelayed({ mascotView.setSpeaking(false) }, 1600L)
        }
    }

    private fun showGestureFeedback(mode: String, durationMs: Long = 500L) {
        gestureMode = mode
        mascotView.setMoving(true)
        mascotView.invalidate()
        mainHandler.postDelayed({
            gestureMode = "idle"
            mascotView.setMoving(false)
            mascotView.invalidate()
        }, durationMs)
    }

    fun glideAndTap(targetX: Int, targetY: Int, speakText: String = "", onDone: ((Boolean) -> Unit)? = null) {
        mainHandler.post {
            if (speakText.isNotBlank()) speak(speakText)
            val half = params.width / 2
            val metrics = resources.displayMetrics
            val destX = (targetX - half).coerceIn(0, (metrics.widthPixels - params.width).coerceAtLeast(0))
            val destY = (targetY - half).coerceIn(0, (metrics.heightPixels - params.height).coerceAtLeast(0))

            val startX = params.x
            val startY = params.y
            activeAnimator?.cancel()
            mascotView.setMoving(true)

            val anim = ValueAnimator.ofFloat(0f, 1f).apply {
                duration = 280L
                interpolator = AccelerateDecelerateInterpolator()
                addUpdateListener { va ->
                    val f = va.animatedValue as Float
                    params.x = (startX + (destX - startX) * f).toInt()
                    params.y = (startY + (destY - startY) * f).toInt()
                    posX = params.x
                    posY = params.y
                    safeUpdateView()
                }
            }
            activeAnimator = anim
            anim.start()

            mainHandler.postDelayed({
                mascotView.setMoving(false)
                val svc = JiAccessibilityService.instance
                val ok = if (svc != null) {
                    params.flags = params.flags or WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE
                    safeUpdateView()
                    showGestureFeedback("tap", 450L)
                    val tapped = svc.tapAt(targetX.toFloat(), targetY.toFloat())
                    mainHandler.postDelayed({
                        params.flags = params.flags and WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE.inv()
                        safeUpdateView()
                    }, 150L)
                    tapped
                } else false
                onDone?.invoke(ok)
            }, 310L)
        }
    }

    fun glideAndSwipe(direction: String, speakText: String = "", onDone: ((Boolean) -> Unit)? = null) {
        mainHandler.post {
            if (speakText.isNotBlank()) speak(speakText)
            val metrics = resources.displayMetrics
            val w = metrics.widthPixels.toFloat()
            val h = metrics.heightPixels.toFloat()
            val cx = w * 0.5f
            val (x1, y1, x2, y2) = when (direction.lowercase()) {
                "down" -> listOf(cx, h * 0.28f, cx, h * 0.72f)
                "left" -> listOf(w * 0.82f, h * 0.5f, w * 0.18f, h * 0.5f)
                "right" -> listOf(w * 0.18f, h * 0.5f, w * 0.82f, h * 0.5f)
                else -> listOf(cx, h * 0.72f, cx, h * 0.28f)
            }

            val half = params.width / 2
            val startX = (x1.toInt() - half).coerceIn(0, (metrics.widthPixels - params.width).coerceAtLeast(0))
            val startY = (y1.toInt() - half).coerceIn(0, (metrics.heightPixels - params.height).coerceAtLeast(0))
            val endX = (x2.toInt() - half).coerceIn(0, (metrics.widthPixels - params.width).coerceAtLeast(0))
            val endY = (y2.toInt() - half).coerceIn(0, (metrics.heightPixels - params.height).coerceAtLeast(0))

            params.x = startX
            params.y = startY
            posX = startX
            posY = startY
            safeUpdateView()
            showGestureFeedback("swipe_$direction", 580L)

            val anim = ValueAnimator.ofFloat(0f, 1f).apply {
                duration = 340L
                interpolator = AccelerateDecelerateInterpolator()
                addUpdateListener { va ->
                    val f = va.animatedValue as Float
                    params.x = (startX + (endX - startX) * f).toInt()
                    params.y = (startY + (endY - startY) * f).toInt()
                    posX = params.x
                    posY = params.y
                    safeUpdateView()
                }
            }
            activeAnimator?.cancel()
            activeAnimator = anim
            anim.start()

            mainHandler.postDelayed({
                val svc = JiAccessibilityService.instance
                val ok = if (svc != null) {
                    params.flags = params.flags or WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE
                    safeUpdateView()
                    val swiped = svc.swipe(x1, y1, x2, y2, 340L)
                    mainHandler.postDelayed({
                        params.flags = params.flags and WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE.inv()
                        safeUpdateView()
                    }, 180L)
                    swiped
                } else false
                onDone?.invoke(ok)
            }, 350L)
        }
    }

    private fun openJiApp() {
        try {
            val intent = packageManager.getLaunchIntentForPackage(packageName)?.apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            }
            if (intent != null) startActivity(intent)
        } catch (_: Exception) {}
    }

    private fun safeUpdateView() {
        try {
            wm.updateViewLayout(mascotView, params)
        } catch (_: Exception) {}
    }

    private fun startForegroundCompact(text: String) {
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, "ji_mascot_channel")
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val n = builder
            .setContentTitle("Ji Living Mascot")
            .setContentText(text)
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setOngoing(true)
            .build()
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(1002, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
            } else {
                startForeground(1002, n)
            }
        } catch (_: Exception) {}
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val ch = NotificationChannel(
                "ji_mascot_channel",
                "Ji Living Mascot Overlay",
                NotificationManager.IMPORTANCE_LOW
            )
            getSystemService(NotificationManager::class.java)?.createNotificationChannel(ch)
        }
    }

    override fun onDestroy() {
        activeAnimator?.cancel()
        instance = null
        try { wm.removeView(mascotView) } catch (_: Exception) {}
        try { tts?.stop(); tts?.shutdown() } catch (_: Exception) {}
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun dp(v: Int): Int = (v * resources.displayMetrics.density).toInt()

    private inner class LivingMascotView(ctx: Context) : View(ctx) {
        private var phase = 0f
        private var speaking = false
        private var moving = false

        private val auraRed = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.parseColor("#55FF1E56")
            style = Paint.Style.STROKE
            strokeWidth = dp(6).toFloat()
        }
        private val auraBlue = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.parseColor("#6600D4FF")
            style = Paint.Style.STROKE
            strokeWidth = dp(4).toFloat()
        }
        private val bodyBg = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.parseColor("#E6060A17")
            style = Paint.Style.FILL
        }
        private val irisPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.parseColor("#1D8CFF")
            style = Paint.Style.FILL
        }
        private val pupilPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.parseColor("#040814")
            style = Paint.Style.FILL
        }
        private val glintPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.parseColor("#F5FFFFFF")
            style = Paint.Style.FILL
        }
        private val mouthPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.parseColor("#FF2A6D")
            style = Paint.Style.STROKE
            strokeWidth = dp(3).toFloat()
            strokeCap = Paint.Cap.ROUND
        }
        private val trailPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.parseColor("#CC00D4FF")
            style = Paint.Style.STROKE
            strokeWidth = dp(3).toFloat()
            strokeCap = Paint.Cap.ROUND
        }

        private val ticker = object : Runnable {
            override fun run() {
                phase += if (speaking || moving) 0.26f else 0.08f
                invalidate()
                mainHandler.postDelayed(this, 33L)
            }
        }

        init {
            mainHandler.post(ticker)
        }

        fun setSpeaking(v: Boolean) { speaking = v; invalidate() }
        fun setMoving(v: Boolean) { moving = v; invalidate() }

        override fun onDraw(canvas: Canvas) {
            super.onDraw(canvas)
            val cx = width / 2f
            val cy = height / 2f
            val r = (minOf(width, height) / 2f) - dp(7)

            for (i in 0 until 4) {
                val angle = phase * 0.6f + i * 1.57f
                val sx = cx + cos(angle) * (r * 0.65f)
                val sy = cy + sin(angle) * (r * 0.65f)
                val sp = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    color = if (i % 2 == 0) Color.parseColor("#26FF1E56") else Color.parseColor("#2600D4FF")
                    style = Paint.Style.FILL
                }
                canvas.drawCircle(sx, sy, dp(10).toFloat(), sp)
            }

            val pulse = sin(phase) * dp(2.5f)
            canvas.drawCircle(cx, cy, r + dp(2) + pulse, auraRed)
            canvas.drawCircle(cx, cy, r - pulse * 0.5f, auraBlue)
            canvas.drawCircle(cx, cy, r, bodyBg)

            if (gestureMode == "tap") {
                val tapRing = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    color = Color.parseColor("#CCFF1E56")
                    style = Paint.Style.STROKE
                    strokeWidth = dp(3).toFloat()
                }
                canvas.drawCircle(cx, cy, r * 0.78f + abs(sin(phase * 2f)) * dp(6), tapRing)
            } else if (gestureMode.startsWith("swipe_")) {
                when (gestureMode) {
                    "swipe_down" -> canvas.drawLine(cx, cy - r * 0.55f, cx, cy + r * 0.72f, trailPaint)
                    "swipe_left" -> canvas.drawLine(cx + r * 0.65f, cy, cx - r * 0.65f, cy, trailPaint)
                    "swipe_right" -> canvas.drawLine(cx - r * 0.65f, cy, cx + r * 0.65f, cy, trailPaint)
                    else -> canvas.drawLine(cx, cy + r * 0.72f, cx, cy - r * 0.55f, trailPaint)
                }
            }

            val blink = sin(phase * 0.35f) > 0.97f
            val eyeH = if (blink) dp(2).toFloat() else dp(13).toFloat()
            val eyeW = dp(10).toFloat()
            val lx = cx - dp(15)
            val rx = cx + dp(15)
            val ey = cy - dp(6)

            canvas.drawOval(RectF(lx - eyeW, ey - eyeH / 2, lx + eyeW, ey + eyeH / 2), irisPaint)
            canvas.drawOval(RectF(rx - eyeW, ey - eyeH / 2, rx + eyeW, ey + eyeH / 2), irisPaint)
            if (!blink) {
                canvas.drawCircle(lx, ey + dp(1), dp(4.2f), pupilPaint)
                canvas.drawCircle(rx, ey + dp(1), dp(4.2f), pupilPaint)
                canvas.drawCircle(lx - dp(3.5f), ey - dp(3.5f), dp(2.4f), glintPaint)
                canvas.drawCircle(rx - dp(3.5f), ey - dp(3.5f), dp(2.4f), glintPaint)
            }

            val mouthOpen = if (speaking) (dp(5) + abs(sin(phase * 2.8f)) * dp(11)) else dp(6).toFloat()
            val mouthRect = RectF(cx - dp(12), cy + dp(7), cx + dp(12), cy + dp(7) + mouthOpen)
            if (speaking) {
                mouthPaint.style = Paint.Style.FILL_AND_STROKE
                mouthPaint.color = Color.parseColor("#FF2A6D")
                canvas.drawOval(mouthRect, mouthPaint)
                mouthPaint.style = Paint.Style.STROKE
            } else {
                mouthPaint.color = Color.parseColor("#FF4D8D")
                canvas.drawArc(mouthRect, 12f, 156f, false, mouthPaint)
            }
        }

        override fun onDetachedFromWindow() {
            mainHandler.removeCallbacks(ticker)
            super.onDetachedFromWindow()
        }
    }
}
