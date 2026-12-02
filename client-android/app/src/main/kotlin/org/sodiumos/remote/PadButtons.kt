// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
package org.sodiumos.remote

import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.Typeface
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.View
import kotlin.math.hypot

/**
 * The A, B, X and Y buttons of the joystick's virtual pad (Controller mode), in the bottom-right corner where the
 * right thumb rests, laid out as on an Xbox controller: A at the bottom, B right, X left, Y at the top. The iOS
 * app's PadButtonsView, the same behaviour.
 *
 * - **Fingers:** each finger holds the button under it, so A and B together take two fingers, and a finger slid
 *   from one button to the next lets go of the first, as on mobile games' buttons. A press ticks.
 * - **Touches between them:** this view is only as big as the four buttons; a finger landing on none of them goes
 *   on to the trackpad or touch below, so the right thumb can still aim around them.
 *
 * The buttons are sent with the stick, as one pad ([Joystick.setButtons]).
 */
class PadButtons(context: Context, private val joystick: Joystick) : View(context) {
    private val kit = Kit(context)

    /** The four buttons: label, `PadState` bit, and where each sits round the centre (x, y in button offsets). */
    private data class Button(val label: String, val bit: UShort, val dx: Float, val dy: Float)

    private val buttons = listOf(
        Button("A", 0x1000u, 0f, 1f),
        Button("B", 0x2000u, 1f, 0f),
        Button("X", 0x4000u, -1f, 0f),
        Button("Y", 0x8000u, 0f, -1f),
    )

    /** A button's radius, view pixels: 24 to 34 dp, from the screen's short side. */
    private var r = kit.dpf(28)
    /** From the centre of the four to each button's centre. */
    private val offset get() = r * 1.7f
    /** The finger on each button, by pointer id. */
    private val fingers = mutableMapOf<Int, Button>()
    private var held: UShort = 0u

    private val fill = Paint(Paint.ANTI_ALIAS_FLAG)
    private val stroke = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
    private val label = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        textAlign = Paint.Align.CENTER
        typeface = Typeface.create(Typeface.DEFAULT, 600, false)
    }

    init {
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
    }

    /**
     * Where the four buttons go inside [area] (the screen less the cutout and the keyboard): the bottom right, as far
     * in from the edges as the stick is from its corner. The activity sizes this view to it.
     */
    fun zone(area: Rect, shortSide: Int): Rect {
        r = (shortSide * 0.07f).coerceIn(kit.dpf(24), kit.dpf(34))
        val size = ((offset + r * HIT) * 2).toInt()
        val margin = kit.dp(28) - ((HIT - 1) * r).toInt()
        val right = area.right - margin
        val bottom = area.bottom - margin
        invalidate()
        return Rect(maxOf(area.left, right - size), maxOf(area.top, bottom - size), right, bottom)
    }

    override fun onTouchEvent(e: MotionEvent): Boolean {
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN, MotionEvent.ACTION_POINTER_DOWN -> {
                val i = e.actionIndex
                val b = hit(e.getX(i), e.getY(i))
                // Between the buttons: not this view's, the touch layer below takes it.
                if (b == null) return e.actionMasked != MotionEvent.ACTION_DOWN
                if (e.actionMasked == MotionEvent.ACTION_DOWN) requestUnbufferedDispatch(e)
                fingers[e.getPointerId(i)] = b
            }
            // A finger slid onto another button holds that one instead; slid off them all, it holds none.
            MotionEvent.ACTION_MOVE -> for (i in 0 until e.pointerCount) {
                val b = hit(e.getX(i), e.getY(i))
                if (b == null) fingers.remove(e.getPointerId(i)) else fingers[e.getPointerId(i)] = b
            }
            MotionEvent.ACTION_POINTER_UP -> fingers.remove(e.getPointerId(e.actionIndex))
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> fingers.clear()
        }
        update()
        return true
    }

    /** The button under a finger: within a little more than its radius, so a thumb's edge still counts. */
    private fun hit(x: Float, y: Float): Button? {
        val cx = width / 2f
        val cy = height / 2f
        return buttons.firstOrNull { hypot(x - (cx + it.dx * offset), y - (cy + it.dy * offset)) <= r * HIT }
    }

    /** Sends the buttons held when they changed, ticking for each new press. */
    private fun update() {
        var bits = 0
        for (b in fingers.values) bits = bits or b.bit.toInt()
        val now = bits.toUShort()
        if (now == held) return
        if ((now.toInt() and held.toInt().inv()) != 0) performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
        held = now
        joystick.setButtons(now)
        invalidate()
    }

    /** Lets go of every button (hidden, the session ended or the app went away). */
    fun release() {
        fingers.clear()
        update()
    }

    override fun onVisibilityChanged(changedView: View, visibility: Int) {
        super.onVisibilityChanged(changedView, visibility)
        if (visibility != VISIBLE && fingers.isNotEmpty()) release()
    }

    override fun onDraw(canvas: Canvas) {
        val cx = width / 2f
        val cy = height / 2f
        label.textSize = r * 0.62f
        for (b in buttons) {
            val x = cx + b.dx * offset
            val y = cy + b.dy * offset
            val on = (held.toInt() and b.bit.toInt()) != 0
            // Dimmed at rest, like the stick, so the picture shows through; the accent while pressed.
            if (on) {
                fill.color = kit.color(R.color.accent)
                fill.alpha = 230
            } else {
                fill.color = kit.color(R.color.hud_glass)
                fill.alpha = (fill.alpha * 0.55f).toInt()
            }
            canvas.drawCircle(x, y, r, fill)
            stroke.color = kit.color(R.color.glass_border)
            stroke.strokeWidth = kit.dpf(1)
            stroke.alpha = (stroke.alpha * if (on) 1f else 0.55f).toInt()
            canvas.drawCircle(x, y, r, stroke)
            label.color = kit.color(if (on) R.color.accent_ink else R.color.text3)
            label.alpha = if (on) 255 else 170
            canvas.drawText(b.label, x, y - (label.descent() + label.ascent()) / 2, label)
        }
    }

    private companion object {
        /** A finger counts on a button within this many radii of its centre. */
        const val HIT = 1.2f
    }
}
