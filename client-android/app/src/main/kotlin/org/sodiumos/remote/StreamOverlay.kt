// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
package org.sodiumos.remote

import android.content.Context
import android.view.Gravity
import android.view.View
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView

/** The one card over the stream, if any (the iOS app's `StreamCardKind`). */
sealed class StreamCard {
    object Connecting : StreamCard()
    /** Another device is streaming the computer now. */
    data class AskTakeover(val by: String) : StreamCard()
    /** Another device connected and took the stream. */
    data class TakenOver(val by: String) : StreamCard()
    /** Not online. */
    object Offline : StreamCard()
    /** The session is over: why, and the button that starts it again ("Reconnect" or "Try again"). */
    data class Ended(val title: String, val body: String?, val retry: String) : StreamCard()
}

/**
 * The Mac's cards over the stream (client-mac RemoteUI/StreamViews.swift: StreamConnectingCard, StreamCardParts):
 * the dimmed picture, and a card with its icon tile, words and buttons, as wide as the screen allows (440 dp at
 * most) and scrolling on a short screen. The framework has no blur behind a view, so the card is the kit's nearly
 * opaque dialog colour rather than the Mac's frosted glass.
 */
class StreamOverlay(context: Context, private val host: String) : FrameLayout(context) {
    private val kit = Kit(context)
    var close: () -> Unit = {}
    var retry: () -> Unit = {}
    var takeOver: () -> Unit = {}

    var card: StreamCard? = null
        set(v) {
            if (field == v) return
            field = v
            render()
        }

    init {
        setBackgroundColor(kit.color(R.color.stream_dim))
        // Taps on the dimmed picture go nowhere: the computer isn't streaming under a card.
        isClickable = true
        visibility = GONE
    }

    /** Dark mode changed: the same card in the new colours. */
    fun restyle() {
        setBackgroundColor(kit.color(R.color.stream_dim))
        if (card != null) render()
    }

    private fun s(id: Int, vararg a: Any) = context.getString(id, *a)

    private fun render() {
        removeAllViews()
        val c = card
        if (c == null) {
            animate().alpha(0f).setDuration(150).withEndAction { if (card == null) visibility = GONE }.start()
            return
        }
        if (visibility != VISIBLE) {
            alpha = 0f
            visibility = VISIBLE
            animate().alpha(1f).setDuration(150).start()
        }
        val view = when (c) {
            StreamCard.Connecting -> connecting()
            is StreamCard.AskTakeover -> parts(R.drawable.ic_laptop, s(R.string.in_use_by_take_over, c.by), s(R.string.streaming_now, c.by, host),
                kit.button(s(R.string.cancel), Kit.Kind.Secondary) { close() },
                kit.button(s(R.string.take_over), Kit.Kind.Primary) { takeOver() })
            is StreamCard.TakenOver -> parts(R.drawable.ic_laptop, s(R.string.taken_over_by, c.by), null,
                kit.button(s(R.string.close), Kit.Kind.Secondary) { close() },
                kit.button(s(R.string.take_it_back), Kit.Kind.Primary) { takeOver() })
            StreamCard.Offline -> parts(R.drawable.ic_offline, s(R.string.isnt_online, host), s(R.string.offline_body),
                kit.button(s(R.string.close), Kit.Kind.Secondary) { close() },
                kit.button(s(R.string.try_now), Kit.Kind.Primary) { retry() })
            is StreamCard.Ended -> parts(R.drawable.ic_display, c.title, c.body,
                kit.button(s(R.string.close), Kit.Kind.Secondary) { close() },
                kit.button(c.retry, Kit.Kind.Primary) { retry() })
        }
        view.background = kit.round(R.color.dialog_bg, 18, R.color.glass_border)
        view.elevation = kit.dpf(12)
        view.setPadding(kit.dp(20), kit.dp(20), kit.dp(20), kit.dp(20))
        // A screen reader reads the card when it comes up.
        view.accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
        val width = minOf(kit.dp(440), resources.displayMetrics.widthPixels - kit.dp(32))
        val scroll = ScrollView(context).apply {
            isFillViewport = true
            addView(FrameLayout(context).apply {
                setPadding(kit.dp(16), kit.dp(16), kit.dp(16), kit.dp(16))
                addView(view, LayoutParams(width, LayoutParams.WRAP_CONTENT, Gravity.CENTER))
            }, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        }
        addView(scroll, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
    }

    /** The Mac's `StreamCardParts`: the icon tile, the title and the text, the buttons under them. */
    private fun parts(icon: Int, title: String, text: String?, vararg buttons: View): LinearLayout = LinearLayout(context).apply {
        orientation = LinearLayout.VERTICAL
        addView(LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            addView(kit.cardIcon(icon))
            addView(LinearLayout(context).apply {
                orientation = LinearLayout.VERTICAL
                addView(kit.text(title, Kit.Type.Headline))
                if (text != null) {
                    addView(kit.text(text, Kit.Type.Sub, R.color.text2), LinearLayout.LayoutParams(-1, -2).apply { topMargin = kit.dp(4) })
                }
            }, LinearLayout.LayoutParams(0, -2, 1f).apply { marginStart = kit.dp(14) })
        })
        addView(kit.buttonRow(*buttons), LinearLayout.LayoutParams(-1, -2).apply { topMargin = kit.dp(20) })
    }

    /** The Mac's connecting card, without its four steps (the core doesn't report them to this app yet). */
    private fun connecting(): LinearLayout = LinearLayout(context).apply {
        orientation = LinearLayout.VERTICAL
        addView(LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            addView(kit.appTile(44))
            addView(LinearLayout(context).apply {
                orientation = LinearLayout.VERTICAL
                addView(kit.text(s(R.string.connecting_to_card, host), Kit.Type.Headline))
                addView(kit.text(s(R.string.usually_under), Kit.Type.Sub, R.color.text2))
            }, LinearLayout.LayoutParams(0, -2, 1f).apply { marginStart = kit.dp(14); marginEnd = kit.dp(8) })
            addView(kit.spinner(22))
        })
        addView(kit.buttonRow(kit.button(s(R.string.cancel), Kit.Kind.Secondary) { close() }),
            LinearLayout.LayoutParams(-1, -2).apply { topMargin = kit.dp(20) })
    }
}
