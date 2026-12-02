// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
package org.sodiumos.remote

import android.app.Activity
import android.app.Dialog
import android.graphics.drawable.GradientDrawable
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView

/**
 * The Mac's sheets (pairing, server, a confirmation) on a phone: a panel that rises from the bottom edge, or a
 * centred one on a tablet, over the dimmed list. It keeps clear of the system bars, the cutout and the on-screen
 * keyboard, and scrolls when the screen is short (a phone on its side).
 */
open class Sheet(protected val activity: Activity) : Dialog(activity, R.style.Theme_Sodium_Sheet) {
    protected val kit = Kit(activity)
    private val outside = FrameLayout(activity)
    private val scroll = ScrollView(activity)
    /** What the sheet shows; subclasses fill it and may empty it to change stage. */
    protected val body = LinearLayout(activity).apply { orientation = LinearLayout.VERTICAL }
    /** A sheet that can't be closed by a tap outside or Back, while something is under way. */
    var locked = false
        set(v) {
            field = v
            setCancelable(!v)
        }

    init {
        val wide = activity.resources.configuration.screenWidthDp >= 600
        window?.edgeToEdge()
        window?.setLayout(WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.MATCH_PARENT)
        body.setPadding(kit.dp(20), kit.dp(24), kit.dp(20), kit.dp(16))
        scroll.isFillViewport = false
        scroll.addView(body, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        scroll.background = GradientDrawable().apply {
            setColor(kit.color(R.color.dialog_bg))
            setStroke(kit.dp(1), kit.color(R.color.glass_border))
            val r = kit.dpf(20)
            cornerRadii = if (wide) floatArrayOf(r, r, r, r, r, r, r, r) else floatArrayOf(r, r, r, r, 0f, 0f, 0f, 0f)
        }
        scroll.elevation = kit.dpf(12)
        // The panel takes its own taps; a tap round it closes the sheet.
        scroll.isClickable = true
        val width = if (wide) kit.dp(480) else ViewGroup.LayoutParams.MATCH_PARENT
        outside.addView(scroll, FrameLayout.LayoutParams(width, ViewGroup.LayoutParams.WRAP_CONTENT,
            if (wide) Gravity.CENTER else Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL))
        outside.setOnClickListener { if (!locked) cancel() }
        outside.onInsets { i ->
            val s = i.safe
            val bottom = maxOf(s.bottom, i.ime)
            if (wide) {
                outside.setPadding(s.left + kit.dp(24), s.top + kit.dp(24), s.right + kit.dp(24), bottom + kit.dp(24))
                body.setPadding(kit.dp(24), kit.dp(24), kit.dp(24), kit.dp(20))
            } else {
                // The panel runs to the bottom edge; its content stays above the navigation bar or the keyboard.
                outside.setPadding(s.left, s.top + kit.dp(24), s.right, if (i.ime > 0) i.ime else 0)
                body.setPadding(kit.dp(20), kit.dp(24), kit.dp(20), kit.dp(16) + if (i.ime > 0) 0 else s.bottom)
            }
        }
        setContentView(outside)
        setCanceledOnTouchOutside(false)
    }

    /** The sheet's title, as the Mac's sheets have it. */
    protected fun title(s: CharSequence): View = kit.text(s, Kit.Type.Title).apply { isAccessibilityHeading = true }

    protected fun gap(dp: Int): View = View(context).apply { layoutParams = LinearLayout.LayoutParams(1, kit.dp(dp)) }

    protected fun add(v: View, top: Int = 0) {
        body.addView(v, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
            .apply { topMargin = kit.dp(top) })
    }
}

/** The Mac's confirm dialog as a short sheet: the question, what it does, Cancel and the red button. */
class ConfirmSheet(activity: Activity, heading: String, message: String, confirm: String, action: () -> Unit) : Sheet(activity) {
    init {
        add(title(heading))
        add(kit.text(message, Kit.Type.Sub, R.color.text2), top = 6)
        add(kit.buttonRow(
            kit.button(activity.getString(R.string.cancel), Kit.Kind.Secondary) { dismiss() },
            kit.button(confirm, Kit.Kind.DangerSolid) { dismiss(); action() },
        ), top = 22)
    }
}
