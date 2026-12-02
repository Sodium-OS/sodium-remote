// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
package org.sodiumos.remote

import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Typeface
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.View
import org.sodiumos.remote.core.InputEvent
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.hypot
import kotlin.math.roundToInt

/**
 * The on-screen joystick for games (the iOS app's JoystickView, the same behaviour): a stick in the bottom corner that
 * holds the computer's movement keys, WASD or the arrows, as a keyboard would.
 *
 * - **Floating:** this view is the zone the stick may start in (the bottom-left of the screen). A thumb landing
 *   anywhere in it puts the stick under the thumb, as in mobile MOBAs, so the thumb never has to find the stick; on
 *   release it goes back to its place, dimmed.
 * - **Eight directions:** the angle picks one of eight 45° sectors, so diagonals hold two keys (W and D). A sector
 *   changes only once the thumb is 8° past its edge, and the dead zone is wider to leave than to enter, so a thumb
 *   resting on a boundary doesn't make the keys flicker.
 * - **Keys, not a gamepad:** the protocol has no gamepad event yet, so a stick can only hold keys; most PC games walk
 *   with WASD. The stick sends only key downs and ups for the keys it changes, as HID usages (positions, so WASD is
 *   the same keys on an AZERTY computer).
 *
 * It sits above the touch layer, sized to its zone: a second finger outside the zone goes to the trackpad or touch
 * as usual, so the right thumb can aim while the left one walks.
 */
class Joystick(context: Context, private val send: (InputEvent) -> Unit) : View(context) {
    /** What the stick holds: up, left, down, right, as HID usages (keyboard page). */
    enum class Keys(val pref: String, val up: UShort, val left: UShort, val down: UShort, val right: UShort, val labels: List<String>) {
        Wasd("wasd", 0x1Au, 0x04u, 0x16u, 0x07u, listOf("W", "A", "S", "D")),
        Arrows("arrows", 0x52u, 0x50u, 0x51u, 0x4Fu, listOf("↑", "←", "↓", "→")),
    }

    private val kit = Kit(context)

    var keys = Keys.Wasd
        set(v) {
            if (field == v) return
            release()
            field = v
            invalidate()
        }

    /** Stick radius, view pixels: about a sixth of the screen's short side, 52 to 76 dp. */
    private var radius = kit.dpf(64)
    /** Where the stick rests, in this view. */
    private var homeX = 0f
    private var homeY = 0f
    private var cx = 0f
    private var cy = 0f
    private var knobX = 0f
    private var knobY = 0f
    private var pointer = -1
    /** The sector held (0 = right, counter-clockwise in 45° steps), or -1 in the dead zone. */
    private var sector = -1
    private val held = mutableSetOf<UShort>()

    private val fill = Paint(Paint.ANTI_ALIAS_FLAG)
    private val stroke = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
    private val label = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        textAlign = Paint.Align.CENTER
        typeface = Typeface.create(Typeface.DEFAULT, 600, false)
    }
    private val arc = RectF()

    init {
        contentDescription = context.getString(R.string.joystick)
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
    }

    /** The stick's size and resting place from the screen's short side (the activity sizes this view to the zone). */
    fun place(shortSide: Int) {
        radius = (shortSide * 0.16f).coerceIn(kit.dpf(52), kit.dpf(76))
        rest(height)
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) = rest(h)

    /** The resting place: clear of the screen's edges, where the system's own swipes start. */
    private fun rest(h: Int) {
        val margin = kit.dpf(28)
        homeX = margin + radius
        homeY = h - margin - radius
        if (pointer < 0) {
            cx = homeX; cy = homeY; knobX = homeX; knobY = homeY
        }
        invalidate()
    }

    override fun onTouchEvent(e: MotionEvent): Boolean {
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                pointer = e.getPointerId(0)
                // Each move as it happens, not batched to the next frame.
                requestUnbufferedDispatch(e)
                // Under the thumb, kept whole inside the zone.
                cx = e.x.coerceIn(radius, maxOf(radius, width - radius))
                cy = e.y.coerceIn(radius, maxOf(radius, height - radius))
                move(e.x, e.y)
            }
            MotionEvent.ACTION_MOVE -> {
                val i = e.findPointerIndex(pointer)
                if (i >= 0) move(e.getX(i), e.getY(i))
            }
            MotionEvent.ACTION_POINTER_UP -> if (e.getPointerId(e.actionIndex) == pointer) release()
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> release()
        }
        // Other fingers that land in the zone while the stick is held are ignored, not sent as clicks.
        return true
    }

    private fun move(x: Float, y: Float) {
        var dx = x - cx
        var dy = y - cy
        val d = hypot(dx, dy)
        if (d > radius) {
            dx *= radius / d
            dy *= radius / d
        }
        knobX = cx + dx
        knobY = cy + dy
        val m = d / radius
        val s = when {
            m < DEAD_OUT -> -1
            m < DEAD_IN && sector < 0 -> -1
            else -> sectorFor(Math.toDegrees(atan2(-dy.toDouble(), dx.toDouble())))
        }
        if (s != sector) {
            sector = s
            hold(keysFor(s))
            if (s >= 0) performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK)
        }
        invalidate()
    }

    /** The sector for an angle (degrees, counter-clockwise from right), staying in the current one near its edges. */
    private fun sectorFor(deg: Double): Int {
        val a = (deg + 360) % 360
        if (sector >= 0) {
            var off = abs(a - sector * 45.0) % 360
            if (off > 180) off = 360 - off
            if (off <= 22.5 + HYSTERESIS) return sector
        }
        return ((a / 45.0).roundToInt()) % 8
    }

    private fun keysFor(s: Int): Set<UShort> = when (s) {
        0 -> setOf(keys.right)
        1 -> setOf(keys.up, keys.right)
        2 -> setOf(keys.up)
        3 -> setOf(keys.up, keys.left)
        4 -> setOf(keys.left)
        5 -> setOf(keys.down, keys.left)
        6 -> setOf(keys.down)
        7 -> setOf(keys.down, keys.right)
        else -> emptySet()
    }

    /** Ups first, then downs: a turn from W+D to W lets go of D without a moment of W alone missing. */
    private fun hold(want: Set<UShort>) {
        for (k in held - want) send(InputEvent.Key(k, false))
        for (k in want - held) send(InputEvent.Key(k, true))
        held.clear()
        held.addAll(want)
    }

    /** Lets go of every key the stick holds and puts it back in its place (thumb up, hidden, or the app away). */
    fun release() {
        pointer = -1
        sector = -1
        hold(emptySet())
        cx = homeX; cy = homeY; knobX = homeX; knobY = homeY
        invalidate()
    }

    override fun onVisibilityChanged(changedView: View, visibility: Int) {
        super.onVisibilityChanged(changedView, visibility)
        if (visibility != VISIBLE && (held.isNotEmpty() || pointer >= 0)) release()
    }

    override fun onDraw(canvas: Canvas) {
        val active = pointer >= 0
        // Dimmed at rest, so it doesn't hide much of the picture; clear while it's in use.
        val a = if (active) 1f else 0.55f
        val r = radius

        fill.color = kit.color(R.color.hud_glass)
        fill.alpha = (fill.alpha * a).toInt()
        canvas.drawCircle(cx, cy, r, fill)
        stroke.color = kit.color(R.color.glass_border)
        stroke.strokeWidth = kit.dpf(1)
        stroke.alpha = (stroke.alpha * a).toInt()
        canvas.drawCircle(cx, cy, r, stroke)

        // The direction held: a band on the rim, 45° wide.
        if (sector >= 0) {
            stroke.color = kit.color(R.color.accent)
            stroke.strokeWidth = kit.dpf(4)
            stroke.strokeCap = Paint.Cap.ROUND
            val inset = kit.dpf(3)
            arc.set(cx - r + inset, cy - r + inset, cx + r - inset, cy + r - inset)
            // Canvas angles run clockwise from the right.
            canvas.drawArc(arc, -(sector * 45f) - 18f, 36f, false, stroke)
            stroke.strokeCap = Paint.Cap.BUTT
        }

        // The four keys round the rim, the held ones in the accent.
        label.textSize = kit.dpf(13)
        val lr = r * 0.68f
        val pos = listOf(0f to -lr, -lr to 0f, 0f to lr, lr to 0f) // up, left, down, right
        val codes = listOf(keys.up, keys.left, keys.down, keys.right)
        for (i in 0 until 4) {
            label.color = kit.color(if (codes[i] in held) R.color.accent_ink else R.color.text3)
            label.alpha = (255 * a).toInt()
            val (x, y) = pos[i]
            canvas.drawText(keys.labels[i], cx + x, cy + y - (label.descent() + label.ascent()) / 2, label)
        }

        // The knob.
        val kr = r * 0.42f
        if (active) {
            fill.color = kit.color(R.color.accent)
            fill.alpha = 230
        } else {
            fill.color = kit.color(R.color.hud_glass)
            fill.alpha = (fill.alpha * a).toInt()
        }
        canvas.drawCircle(knobX, knobY, kr, fill)
        stroke.color = kit.color(R.color.glass_border)
        stroke.strokeWidth = kit.dpf(1)
        stroke.alpha = (stroke.alpha * a).toInt()
        canvas.drawCircle(knobX, knobY, kr, stroke)
    }

    /** The zone a thumb may start the stick in, inside [area] (the screen less the cutout and the keyboard). */
    fun zone(area: Rect): Rect {
        val w = maxOf((area.width() * 0.42f).toInt(), (radius * 2 + kit.dpf(56)).toInt()).coerceAtMost(area.width())
        val h = maxOf((area.height() * 0.62f).toInt(), (radius * 2 + kit.dpf(56)).toInt()).coerceAtMost(area.height())
        return Rect(area.left, area.bottom - h, area.left + w, area.bottom)
    }

    private companion object {
        /** The dead zone, as a share of the radius: entered below DEAD_OUT, left above DEAD_IN. */
        const val DEAD_IN = 0.25f
        const val DEAD_OUT = 0.18f
        /** Degrees past a sector's edge before the next one takes over. */
        const val HYSTERESIS = 8.0
    }
}
