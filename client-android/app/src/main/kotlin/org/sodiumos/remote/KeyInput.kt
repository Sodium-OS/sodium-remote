// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
package org.sodiumos.remote

import android.content.Context
import android.text.InputType
import android.view.KeyEvent
import android.view.View
import android.view.inputmethod.BaseInputConnection
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import android.view.inputmethod.InputMethodManager
import org.sodiumos.remote.android.usageForScanCode
import org.sodiumos.remote.core.InputEvent
import org.sodiumos.remote.core.imeCommitChunks

/**
 * The on-screen keyboard and hardware keys, for the stream.
 *
 * The on-screen keyboard's text goes as the protocol's IME events (`ImePreedit` while composing,
 * `ImeCommit` when committed), so Chinese, Japanese and Korean keyboards work as they do on the
 * phone; Backspace, Enter and the arrows go as keys. Hardware keys go as HID usages from their
 * scan codes (evdev codes on Android), through the core's table.
 */
class KeyInput(context: Context, private val send: (InputEvent) -> Unit) : View(context) {
    init {
        isFocusable = true
        isFocusableInTouchMode = true
    }

    fun showKeyboard() {
        requestFocus()
        imm().showSoftInput(this, 0)
    }

    fun hideKeyboard() = imm().hideSoftInputFromWindow(windowToken, 0)

    private fun imm() = context.getSystemService(InputMethodManager::class.java)!!

    override fun onCheckIsTextEditor() = true

    override fun onCreateInputConnection(out: EditorInfo): InputConnection {
        // No suggestions or autocorrect: what's typed goes to the computer as typed.
        out.inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS or InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD
        out.imeOptions = EditorInfo.IME_FLAG_NO_FULLSCREEN or EditorInfo.IME_FLAG_NO_EXTRACT_UI or EditorInfo.IME_ACTION_NONE
        return Connection()
    }

    private inner class Connection : BaseInputConnection(this@KeyInput, false) {
        private var composing = false

        override fun setComposingText(text: CharSequence, newCursorPosition: Int): Boolean {
            composing = text.isNotEmpty()
            val t = text.toString()
            send(InputEvent.ImePreedit(t, t.codePointCount(0, t.length)))
            return true
        }

        override fun finishComposingText(): Boolean {
            if (composing) send(InputEvent.ImePreedit("", -1))
            composing = false
            return true
        }

        override fun commitText(text: CharSequence, newCursorPosition: Int): Boolean {
            composing = false
            if (text == "\n") {
                tap(USAGE_ENTER)
            } else if (text.isNotEmpty()) {
                imeCommitChunks(text.toString()).forEach(send)
            }
            return true
        }

        override fun deleteSurroundingText(beforeLength: Int, afterLength: Int): Boolean {
            repeat(beforeLength) { tap(USAGE_BACKSPACE) }
            repeat(afterLength) { tap(USAGE_DELETE) }
            return true
        }

        override fun sendKeyEvent(event: KeyEvent): Boolean {
            key(event)
            return true
        }
    }

    private fun tap(usage: Int) {
        send(InputEvent.Key(usage.toUShort(), true))
        send(InputEvent.Key(usage.toUShort(), false))
    }

    /** A key, hardware or from the on-screen keyboard. False if it has no HID usage. */
    fun key(e: KeyEvent): Boolean {
        if (e.action != KeyEvent.ACTION_DOWN && e.action != KeyEvent.ACTION_UP) return false
        // The scan code first (a hardware keyboard, its layout left to the computer); the
        // on-screen keyboard's keys have none, so those few go by key code.
        val usage = usageForScanCode(e.scanCode.toUInt())?.toInt() ?: byKeyCode(e.keyCode) ?: return false
        if (e.action == KeyEvent.ACTION_DOWN && e.repeatCount > 0) {
            // The computer repeats held keys itself.
            return true
        }
        send(InputEvent.Key(usage.toUShort(), e.action == KeyEvent.ACTION_DOWN))
        return true
    }

    private fun byKeyCode(code: Int): Int? = when (code) {
        KeyEvent.KEYCODE_DEL -> USAGE_BACKSPACE
        KeyEvent.KEYCODE_FORWARD_DEL -> USAGE_DELETE
        KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_NUMPAD_ENTER -> USAGE_ENTER
        KeyEvent.KEYCODE_TAB -> 0x2B
        KeyEvent.KEYCODE_ESCAPE -> 0x29
        KeyEvent.KEYCODE_DPAD_RIGHT -> 0x4F
        KeyEvent.KEYCODE_DPAD_LEFT -> 0x50
        KeyEvent.KEYCODE_DPAD_DOWN -> 0x51
        KeyEvent.KEYCODE_DPAD_UP -> 0x52
        else -> null
    }

    private companion object {
        const val USAGE_ENTER = 0x28
        const val USAGE_BACKSPACE = 0x2A
        const val USAGE_DELETE = 0x4C
    }
}
