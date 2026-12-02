// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
package org.sodiumos.remote

import android.app.Activity
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.LayerDrawable
import android.view.Gravity
import android.view.View
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.LinearLayout
import android.widget.RadioButton
import android.widget.TextView

/**
 * The first launch, before anything else (the Mac's language step): which language to use, with the device's own
 * chosen, each language in its own words. Continue with another one switches the app to it at once; the device's
 * own is kept as System language, so the app goes on following the device.
 */
class LanguageSheet(activity: Activity, private val done: () -> Unit) : Sheet(activity) {
    private val system = Language.system(activity)
    private var chosen = system
    private val choices = LinearLayout(activity).apply { orientation = LinearLayout.VERTICAL }

    init {
        // Asked once: no way round it but Continue.
        locked = true
        body.addView(kit.appTile(56), LinearLayout.LayoutParams(kit.dp(56), kit.dp(56)).apply { gravity = Gravity.CENTER_HORIZONTAL })
        add(title(context.getString(R.string.choose_language)).also { (it as TextView).gravity = Gravity.CENTER }, top = 10)
        add(kit.text(context.getString(R.string.change_later), Kit.Type.Sub, R.color.text2).apply { gravity = Gravity.CENTER }, top = 6)
        add(choices, top = 18)
        fill()
        add(kit.buttonRow(kit.button(context.getString(R.string.continue_), Kit.Kind.Primary) { finish() }), top = 18)
    }

    /** The ten as tiles: two columns where there's room, else one. */
    private fun fill() {
        choices.removeAllViews()
        val cols = if (activity.resources.configuration.screenWidthDp >= 520) 2 else 1
        Language.codes.chunked(cols).forEachIndexed { i, line ->
            choices.addView(LinearLayout(context).apply {
                orientation = LinearLayout.HORIZONTAL
                line.forEachIndexed { j, code ->
                    addView(languageChoice(kit, Language.endonym(code), code == chosen, tile = true) {
                        chosen = code
                        fill()
                    }, LinearLayout.LayoutParams(0, -2, 1f).apply { if (j > 0) marginStart = kit.dp(8) })
                }
                // A last odd one keeps its column's width.
                if (line.size < cols) addView(View(context), LinearLayout.LayoutParams(0, 1, 1f).apply { marginStart = kit.dp(8) })
            }, LinearLayout.LayoutParams(-1, -2).apply { if (i > 0) topMargin = kit.dp(8) })
        }
    }

    private fun finish() {
        val code = if (chosen == system) Language.SYSTEM else chosen
        App.of(activity).prefs.languageAsked = true
        dismiss()
        // Another language recreates the screen in it; the device's own needs nothing.
        if (code != Language.SYSTEM) Language.set(activity, code) else done()
    }
}

/**
 * One language to choose: a radio dot and its name. A tile on the first launch (the Mac's LanguageTile), or a row
 * in a group in Settings › Language.
 */
fun languageChoice(kit: Kit, name: CharSequence, on: Boolean, tile: Boolean, onClick: () -> Unit): View =
    LinearLayout(kit.c).apply {
        orientation = LinearLayout.HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        minimumHeight = kit.dp(if (tile) 48 else 52)
        setPadding(kit.dp(14), kit.dp(10), kit.dp(14), kit.dp(10))
        background = if (tile) {
            kit.pressable(kit.round(if (on) R.color.accent_soft else R.color.raised2, 10, if (on) R.color.accent_ink else R.color.hair2), 10)
        } else {
            kit.pressable(null, 12)
        }
        addView(View(context).apply { background = radioDot(kit, on) }, LinearLayout.LayoutParams(kit.dp(18), kit.dp(18)))
        addView(kit.text(name, Kit.Type.Body, lines = 1).apply {
            if (on) typeface = Typeface.create(Typeface.DEFAULT, 500, false)
        }, LinearLayout.LayoutParams(0, -2, 1f).apply { marginStart = kit.dp(12) })
        isClickable = true
        isFocusable = true
        setOnClickListener { onClick() }
        // Read as a radio button, chosen or not.
        accessibilityDelegate = object : View.AccessibilityDelegate() {
            override fun onInitializeAccessibilityNodeInfo(host: View, info: AccessibilityNodeInfo) {
                super.onInitializeAccessibilityNodeInfo(host, info)
                info.className = RadioButton::class.java.name
                info.isCheckable = true
                info.isChecked = on
            }
        }
    }

/** The Mac's SettingsRadioDot: a ring, or the accent filled with a dot when chosen. */
private fun radioDot(kit: Kit, on: Boolean): LayerDrawable {
    val ring = GradientDrawable().apply {
        shape = GradientDrawable.OVAL
        if (on) setColor(kit.color(R.color.accent_ink)) else setStroke(kit.dp(1.5), kit.color(R.color.text3))
    }
    if (!on) return LayerDrawable(arrayOf(ring))
    val dot = GradientDrawable().apply {
        shape = GradientDrawable.OVAL
        setColor(kit.color(R.color.dialog_bg))
    }
    return LayerDrawable(arrayOf(ring, dot)).apply { setLayerInset(1, kit.dp(6), kit.dp(6), kit.dp(6), kit.dp(6)) }
}
