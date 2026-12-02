// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
package org.sodiumos.remote

import android.view.MotionEvent
import org.sodiumos.remote.core.Axis
import org.sodiumos.remote.core.AxisSource
import org.sodiumos.remote.core.Button
import org.sodiumos.remote.core.InputEvent
import kotlin.math.hypot

/**
 * Touch on the stream view, turned into the protocol's pointer events. The protocol has no touch
 * event, so a phone is a trackpad or a pen-like pointer:
 *
 * - **Trackpad**: one finger moves the pointer (`PointerRel`), a tap clicks, tap then hold
 *   drags, two fingers scroll (`Axis` with `Finger`, so momentum feels native on the computer),
 *   a two-finger tap right-clicks.
 * - **Touch**: the finger is the pointer (`PointerAbs`) and presses where it lands; two fingers
 *   still scroll and a two-finger tap still right-clicks.
 *
 * `toStream` maps view pixels to stream pixels; the view is sized to the stream's aspect, so it's
 * a plain scale.
 */
class TouchInput(private val send: (InputEvent) -> Unit) {
    enum class Mode { Trackpad, Direct }

    var mode = Mode.Trackpad
    /** Stream pixels per view pixel. */
    var scale = 1.0

    private var downAt = 0L
    private var downX = 0f
    private var downY = 0f
    private var lastX = 0f
    private var lastY = 0f
    private var moved = false
    private var maxFingers = 0
    private var scrolling = false
    private var dragging = false
    private var lastTapUp = 0L
    private var scrollX = 0f
    private var scrollY = 0f

    fun onTouch(e: MotionEvent): Boolean {
        val n = e.pointerCount
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                downAt = e.eventTime
                downX = e.x; downY = e.y
                lastX = e.x; lastY = e.y
                moved = false
                maxFingers = 1
                scrolling = false
                when (mode) {
                    Mode.Trackpad -> if (e.eventTime - lastTapUp < DOUBLE_TAP_MS) {
                        // Tap, then hold: drag.
                        dragging = true
                        send(InputEvent.Button(Button.Left, true))
                    }
                    Mode.Direct -> {
                        abs(e.x, e.y)
                        send(InputEvent.Button(Button.Left, true))
                        dragging = true
                    }
                }
            }
            MotionEvent.ACTION_POINTER_DOWN -> {
                maxFingers = maxOf(maxFingers, n)
                if (n == 2) {
                    // A second finger turns a press into a scroll, not a drag.
                    if (dragging) {
                        send(InputEvent.Button(Button.Left, false))
                        dragging = false
                    }
                    scrollX = centroidX(e); scrollY = centroidY(e)
                }
            }
            MotionEvent.ACTION_MOVE -> {
                if (n >= 2) {
                    scroll(e)
                } else {
                    val dx = e.x - lastX
                    val dy = e.y - lastY
                    if (hypot(e.x - downX, e.y - downY) > SLOP) moved = true
                    if (moved && maxFingers == 1) {
                        when (mode) {
                            Mode.Trackpad -> send(InputEvent.PointerRel(dx * scale * SPEED, dy * scale * SPEED, dx * scale, dy * scale))
                            Mode.Direct -> abs(e.x, e.y)
                        }
                    }
                }
                lastX = e.x; lastY = e.y
            }
            MotionEvent.ACTION_POINTER_UP -> {
                if (n == 2 && scrolling) endScroll()
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                if (scrolling) endScroll()
                val tap = !moved && e.eventTime - downAt < TAP_MS && e.actionMasked == MotionEvent.ACTION_UP
                when {
                    dragging -> {
                        send(InputEvent.Button(Button.Left, false))
                        dragging = false
                    }
                    tap && maxFingers == 2 -> click(Button.Right)
                    tap && maxFingers == 1 && mode == Mode.Trackpad -> {
                        click(Button.Left)
                        lastTapUp = e.eventTime
                    }
                }
                maxFingers = 0
            }
        }
        return true
    }

    private fun abs(x: Float, y: Float) = send(InputEvent.PointerAbs(x * scale, y * scale))

    private fun click(b: Button) {
        send(InputEvent.Button(b, true))
        send(InputEvent.Button(b, false))
    }

    private fun scroll(e: MotionEvent) {
        val cx = centroidX(e)
        val cy = centroidY(e)
        val dx = (cx - scrollX) * scale
        val dy = (cy - scrollY) * scale
        scrollX = cx; scrollY = cy
        if (!scrolling && hypot(cx - downX, cy - downY) < SLOP) return
        scrolling = true
        moved = true
        // Content follows the fingers, as on a phone and a laptop's trackpad.
        val v = -dy.toDouble()
        val h = -dx.toDouble()
        if (v != 0.0 || h != 0.0) {
            send(InputEvent.Axis(AxisSource.FINGER, Axis.VERTICAL, v, 0, false, true))
            send(InputEvent.Axis(AxisSource.FINGER, Axis.HORIZONTAL, h, 0, false, false))
        }
    }

    /** The end of a finger scroll: the computer starts momentum from here. */
    private fun endScroll() {
        scrolling = false
        send(InputEvent.Axis(AxisSource.FINGER, Axis.VERTICAL, 0.0, 0, true, true))
        send(InputEvent.Axis(AxisSource.FINGER, Axis.HORIZONTAL, 0.0, 0, true, false))
    }

    private fun centroidX(e: MotionEvent) = (0 until e.pointerCount).map { e.getX(it) }.average().toFloat()
    private fun centroidY(e: MotionEvent) = (0 until e.pointerCount).map { e.getY(it) }.average().toFloat()

    /** Mouse, stylus or trackpad attached to the phone: the system's pointer, as is. */
    fun onGenericMotion(e: MotionEvent): Boolean {
        when (e.actionMasked) {
            MotionEvent.ACTION_HOVER_MOVE -> abs(e.x, e.y)
            MotionEvent.ACTION_SCROLL -> {
                val v = e.getAxisValue(MotionEvent.AXIS_VSCROLL)
                val h = e.getAxisValue(MotionEvent.AXIS_HSCROLL)
                if (v != 0f) send(InputEvent.Axis(AxisSource.WHEEL, Axis.VERTICAL, -v * 15.0, (-v * 120).toInt(), false, h != 0f))
                if (h != 0f) send(InputEvent.Axis(AxisSource.WHEEL, Axis.HORIZONTAL, h * 15.0, (h * 120).toInt(), false, false))
            }
            MotionEvent.ACTION_BUTTON_PRESS, MotionEvent.ACTION_BUTTON_RELEASE -> {
                val b = when (e.actionButton) {
                    MotionEvent.BUTTON_PRIMARY -> Button.Left
                    MotionEvent.BUTTON_SECONDARY -> Button.Right
                    MotionEvent.BUTTON_TERTIARY -> Button.Middle
                    MotionEvent.BUTTON_BACK -> Button.Back
                    MotionEvent.BUTTON_FORWARD -> Button.Forward
                    else -> return false
                }
                abs(e.x, e.y)
                send(InputEvent.Button(b, e.actionMasked == MotionEvent.ACTION_BUTTON_PRESS))
            }
            else -> return false
        }
        return true
    }

    private companion object {
        const val TAP_MS = 200L
        const val DOUBLE_TAP_MS = 250L
        /** View pixels a finger may wander and still tap. */
        const val SLOP = 12f
        /** A phone's screen is small next to the computer's: the pointer moves farther. */
        const val SPEED = 1.6
    }
}
