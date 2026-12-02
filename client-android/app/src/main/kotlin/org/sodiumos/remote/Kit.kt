// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
package org.sodiumos.remote

import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Rect
import android.graphics.Typeface
import android.graphics.drawable.Drawable
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.os.Build
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.Window
import android.view.WindowInsets
import android.widget.CompoundButton
import android.widget.FrameLayout
import android.widget.ImageButton
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView

/**
 * The Mac app's design kit (client-mac RemoteUI/Components.swift: KitButton, IconButton, StatusPill, CardIcon,
 * KitRow, KitGroup, SectionHeader) in framework views, sized for a finger: 48 dp targets, the type a size up, and
 * the Graphite Glass colours of res/values(-night)/colors.xml.
 */
class Kit(val c: Context) {
    fun dp(v: Number): Int = (v.toFloat() * c.resources.displayMetrics.density + 0.5f).toInt()
    fun dpf(v: Number): Float = v.toFloat() * c.resources.displayMetrics.density
    fun color(id: Int): Int = c.getColor(id)

    // MARK: type (the iOS app's Dynamic Type styles, at Android's sizes)

    enum class Type(val sp: Float, val weight: Int) {
        Title(20f, 600), Headline(17f, 600), Body(16f, 400), Button(16f, 600), Sub(14f, 400), Foot(13f, 400),
        Header(13f, 600), Pill(12f, 600),
    }

    fun text(s: CharSequence, type: Type = Type.Body, color: Int = R.color.text, lines: Int = 0): TextView =
        TextView(c).apply {
            text = s
            setTextSize(TypedValue.COMPLEX_UNIT_SP, type.sp)
            typeface = Typeface.create(Typeface.DEFAULT, type.weight, false)
            setTextColor(this@Kit.color(color))
            if (lines > 0) {
                maxLines = lines
                ellipsize = TextUtils.TruncateAt.END
            }
        }

    // MARK: surfaces

    fun round(fill: Int, radius: Number, stroke: Int? = null, strokeWidth: Number = 1): GradientDrawable =
        GradientDrawable().apply {
            setColor(color(fill))
            cornerRadius = dpf(radius)
            if (stroke != null) setStroke(dp(strokeWidth).coerceAtLeast(1), color(stroke))
        }

    /** A shape that darkens under a finger (there's no hover on a phone). */
    fun pressable(content: Drawable?, radius: Number): RippleDrawable {
        val mask = GradientDrawable().apply { setColor(0xFFFFFFFF.toInt()); cornerRadius = dpf(radius) }
        return RippleDrawable(ColorStateList.valueOf(color(R.color.pressed)), content, mask)
    }

    /** The Mac's raised panel: a row, a card, a group of rows. */
    fun panel(radius: Number = 14): Drawable = round(R.color.raised2, radius, R.color.hair2)

    // MARK: controls

    enum class Kind { Primary, Secondary, Ghost, Danger, DangerSolid }

    /** KitButton: 48 dp high, the kit's colours; [wide] fills its share of the row. */
    fun button(label: CharSequence, kind: Kind, icon: Int? = null, height: Int = 48, wide: Boolean = true,
               onClick: () -> Unit): TextView {
        val (fg, bg) = when (kind) {
            Kind.Primary -> R.color.on_accent to R.color.accent
            Kind.Secondary -> R.color.text to R.color.btn2
            Kind.Ghost -> R.color.text to android.R.color.transparent
            Kind.Danger -> R.color.danger_fg to R.color.danger_bg
            Kind.DangerSolid -> android.R.color.white to R.color.danger
        }
        return text(label, Type.Button, fg, lines = 1).apply {
            gravity = Gravity.CENTER
            minHeight = dp(height)
            setPadding(dp(16), 0, dp(16), 0)
            background = pressable(round(bg, 12), 12)
            isClickable = true
            isFocusable = true
            if (icon != null) {
                val d = c.getDrawable(icon)!!.mutate()
                d.setBounds(0, 0, dp(18), dp(18))
                d.setTint(color(fg))
                setCompoundDrawablesRelative(d, null, null, null)
                compoundDrawablePadding = dp(6)
            }
            setOnClickListener { onClick() }
            tag = wide
        }
    }

    /** Buttons side by side, sharing the row (the iOS app's kitButtonsWide). */
    fun buttonRow(vararg buttons: View): LinearLayout = LinearLayout(c).apply {
        orientation = LinearLayout.HORIZONTAL
        buttons.forEachIndexed { i, b ->
            val wide = b.tag as? Boolean ?: true
            addView(b, LinearLayout.LayoutParams(if (wide) 0 else ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT, if (wide) 1f else 0f).apply { if (i > 0) marginStart = dp(10) })
        }
    }

    /** IconButton: a 48 dp target round a 22 dp glyph. */
    fun iconButton(icon: Int, label: CharSequence, tint: Int = R.color.icon, onClick: (View) -> Unit): ImageButton =
        ImageButton(c).apply {
            setImageDrawable(c.getDrawable(icon)!!.mutate().also { it.setTint(color(tint)) })
            scaleType = ImageView.ScaleType.CENTER
            background = pressable(null, 24)
            contentDescription = label
            tooltipText = label
            minimumWidth = dp(48)
            minimumHeight = dp(48)
            setOnClickListener { onClick(it) }
        }

    fun icon(id: Int, size: Int, tint: Int, alpha: Float = 1f): ImageView = ImageView(c).apply {
        setImageDrawable(c.getDrawable(id)!!.mutate().also { it.setTint(color(tint)) })
        scaleType = ImageView.ScaleType.FIT_CENTER
        this.alpha = alpha
        layoutParams = LinearLayout.LayoutParams(dp(size), dp(size))
        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
    }

    enum class Pill { Ok, Neutral, Warn, Accent, Danger }

    /** StatusPill: a capsule with the state, coloured by kind. */
    fun pill(label: CharSequence, kind: Pill, icon: Int? = null): TextView {
        val (bg, fg) = when (kind) {
            Pill.Ok -> R.color.success_bg to R.color.success
            Pill.Neutral -> R.color.raised to R.color.text2
            Pill.Warn -> R.color.warning_bg to R.color.warning
            Pill.Accent -> R.color.accent_soft to R.color.accent_ink
            Pill.Danger -> R.color.danger_bg to R.color.danger_fg
        }
        return text(label, Type.Pill, fg, lines = 1).apply {
            gravity = Gravity.CENTER_VERTICAL
            minHeight = dp(24)
            setPadding(dp(9), 0, dp(9), 0)
            background = round(bg, 12)
            if (icon != null) {
                val d = c.getDrawable(icon)!!.mutate()
                d.setBounds(0, 0, dp(12), dp(12))
                d.setTint(color(fg))
                setCompoundDrawablesRelative(d, null, null, null)
                compoundDrawablePadding = dp(4)
            }
        }
    }

    /** CardIcon: the 44 dp tile with a glyph at the head of a card. */
    fun cardIcon(icon: Int, bg: Int = R.color.raised, fg: Int = R.color.icon): FrameLayout = FrameLayout(c).apply {
        background = round(bg, 12)
        addView(this@Kit.icon(icon, 22, fg), FrameLayout.LayoutParams(dp(22), dp(22), Gravity.CENTER))
        layoutParams = LinearLayout.LayoutParams(dp(44), dp(44))
    }

    /** The app's own tile (the Mac's AppTile): the launcher icon in the device's icon shape. */
    fun appTile(size: Int): ImageView = ImageView(c).apply {
        setImageDrawable(c.getDrawable(R.mipmap.ic_launcher))
        layoutParams = LinearLayout.LayoutParams(dp(size), dp(size))
        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
    }

    fun spinner(size: Int): ProgressBar = ProgressBar(c).apply {
        isIndeterminate = true
        indeterminateTintList = ColorStateList.valueOf(color(R.color.accent_ink))
        layoutParams = LinearLayout.LayoutParams(dp(size), dp(size))
    }

    fun sectionHeader(s: CharSequence): TextView = text(s, Type.Header, R.color.text3).apply {
        isAllCaps = false
        setPadding(dp(4), 0, dp(4), dp(2))
        isAccessibilityHeading = true
    }

    /** KitRow: a title (and a line under it) and what it shows at the end. */
    fun row(title: CharSequence, sub: CharSequence? = null, trailing: View? = null): LinearLayout = LinearLayout(c).apply {
        orientation = LinearLayout.HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        minimumHeight = dp(52)
        setPadding(dp(14), dp(10), dp(14), dp(10))
        val words = LinearLayout(c).apply {
            orientation = LinearLayout.VERTICAL
            addView(text(title, Type.Body))
            if (sub != null) addView(text(sub, Type.Sub, R.color.text2))
        }
        if (trailing is CompoundButton) {
            // A switch keeps its own size at the end; the text has all the rest.
            addView(words, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            addView(trailing, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply {
                marginStart = dp(12)
                gravity = Gravity.CENTER_VERTICAL
            })
            return@apply
        }
        addView(words, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, if (trailing == null) 1f else 0.4f))
        if (trailing != null) {
            addView(trailing, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 0.6f).apply { marginStart = dp(12) })
        }
    }

    /** KitGroup: rows on one panel with hairlines between them, and a note under it. */
    fun group(rows: List<View>, header: CharSequence? = null, foot: CharSequence? = null): LinearLayout =
        LinearLayout(c).apply {
            orientation = LinearLayout.VERTICAL
            if (header != null) addView(sectionHeader(header), LinearLayout.LayoutParams(-1, -2).apply { bottomMargin = dp(6) })
            val box = LinearLayout(c).apply {
                orientation = LinearLayout.VERTICAL
                background = panel(12)
                rows.forEachIndexed { i, r ->
                    if (i > 0) addView(View(c).apply { setBackgroundColor(color(R.color.hair)) },
                        LinearLayout.LayoutParams(-1, dp(1)).apply { marginStart = dp(14) })
                    addView(r, LinearLayout.LayoutParams(-1, -2))
                }
            }
            addView(box, LinearLayout.LayoutParams(-1, -2))
            if (foot != null) {
                addView(text(foot, Type.Foot, R.color.text2).apply { setPadding(dp(4), dp(8), dp(4), 0) })
            }
        }

    /** A note with its glyph: a warning, or plain information. */
    fun note(s: CharSequence, warn: Boolean): LinearLayout = LinearLayout(c).apply {
        orientation = LinearLayout.HORIZONTAL
        val tint = if (warn) R.color.warning else R.color.text2
        addView(icon(if (warn) R.drawable.ic_warning else R.drawable.ic_info, 18, tint).apply {
            (layoutParams as LinearLayout.LayoutParams).apply { topMargin = dp(1); marginEnd = dp(8) }
        })
        addView(text(s, Type.Sub, tint), LinearLayout.LayoutParams(0, -2, 1f))
    }
}

/** The system bars, the cutout and the on-screen keyboard, in pixels, the same way on Android 10 and later. */
class Insets(val bars: Rect, val cutout: Rect, val ime: Int) {
    companion object {
        fun of(i: WindowInsets): Insets {
            if (Build.VERSION.SDK_INT >= 30) {
                val b = i.getInsets(WindowInsets.Type.systemBars())
                val k = i.getInsets(WindowInsets.Type.displayCutout())
                return Insets(Rect(b.left, b.top, b.right, b.bottom), Rect(k.left, k.top, k.right, k.bottom),
                    i.getInsets(WindowInsets.Type.ime()).bottom)
            }
            // Android 10: with adjustResize the keyboard is in the system window insets, over the stable ones.
            @Suppress("DEPRECATION")
            val stable = Rect(i.stableInsetLeft, i.stableInsetTop, i.stableInsetRight, i.stableInsetBottom)
            @Suppress("DEPRECATION")
            val all = i.systemWindowInsetBottom
            val cut = i.displayCutout?.let { Rect(it.safeInsetLeft, it.safeInsetTop, it.safeInsetRight, it.safeInsetBottom) } ?: Rect()
            return Insets(stable, cut, if (all > stable.bottom) all else 0)
        }
    }

    /** What stays clear of the bars and the cutout on each side. */
    val safe: Rect
        get() = Rect(maxOf(bars.left, cutout.left), maxOf(bars.top, cutout.top), maxOf(bars.right, cutout.right),
            maxOf(bars.bottom, cutout.bottom))
}

/** Draw under the status and navigation bars (edge to edge, as Android 15 does anyway); views pad by [Insets]. */
fun Window.edgeToEdge() {
    if (Build.VERSION.SDK_INT >= 30) {
        setDecorFitsSystemWindows(false)
    } else {
        @Suppress("DEPRECATION")
        decorView.systemUiVisibility = decorView.systemUiVisibility or View.SYSTEM_UI_FLAG_LAYOUT_STABLE or
            View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
    }
}

fun View.onInsets(f: (Insets) -> Unit) {
    setOnApplyWindowInsetsListener { _, i ->
        f(Insets.of(i))
        i
    }
    requestApplyInsets()
}
