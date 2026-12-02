// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
package org.sodiumos.remote

import android.app.Activity
import android.content.ClipboardManager
import android.content.Context
import android.graphics.Typeface
import android.net.Uri
import android.text.InputType
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.inputmethod.EditorInfo
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.Switch
import android.widget.TextView
import android.widget.Toast
import org.sodiumos.remote.core.RemoteException
import org.sodiumos.remote.core.ServerLinkInfo
import org.sodiumos.remote.core.parseServerLink

/**
 * Settings, the Mac's sheets in one. Server: the server in use (or none), adding one from the link whoever runs it
 * sends, what someone else's server can see before it is added, and removing it; the core reads the server when it
 * starts, so a change applies from the app's next start. Game mode: for computers with no choice of their own (the
 * stream menu's choice for a computer wins), from the next connection. Language: the app's own, which applies at once.
 */
class ServerSheet(activity: Activity, private val prefs: Prefs, pending: ServerLinkInfo? = null, atLanguage: Boolean = false) :
    Sheet(activity) {
    /** Settings › Language is showing (a new language recreates the screen, which opens it again). */
    var onLanguage = false
        private set

    init {
        when {
            pending != null -> confirm(pending)
            atLanguage -> language()
            else -> overview()
        }
    }

    private fun s(id: Int, vararg a: Any): String = context.getString(id, *a)

    private fun serverName(url: String): String = Uri.parse(url).host ?: url

    // MARK: the server in use

    private fun overview() {
        onLanguage = false
        body.removeAllViews()
        add(title(s(R.string.settings)))
        add(kit.sectionHeader(s(R.string.server)), top = 16)
        val server = prefs.server
        if (server != null) {
            val head = LinearLayout(context).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                addView(kit.cardIcon(R.drawable.ic_server, R.color.accent_soft, R.color.accent_ink))
                addView(kit.text(serverName(server.url), Kit.Type.Headline, lines = 2),
                    LinearLayout.LayoutParams(0, -2, 1f).apply { marginStart = kit.dp(14) })
            }
            add(head, top = 6)
            add(kit.group(listOf(
                kit.row(s(R.string.address), trailing = mono(server.url)),
                kit.row(s(R.string.certificate), trailing = end(s(if (server.caPem.isEmpty()) R.string.public_cert else R.string.pinned)))
            )), top = 16)
            add(kit.buttonRow(
                kit.button(s(R.string.change), Kit.Kind.Secondary) { link() },
                kit.button(s(R.string.remove), Kit.Kind.Danger) { remove(server.url) },
            ), top = 16)
        } else {
            add(kit.group(listOf(kit.row(s(R.string.no_server), s(R.string.no_server_sub))), foot = s(R.string.no_server_foot)), top = 6)
            add(kit.buttonRow(kit.button(s(R.string.add_server_menu), Kit.Kind.Primary, R.drawable.ic_plus) { link() }), top = 16)
        }
        // Game mode for computers that have no choice of their own; the row toggles the switch too.
        val game = Switch(context).apply {
            isChecked = prefs.gameModeDefault
            contentDescription = s(R.string.game_mode)
            setOnCheckedChangeListener { _, on -> prefs.gameModeDefault = on }
        }
        val gameRow = kit.row(s(R.string.game_mode), s(R.string.game_mode_sub), game).apply {
            background = kit.pressable(null, 12)
            isClickable = true
            setOnClickListener { game.toggle() }
        }
        add(kit.group(listOf(gameRow)), top = 22)
        // Android's way: the setting, and what it is set to under it.
        val app = kit.row(s(R.string.app_language), choiceName(Language.choice(context))).apply {
            background = kit.pressable(null, 12)
            isClickable = true
            isFocusable = true
            setOnClickListener { language() }
        }
        add(kit.group(listOf(app), header = s(R.string.language)), top = 22)
        add(kit.buttonRow(kit.button(s(R.string.done), Kit.Kind.Secondary) { dismiss() }), top = 16)
    }

    private fun mono(t: String): TextView = kit.text(t, Kit.Type.Foot, lines = 3).apply {
        typeface = Typeface.MONOSPACE
        gravity = Gravity.END
        setTextIsSelectable(true)
    }

    private fun end(t: String, color: Int = R.color.text2): TextView =
        kit.text(t, Kit.Type.Sub, color).apply { gravity = Gravity.END }

    // MARK: the app's language

    /** System language (with the device's own named), or one of the ten in its own words. */
    private fun choiceName(code: String): String =
        if (code == Language.SYSTEM) s(R.string.system_language, Language.endonym(Language.system(context))) else Language.endonym(code)

    private fun language() {
        onLanguage = true
        body.removeAllViews()
        add(title(s(R.string.language)))
        val choice = Language.choice(context)
        val rows = (listOf(Language.SYSTEM) + Language.codes).map { code ->
            languageChoice(kit, choiceName(code), code == choice, tile = false) {
                if (code != Language.choice(context)) {
                    Language.set(activity, code)
                    language()
                }
            }
        }
        add(kit.group(rows, header = s(R.string.app_language), foot = s(R.string.language_foot)), top = 16)
        add(kit.buttonRow(kit.button(s(R.string.done), Kit.Kind.Secondary) { overview() }), top = 16)
    }

    // MARK: a link

    private fun link() {
        onLanguage = false
        body.removeAllViews()
        add(title(s(R.string.add_server)))
        add(kit.text(s(R.string.paste_link), Kit.Type.Sub, R.color.text2), top = 4)
        add(kit.sectionHeader(s(R.string.server_link)), top = 18)
        val error = kit.text(s(R.string.not_a_link), Kit.Type.Sub, R.color.danger).apply { visibility = View.GONE }
        val field = EditText(context).apply {
            // A URL, not translated.
            hint = "sodium-remote://server?…"
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI
            imeOptions = EditorInfo.IME_ACTION_GO
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
            typeface = Typeface.MONOSPACE
            setTextColor(kit.color(R.color.text))
            setHintTextColor(kit.color(R.color.text3))
            background = kit.round(R.color.input, 12, R.color.hair)
            setPadding(kit.dp(14), kit.dp(12), kit.dp(14), kit.dp(12))
            minHeight = kit.dp(48)
            maxLines = 4
        }
        val go = { submit(field.text.toString(), error) }
        field.setOnEditorActionListener { _, a, _ -> if (a == EditorInfo.IME_ACTION_GO) { go(); true } else false }
        add(field, top = 6)
        add(kit.buttonRow(kit.button(s(R.string.paste), Kit.Kind.Secondary, R.drawable.ic_paste, wide = false) {
            val clip = (context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager).primaryClip
            val t = clip?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.coerceToText(context)?.toString()
            if (t != null) field.setText(t.trim())
        }), top = 10)
        add(error, top = 8)
        add(kit.buttonRow(
            kit.button(s(R.string.cancel), Kit.Kind.Secondary) { overview() },
            kit.button(s(R.string.continue_), Kit.Kind.Primary) { go() },
        ), top = 22)
        field.requestFocus()
    }

    private fun submit(link: String, error: TextView) {
        val info = try {
            parseServerLink(link.trim())
        } catch (e: RemoteException) {
            error.visibility = View.VISIBLE
            return
        }
        if (info.official) keep(info) else confirm(info)
    }

    // MARK: someone else's server

    private fun confirm(c: ServerLinkInfo) {
        onLanguage = false
        body.removeAllViews()
        add(title(s(R.string.add_q, c.label)))
        val rows = mutableListOf<View>(
            kit.row(s(R.string.address), trailing = mono(c.url)),
            kit.row(s(R.string.certificate), trailing = if (c.caPem.isEmpty()) end(s(R.string.public_cert))
                else end(s(R.string.pinned_by_link), R.color.warning)),
        )
        if (c.token.isNotEmpty()) rows += kit.row(s(R.string.enrollment_token), trailing = end(s(R.string.included_in_link)))
        add(kit.group(rows, header = s(R.string.server_in_link)), top = 16)
        if (c.caPem.isNotEmpty()) add(kit.note(s(R.string.carries_certificate), warn = true), top = 12)
        add(kit.note(s(R.string.only_trusted_server), warn = false), top = 12)
        add(kit.buttonRow(
            kit.button(s(R.string.cancel), Kit.Kind.Secondary) { overview() },
            kit.button(s(R.string.add), Kit.Kind.Primary) { keep(c) },
        ), top = 22)
    }

    private fun keep(c: ServerLinkInfo) {
        prefs.server = Prefs.Server(c.url, c.caPem, c.token)
        dismiss()
        Toast.makeText(context, R.string.server_next_time, Toast.LENGTH_LONG).show()
    }

    // MARK: removing it

    private fun remove(url: String) {
        onLanguage = false
        body.removeAllViews()
        add(title(s(R.string.remove_q, serverName(url))))
        add(kit.text(s(R.string.remove_server_body), Kit.Type.Sub, R.color.text2), top = 6)
        add(kit.buttonRow(
            kit.button(s(R.string.cancel), Kit.Kind.Secondary) { overview() },
            kit.button(s(R.string.remove), Kit.Kind.DangerSolid) {
                prefs.server = null
                dismiss()
                Toast.makeText(context, R.string.server_next_time, Toast.LENGTH_LONG).show()
            },
        ), top = 22)
    }
}
