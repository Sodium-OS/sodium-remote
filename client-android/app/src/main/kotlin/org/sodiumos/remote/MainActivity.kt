// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
package org.sodiumos.remote

import android.app.Activity
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.text.SpannableString
import android.text.style.ForegroundColorSpan
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.PopupMenu
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast
import kotlinx.coroutines.Job
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import org.sodiumos.remote.core.Device
import org.sodiumos.remote.core.HostPresence
import org.sodiumos.remote.core.RemoteClient
import org.sodiumos.remote.core.RemoteEvent
import org.sodiumos.remote.core.RemoteException
import org.sodiumos.remote.core.parseServerLink

/**
 * The paired computers, as the Mac app lists them: the bar with Pair a computer… and the gear, then a row for
 * each computer on a phone (its tile, its name and state, when it was last used, and ⋯), or the Mac's cards on a
 * tablet. Nothing paired yet: the three steps and Enter a code….
 */
class MainActivity : Activity() {
    private val scope = MainScope()
    private val main = Handler(Looper.getMainLooper())
    private lateinit var app: App
    private lateinit var kit: Kit
    private lateinit var root: FrameLayout
    private lateinit var column: LinearLayout
    private lateinit var content: FrameLayout
    private var core: RemoteClient? = null
    private var hosts: List<Device> = emptyList()
    private var presence: Map<String, HostPresence> = emptyMap()
    private var cards: List<HostCard>? = null
    private var bottomInset = 0
    private var refresher: Job? = null
    /** The first launch is asking which language to use: a server link waits for it. */
    private var asking = false
    /** The last sheet opened here that a new language should close (and Settings › Language reopen). */
    private var sheet: Sheet? = null
    private val onEvent: (RemoteEvent) -> Unit = { e ->
        if (e is RemoteEvent.Presence || e is RemoteEvent.Revoked) refresh()
    }

    override fun attachBaseContext(base: Context) {
        super.attachBaseContext(Language.wrap(base))
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        app = App.of(this)
        kit = Kit(this)
        root = FrameLayout(this)
        column = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        content = FrameLayout(this)
        window.edgeToEdge()
        root.setBackgroundColor(kit.color(R.color.ground))
        root.addView(column, FrameLayout.LayoutParams(-1, -1))
        root.onInsets { i ->
            val s = i.safe
            column.setPadding(s.left, s.top, s.right, 0)
            if (bottomInset != s.bottom) {
                bottomInset = s.bottom
                show()
            }
        }
        setContentView(root)
        build()
        askLanguage()
        app.listen(onEvent)
        app.withCore {
            core = it
            refresh()
            if (!asking) intent?.let(::openLink)
        }
        // A new language recreated the screen from Settings › Language: back to it.
        if (savedInstanceState?.getBoolean(LANGUAGE_OPEN) == true) settings(atLanguage = true)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (core != null && !asking) openLink(intent) else setIntent(intent)
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        outState.putBoolean(LANGUAGE_OPEN, (sheet as? ServerSheet)?.let { it.isShowing && it.onLanguage } == true)
    }

    /** Rotation, split screen and a folding phone: the same list, laid out for the new width. */
    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        build()
    }

    override fun onStart() {
        super.onStart()
        app.multicast(true)
        // Online and asleep states, while the list is on screen.
        refresher = scope.launch {
            while (isActive) {
                refresh()
                delay(5_000)
            }
        }
    }

    override fun onStop() {
        refresher?.cancel()
        app.multicast(false)
        super.onStop()
    }

    override fun onDestroy() {
        sheet?.dismiss()
        app.unlisten(onEvent)
        scope.cancel()
        super.onDestroy()
    }

    private fun refresh() {
        val c = core ?: return
        hosts = c.paired().sortedBy { it.name.lowercase() }
        update()
        scope.launch {
            presence = c.presence().associateBy { it.host }
            update()
        }
    }

    private fun update() {
        val now = System.currentTimeMillis()
        val next = hosts.map { HostCard.make(this, it, presence[it.id], false, now) }
        if (next != cards) {
            cards = next
            show()
        }
    }

    // MARK: layout

    private val widthDp get() = resources.configuration.screenWidthDp

    private fun build() {
        column.removeAllViews()
        column.addView(topBar(), LinearLayout.LayoutParams(-1, -2))
        column.addView(content, LinearLayout.LayoutParams(-1, 0, 1f))
        show()
    }

    private fun show() {
        content.removeAllViews()
        val cs = cards
        when {
            core == null || cs == null ->
                content.addView(kit.spinner(28), FrameLayout.LayoutParams(kit.dp(28), kit.dp(28), Gravity.CENTER))
            cs.isEmpty() -> content.addView(empty(), FrameLayout.LayoutParams(-1, -1))
            else -> content.addView(hostsView(cs), FrameLayout.LayoutParams(-1, -1))
        }
    }

    /** The Mac's toolbar: the product's name, Pair a computer… and the gear; a narrow phone keeps the plus alone. */
    private fun topBar(): View = LinearLayout(this).apply {
        orientation = LinearLayout.HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        minimumHeight = kit.dp(56)
        setPadding(kit.dp(20), 0, kit.dp(6), 0)
        addView(kit.text(getString(R.string.app_name), Kit.Type.Headline, lines = 1).apply { isAccessibilityHeading = true },
            LinearLayout.LayoutParams(0, -2, 1f))
        val pair = if (widthDp >= 400) {
            kit.button(getString(R.string.pair_computer_menu), Kit.Kind.Secondary, R.drawable.ic_plus, height = 40, wide = false) { pair() }
        } else {
            kit.iconButton(R.drawable.ic_plus, getString(R.string.pair_computer_menu)) { pair() }
        }
        addView(pair, LinearLayout.LayoutParams(-2, -2).apply { marginEnd = kit.dp(4) })
        addView(kit.iconButton(R.drawable.ic_settings, getString(R.string.settings)) { settings() })
    }

    private fun settings(atLanguage: Boolean = false) {
        sheet = ServerSheet(this, app.prefs, atLanguage = atLanguage).also { it.show() }
    }

    /**
     * The first launch, before anything else: which language to use. Asked once, existing installs included, and not
     * when a language is already set for the app (on Android's own App languages page, say).
     */
    private fun askLanguage() {
        val prefs = app.prefs
        if (!prefs.languageAsked && Language.choice(this) != Language.SYSTEM) prefs.languageAsked = true
        if (prefs.languageAsked) return
        asking = true
        sheet = LanguageSheet(this) {
            asking = false
            if (core != null) intent?.let(::openLink)
        }.also { it.show() }
    }

    private fun hostsView(cs: List<HostCard>): View {
        val rows = widthDp < 600
        val pad = if (rows) 16 else 24
        val list = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(kit.dp(pad), kit.dp(8), kit.dp(pad), kit.dp(24) + bottomInset)
            addView(kit.sectionHeader(getString(R.string.computers)), LinearLayout.LayoutParams(-1, -2).apply { bottomMargin = kit.dp(10) })
            if (rows) {
                cs.forEachIndexed { i, c ->
                    addView(row(c), LinearLayout.LayoutParams(-1, -2).apply { if (i > 0) topMargin = kit.dp(10) })
                }
            } else {
                val cols = if (widthDp >= 1000) 3 else 2
                val cardW = minOf(320, (maxOf(widthDp - pad * 2, 300) - (cols - 1) * 16) / cols)
                cs.chunked(cols).forEachIndexed { i, line ->
                    addView(LinearLayout(context).apply {
                        orientation = LinearLayout.HORIZONTAL
                        line.forEachIndexed { j, c ->
                            addView(card(c, cardW), LinearLayout.LayoutParams(kit.dp(cardW), -2).apply { if (j > 0) marginStart = kit.dp(16) })
                        }
                    }, LinearLayout.LayoutParams(-2, -2).apply { if (i > 0) topMargin = kit.dp(16) })
                }
            }
        }
        return ScrollView(this).apply {
            clipToPadding = false
            addView(list, FrameLayout.LayoutParams(-1, -2))
        }
    }

    /** A computer on a phone: the tile, the name and its state, the line, and ⋯. The row connects. */
    private fun row(c: HostCard): View = LinearLayout(this).apply {
        orientation = LinearLayout.HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        background = kit.pressable(kit.panel(14), 14)
        setPadding(kit.dp(10), kit.dp(10), kit.dp(2), kit.dp(10))
        addView(tile(c.state, 18, 8), LinearLayout.LayoutParams(kit.dp(80), kit.dp(50)))
        val words = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            addView(nameAndState(c), LinearLayout.LayoutParams(-2, -2))
            addView(kit.text(c.line, Kit.Type.Sub, R.color.text2, lines = 1),
                LinearLayout.LayoutParams(-1, -2).apply { topMargin = kit.dp(4) })
        }
        addView(words, LinearLayout.LayoutParams(0, -2, 1f).apply { marginStart = kit.dp(12) })
        addView(more(c))
        setOnClickListener { connect(c) }
        setOnLongClickListener { menu(it, c); true }
    }

    /** The name, cut short before the state pill rather than pushing it off. */
    private fun nameAndState(c: HostCard): View = LinearLayout(this).apply {
        orientation = LinearLayout.HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        addView(kit.text(c.name, Kit.Type.Headline, lines = 1), LinearLayout.LayoutParams(-2, -2, 1f))
        addView(stateChip(c.state), LinearLayout.LayoutParams(-2, -2, 0f).apply { marginStart = kit.dp(8) })
    }

    /** A computer on a tablet: the Mac's card, its picture's place kept by the tile. */
    private fun card(c: HostCard, cardDp: Int): View = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        background = kit.pressable(kit.panel(14), 14)
        setPadding(kit.dp(8), kit.dp(8), kit.dp(4), kit.dp(8))
        val pictureW = cardDp - 12
        val picture = FrameLayout(context).apply {
            addView(tile(c.state, 26, 10), FrameLayout.LayoutParams(-1, -1))
            addView(FrameLayout(context).apply {
                background = kit.round(R.color.toast_glass, 12)
                elevation = kit.dpf(3)
                addView(stateChip(c.state))
            }, FrameLayout.LayoutParams(-2, -2, Gravity.TOP or Gravity.START).apply { setMargins(kit.dp(8), kit.dp(8), 0, 0) })
        }
        addView(picture, LinearLayout.LayoutParams(kit.dp(pictureW), kit.dp(pictureW * 10 / 16)))
        addView(LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            addView(LinearLayout(context).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(kit.dp(6), kit.dp(10), 0, 0)
                addView(kit.text(c.name, Kit.Type.Headline, lines = 1))
                addView(kit.text(c.line, Kit.Type.Sub, R.color.text2, lines = 1))
            }, LinearLayout.LayoutParams(0, -2, 1f))
            addView(more(c), LinearLayout.LayoutParams(-2, -2).apply { topMargin = kit.dp(2) })
        }, LinearLayout.LayoutParams(-1, -2))
        setOnClickListener { connect(c) }
        setOnLongClickListener { menu(it, c); true }
    }

    /** The Mac's picture with no picture saved: a flat tile with the display glyph, greyed by state. */
    private fun tile(s: HostState, glyph: Int, radius: Int): View = FrameLayout(this).apply {
        background = kit.round(R.color.ground, radius, R.color.hair)
        addView(kit.icon(R.drawable.ic_display, glyph, R.color.icon, if (s == HostState.Offline) 0.3f else 0.5f),
            FrameLayout.LayoutParams(kit.dp(glyph), kit.dp(glyph), Gravity.CENTER))
    }

    /** The state pill (the Mac's `StateChip`). */
    private fun stateChip(s: HostState): TextView = when (s) {
        HostState.Online -> kit.pill(getString(R.string.online), Kit.Pill.Ok)
        HostState.Offline -> kit.pill(getString(R.string.offline), Kit.Pill.Neutral)
        is HostState.Asleep -> kit.pill(getString(R.string.asleep), Kit.Pill.Neutral, R.drawable.ic_moon)
        HostState.Connecting -> kit.pill(getString(R.string.connecting), Kit.Pill.Accent)
    }

    /** ⋯: a 48 dp target. */
    private fun more(c: HostCard): View =
        kit.iconButton(R.drawable.ic_more, getString(R.string.more_for, c.name), R.color.text2) { menu(it, c) }

    /** The Mac's computer menu, less what a phone can't do yet (renaming waits for a name store). */
    private fun menu(anchor: View, c: HostCard) {
        fun icon(id: Int, tint: Int) = getDrawable(id)!!.mutate().also { it.setTint(kit.color(tint)) }
        PopupMenu(this, anchor, Gravity.END).apply {
            setForceShowIcon(true)
            menu.add(0, 1, 0, R.string.connect).setIcon(icon(R.drawable.ic_display, R.color.icon))
            menu.add(0, 2, 1, R.string.copy_id).setIcon(icon(R.drawable.ic_copy, R.color.icon))
            val forget = SpannableString(getString(R.string.forget_computer)).apply {
                setSpan(ForegroundColorSpan(kit.color(R.color.danger)), 0, length, 0)
            }
            menu.add(1, 3, 2, forget).setIcon(icon(R.drawable.ic_trash, R.color.danger))
            setOnMenuItemClickListener {
                when (it.itemId) {
                    1 -> connect(c)
                    2 -> copyId(c)
                    3 -> confirmForget(c)
                }
                true
            }
        }.show()
    }

    private fun copyId(c: HostCard) {
        // Copy always copies the full ID.
        (getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager).setPrimaryClip(ClipData.newPlainText(c.name, c.id))
        // Android 13 and later say so themselves.
        if (Build.VERSION.SDK_INT < 33) Toast.makeText(this, R.string.copied, Toast.LENGTH_SHORT).show()
    }

    private fun confirmForget(c: HostCard) {
        ConfirmSheet(this, getString(R.string.forget_q, c.name), getString(R.string.forget_body, c.name), getString(R.string.forget)) {
            runCatching { core?.forget(c.id) }
            refresh()
        }.show()
    }

    // MARK: nothing paired yet

    private fun empty(): View {
        val w = minOf(kit.dp(460), kit.dp(widthDp) - kit.dp(40))
        val col = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(0, kit.dp(24), 0, kit.dp(24) + bottomInset)
            addView(kit.appTile(64))
            addView(kit.text(getString(R.string.no_computers), Kit.Type.Title).apply { gravity = Gravity.CENTER },
                LinearLayout.LayoutParams(-1, -2).apply { topMargin = kit.dp(10) })
            addView(kit.text(getString(R.string.pair_this_device), Kit.Type.Sub, R.color.text2).apply { gravity = Gravity.CENTER },
                LinearLayout.LayoutParams(-1, -2).apply { topMargin = kit.dp(6) })
            addView(LinearLayout(context).apply {
                orientation = LinearLayout.VERTICAL
                background = kit.panel(14)
                setPadding(kit.dp(18), kit.dp(18), kit.dp(18), kit.dp(18))
                addView(step(1, getText(R.string.step_open_settings)))
                addView(step(2, getText(R.string.pair_how)), LinearLayout.LayoutParams(-1, -2).apply { topMargin = kit.dp(14) })
                addView(step(3, getText(R.string.step_type_here)), LinearLayout.LayoutParams(-1, -2).apply { topMargin = kit.dp(14) })
                addView(kit.buttonRow(kit.button(getString(R.string.enter_code), Kit.Kind.Primary) { pair() }),
                    LinearLayout.LayoutParams(-1, -2).apply { topMargin = kit.dp(20) })
            }, LinearLayout.LayoutParams(-1, -2).apply { topMargin = kit.dp(22) })
        }
        return ScrollView(this).apply {
            addView(FrameLayout(context).apply {
                addView(col, FrameLayout.LayoutParams(w, -2, Gravity.CENTER_HORIZONTAL))
            }, FrameLayout.LayoutParams(-1, -2))
        }
    }

    private fun step(n: Int, text: CharSequence): View = LinearLayout(this).apply {
        orientation = LinearLayout.HORIZONTAL
        addView(kit.text(n.toString(), Kit.Type.Header, R.color.text).apply {
            gravity = Gravity.CENTER
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(kit.color(R.color.raised))
            }
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        }, LinearLayout.LayoutParams(kit.dp(24), kit.dp(24)))
        addView(kit.text(text, Kit.Type.Body), LinearLayout.LayoutParams(0, -2, 1f).apply { marginStart = kit.dp(12) })
    }

    // MARK: acts

    private fun connect(c: HostCard) = StreamActivity.start(this, c.id, c.name)

    private fun pair() {
        val c = core ?: return
        PairingSheet(this, c) { d, connect ->
            refresh()
            if (d != null && connect) {
                // The sheet slides away first.
                main.postDelayed({ StreamActivity.start(this, d.id, d.name) }, 400)
            }
        }.show()
    }

    /**
     * sodium-remote://server?… from whoever runs a server: the hosted service is kept at once; anyone else's is
     * shown with what it can see (and the certificate it pins) first.
     */
    private fun openLink(i: Intent) {
        if (i.action != Intent.ACTION_VIEW) return
        val link = i.dataString ?: return
        // Handled once, not again after a rotation.
        setIntent(Intent(this, MainActivity::class.java))
        val info = try {
            parseServerLink(link.trim())
        } catch (e: RemoteException) {
            Toast.makeText(this, R.string.not_a_link, Toast.LENGTH_LONG).show()
            return
        }
        if (info.official) {
            app.prefs.server = Prefs.Server(info.url, info.caPem, info.token)
            Toast.makeText(this, R.string.server_next_time, Toast.LENGTH_LONG).show()
        } else {
            sheet = ServerSheet(this, app.prefs, pending = info).also { it.show() }
        }
    }

    private companion object {
        const val LANGUAGE_OPEN = "language_open"
    }
}
