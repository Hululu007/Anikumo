package com.anikumo.app

import android.app.Service
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.IBinder
import android.provider.Settings
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.ViewConfiguration
import android.view.WindowManager
import android.widget.TextView
import kotlin.math.abs

/**
 * Batch 298 (#8): floating subtitle window. A started
 * service owns one overlay TextView
 * (TYPE_APPLICATION_OVERLAY) showing the current
 * subtitle line over other apps. Drag to move,
 * double-tap to close. Started from the foreground
 * player while the draw-over-apps grant is held; text
 * updates arrive as start intents so no binder is
 * needed.
 */
class SubtitleOverlayService : Service() {
    private var windowManager: WindowManager? = null
    private var textView: TextView? = null
    private var params: WindowManager.LayoutParams? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_HIDE -> {
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_UPDATE -> {
                textView?.text = intent.getStringExtra(EXTRA_TEXT) ?: ""
                return START_NOT_STICKY
            }
            else -> showWindow(intent?.getStringExtra(EXTRA_TEXT) ?: "")
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        textView?.let { view ->
            try {
                windowManager?.removeView(view)
            } catch (_: Exception) {
                // Already detached (grant revoked mid-flight).
            }
        }
        textView = null
        if (instance === this) instance = null
        super.onDestroy()
    }

    private fun showWindow(text: String) {
        if (textView != null) {
            textView?.text = text
            return
        }
        if (!canDrawOverlays(this)) {
            stopSelf()
            return
        }
        val wm = getSystemService(WINDOW_SERVICE) as WindowManager
        windowManager = wm
        val density = resources.displayMetrics.density
        val view = TextView(this).apply {
            this.text = text
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 16f)
            gravity = Gravity.CENTER
            val padH = (14 * density).toInt()
            val padV = (8 * density).toInt()
            setPadding(padH, padV, padH, padV)
            background = GradientDrawable().apply {
                cornerRadius = 12 * density
                setColor(Color.argb(178, 0, 0, 0))
            }
            maxWidth = (resources.displayMetrics.widthPixels * 0.92f).toInt()
        }
        val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        } else {
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE
        }
        val layoutParams = WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            type,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
            y = (resources.displayMetrics.heightPixels * 0.72f).toInt()
        }
        params = layoutParams
        installTouchHandling(view, wm, layoutParams)
        try {
            wm.addView(view, layoutParams)
            textView = view
            instance = this
        } catch (_: Exception) {
            // Grant revoked between check and addView.
            stopSelf()
        }
    }

    private fun installTouchHandling(
        view: TextView,
        wm: WindowManager,
        layoutParams: WindowManager.LayoutParams,
    ) {
        val touchSlop = ViewConfiguration.get(this).scaledTouchSlop
        var downRawX = 0f
        var downRawY = 0f
        var startX = 0
        var startY = 0
        var dragging = false
        var lastTapAt = 0L
        view.setOnTouchListener { _, event ->
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    downRawX = event.rawX
                    downRawY = event.rawY
                    startX = layoutParams.x
                    startY = layoutParams.y
                    dragging = false
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = event.rawX - downRawX
                    val dy = event.rawY - downRawY
                    if (!dragging && (abs(dx) > touchSlop || abs(dy) > touchSlop)) {
                        dragging = true
                    }
                    if (dragging) {
                        layoutParams.x = startX + dx.toInt()
                        layoutParams.y = startY + dy.toInt()
                        try {
                            wm.updateViewLayout(view, layoutParams)
                        } catch (_: Exception) {
                        }
                    }
                    true
                }
                MotionEvent.ACTION_UP -> {
                    if (!dragging) {
                        val now = System.currentTimeMillis()
                        if (now - lastTapAt < DOUBLE_TAP_MS) {
                            lastTapAt = 0L
                            onClosedByUser?.invoke()
                            stopSelf()
                        } else {
                            lastTapAt = now
                        }
                    }
                    true
                }
                else -> false
            }
        }
    }

    companion object {
        const val ACTION_SHOW = "com.anikumo.app.subtitle_overlay.SHOW"
        const val ACTION_UPDATE = "com.anikumo.app.subtitle_overlay.UPDATE"
        const val ACTION_HIDE = "com.anikumo.app.subtitle_overlay.HIDE"
        const val EXTRA_TEXT = "text"
        private const val DOUBLE_TAP_MS = 350L

        @Volatile
        private var instance: SubtitleOverlayService? = null

        /** Set by MainActivity to flip the Dart toggle off. */
        @Volatile
        var onClosedByUser: (() -> Unit)? = null

        fun canDrawOverlays(context: Context): Boolean =
            Build.VERSION.SDK_INT < Build.VERSION_CODES.M ||
                Settings.canDrawOverlays(context)

        fun isShowing(): Boolean = instance?.textView != null

        fun show(context: Context, text: String): Boolean {
            if (!canDrawOverlays(context)) return false
            val intent = Intent(context, SubtitleOverlayService::class.java)
                .setAction(ACTION_SHOW)
                .putExtra(EXTRA_TEXT, text)
            context.startService(intent)
            return true
        }

        fun update(context: Context, text: String) {
            if (!isShowing()) return
            val intent = Intent(context, SubtitleOverlayService::class.java)
                .setAction(ACTION_UPDATE)
                .putExtra(EXTRA_TEXT, text)
            context.startService(intent)
        }

        fun hide(context: Context) {
            val intent = Intent(context, SubtitleOverlayService::class.java)
                .setAction(ACTION_HIDE)
            try {
                context.startService(intent)
            } catch (_: Exception) {
                // Service never started; nothing to hide.
            }
            context.stopService(
                Intent(context, SubtitleOverlayService::class.java)
            )
        }
    }
}
