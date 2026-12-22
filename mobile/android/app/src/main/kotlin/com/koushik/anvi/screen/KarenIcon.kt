package com.koushik.anvi.screen

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.provider.Settings
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.WindowManager
import android.widget.LinearLayout
import android.widget.TextView
import androidx.annotation.RequiresApi
import kotlin.math.abs
import kotlin.math.hypot

/**
 * Karen's icon: a small round window on top of other apps, with "Response is ready" above it when an answer is
 * waiting. Plain Android views, so it costs little. It can be dragged anywhere, and dragging it onto the X at
 * the bottom removes it. It only reports what the user did; Dart decides what happens.
 */
@RequiresApi(26)
class KarenIcon(context: Context, private val report: (String) -> Unit) {
    private val app = context.applicationContext
    private val windows = app.getSystemService(WindowManager::class.java)
    private val dp = app.resources.displayMetrics.density
    private val places = app.getSharedPreferences("karen_icon", Context.MODE_PRIVATE)

    private var shown = false
    private val dot = Dot(app)
    private val ready = TextView(app).apply {
        text = "Response is ready"
        setTextColor(Color.WHITE)
        textSize = 13f
        setPadding(px(12), px(7), px(12), px(7))
        background = GradientDrawable().apply {
            cornerRadius = 16 * dp
            setColor(Color.parseColor("#F0122033"))
            setStroke(px(1), CYAN)
        }
        visibility = View.GONE
        setOnClickListener { report("readyTapped") }
    }
    private val column = LinearLayout(app).apply {
        orientation = LinearLayout.VERTICAL
        gravity = Gravity.START
        addView(ready, LinearLayout.LayoutParams(WRAP, WRAP).apply { bottomMargin = px(6) })
        addView(dot, LinearLayout.LayoutParams(px(SIZE), px(SIZE)))
    }
    private val place = window(WRAP, WRAP).apply {
        gravity = Gravity.BOTTOM or Gravity.START // so the message opens upwards and the icon stays put
        x = places.getInt("x", px(12))
        y = places.getInt("y", px(220))
    }
    private val bin = TextView(app).apply {
        text = "✕"
        textSize = 22f
        gravity = Gravity.CENTER
        setTextColor(Color.WHITE)
        contentDescription = "Drop here to remove Karen's icon"
        background = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setColor(Color.parseColor("#E0402028"))
        }
    }

    /** False when Android doesn't let Karen draw over other apps. */
    fun show(): Boolean {
        if (shown) return true
        if (!Settings.canDrawOverlays(app)) return false
        return try {
            windows.addView(column, place)
            shown = true
            true
        } catch (e: Exception) {
            false
        }
    }

    fun hide() {
        if (!shown) return
        shown = false
        hideBin()
        windows.removeView(column)
    }

    /** waiting | listening | thinking | speaking, and whether an answer is ready to be heard. */
    fun state(mode: String, answerReady: Boolean) {
        dot.mode = mode
        val visibility = if (answerReady) View.VISIBLE else View.GONE
        if (ready.visibility != visibility) keepIconStill { ready.visibility = visibility }
        column.contentDescription = "Karen, $mode"
    }

    /**
     * The message is wider than the icon: it grows away from the nearer edge of the screen, and the window is
     * moved so the icon stays where the user's finger expects it.
     */
    private fun keepIconStill(change: () -> Unit) {
        val unspecified = View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED)
        column.measure(unspecified, unspecified)
        val before = column.measuredWidth
        val rightSide = place.x + before / 2 > app.resources.displayMetrics.widthPixels / 2
        column.gravity = (if (rightSide) Gravity.END else Gravity.START) or Gravity.BOTTOM
        change()
        column.measure(unspecified, unspecified)
        if (rightSide) place.x = maxOf(0, place.x - (column.measuredWidth - before))
        if (shown) windows.updateViewLayout(column, place)
    }

    // --- dragging --------------------------------------------------------------------------
    private var binShown = false

    private fun showBin() {
        if (binShown) return
        binShown = true
        windows.addView(bin, window(px(BIN), px(BIN)).apply {
            gravity = Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL
            y = px(40)
            flags = flags or WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE
        })
    }

    private fun hideBin() {
        if (!binShown) return
        binShown = false
        windows.removeView(bin)
    }

    private fun overBin(): Boolean {
        val a = IntArray(2).also(dot::getLocationOnScreen)
        val b = IntArray(2).also(bin::getLocationOnScreen)
        return hypot((a[0] + dot.width / 2f) - (b[0] + bin.width / 2f), (a[1] + dot.height / 2f) - (b[1] + bin.height / 2f)) <
            px(BIN)
    }

    private inner class Drag : View.OnTouchListener {
        private val slop = ViewConfiguration.get(app).scaledTouchSlop
        private var downX = 0f
        private var downY = 0f
        private var fromX = 0
        private var fromY = 0
        private var moved = false

        @SuppressLint("ClickableViewAccessibility") // a tap is passed to performClick
        override fun onTouch(view: View, e: MotionEvent): Boolean {
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    downX = e.rawX
                    downY = e.rawY
                    fromX = place.x
                    fromY = place.y
                    moved = false
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = e.rawX - downX
                    val dy = e.rawY - downY
                    if (!moved && abs(dx) < slop && abs(dy) < slop) return true
                    moved = true
                    showBin()
                    val screen = app.resources.displayMetrics
                    place.x = (fromX + dx.toInt()).coerceIn(0, maxOf(0, screen.widthPixels - column.width))
                    place.y = (fromY - dy.toInt()).coerceIn(0, maxOf(0, screen.heightPixels - column.height))
                    if (shown) windows.updateViewLayout(column, place)
                }
                MotionEvent.ACTION_UP -> when {
                    !moved -> view.performClick()
                    overBin() -> {
                        hide()
                        report("removed")
                    }
                    else -> places.edit().putInt("x", place.x).putInt("y", place.y).apply()
                }
            }
            if (e.actionMasked == MotionEvent.ACTION_UP || e.actionMasked == MotionEvent.ACTION_CANCEL) hideBin()
            return true
        }
    }

    init {
        dot.setOnClickListener { report("tapped") }
        dot.setOnTouchListener(Drag())
        state("waiting", false)
    }

    private fun px(v: Int) = (v * dp).toInt()

    private fun window(width: Int, height: Int) = WindowManager.LayoutParams(
        width, height,
        WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
        // never takes the keyboard or the back button from the app underneath
        WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
        PixelFormat.TRANSLUCENT,
    )

    /** The round icon, in one colour for each thing Karen can be doing. Redrawn only when that changes. */
    private class Dot(context: Context) : View(context) {
        var mode = "waiting"
            set(value) {
                if (field == value) return
                field = value
                invalidate()
            }
        private val paint = Paint(Paint.ANTI_ALIAS_FLAG)

        override fun onDraw(canvas: Canvas) {
            val r = width / 2f
            paint.style = Paint.Style.FILL
            paint.color = Color.parseColor("#F00B111D")
            canvas.drawCircle(r, r, r * 0.94f, paint)
            paint.style = Paint.Style.STROKE
            paint.strokeWidth = r * if (mode == "waiting") 0.08f else 0.18f
            paint.color = when (mode) {
                "listening" -> Color.parseColor("#4CE38A")
                "thinking" -> Color.parseColor("#FFC65F")
                "speaking" -> Color.WHITE
                else -> CYAN
            }
            canvas.drawCircle(r, r, r * 0.82f, paint)
            paint.style = Paint.Style.FILL
            paint.textSize = r * 0.95f
            paint.typeface = Typeface.DEFAULT_BOLD
            paint.textAlign = Paint.Align.CENTER
            canvas.drawText("K", r, r - (paint.ascent() + paint.descent()) / 2, paint)
        }
    }

    companion object {
        private const val SIZE = 52 // dp
        private const val BIN = 64
        private const val WRAP = WindowManager.LayoutParams.WRAP_CONTENT
        private val CYAN = Color.parseColor("#5FE3FF")

        val supported get() = Build.VERSION.SDK_INT >= 26
    }
}
