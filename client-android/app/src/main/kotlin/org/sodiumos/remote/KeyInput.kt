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
 * scan codes (evdev codes on Android), through the core's table, so the computer applies its own
 * layout; a key with no scan code (from an input method's own key events) goes by its key code.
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

    /**
     * While this view has the on-screen keyboard, a hardware keyboard's keys go to the computer before
     * the phone's input method sees them: a Chinese or Japanese input method would turn them into its
     * own text, and some keyboards (Samsung's) take Shift+Space for themselves.
     */
    override fun dispatchKeyEventPreIme(e: KeyEvent): Boolean {
        if (hardware(e) && key(e)) return true
        return super.dispatchKeyEventPreIme(e)
    }

    /** A real keyboard's key, not the on-screen keyboard's, nor Back or the volume keys (the phone's). */
    private fun hardware(e: KeyEvent): Boolean {
        if (e.scanCode == 0 || e.flags and KeyEvent.FLAG_SOFT_KEYBOARD != 0) return false
        if (e.device?.isVirtual != false) return false
        return when (e.keyCode) {
            KeyEvent.KEYCODE_BACK, KeyEvent.KEYCODE_VOLUME_UP, KeyEvent.KEYCODE_VOLUME_DOWN, KeyEvent.KEYCODE_VOLUME_MUTE -> false
            else -> true
        }
    }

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

    /**
     * A key with no scan code: the on-screen keyboard's few keys, and the key events some input methods
     * and remapping apps send (Ctrl, the F keys, the arrows). Every key a PC keyboard has, by its key
     * code, as on a US keyboard.
     */
    private fun byKeyCode(code: Int): Int? = when (code) {
        in KeyEvent.KEYCODE_A..KeyEvent.KEYCODE_Z -> 0x04 + code - KeyEvent.KEYCODE_A
        in KeyEvent.KEYCODE_1..KeyEvent.KEYCODE_9 -> 0x1E + code - KeyEvent.KEYCODE_1
        KeyEvent.KEYCODE_0 -> 0x27
        KeyEvent.KEYCODE_ENTER -> USAGE_ENTER
        KeyEvent.KEYCODE_ESCAPE -> 0x29
        KeyEvent.KEYCODE_DEL -> USAGE_BACKSPACE
        KeyEvent.KEYCODE_TAB -> 0x2B
        KeyEvent.KEYCODE_SPACE -> 0x2C
        KeyEvent.KEYCODE_MINUS -> 0x2D
        KeyEvent.KEYCODE_EQUALS -> 0x2E
        KeyEvent.KEYCODE_LEFT_BRACKET -> 0x2F
        KeyEvent.KEYCODE_RIGHT_BRACKET -> 0x30
        KeyEvent.KEYCODE_BACKSLASH -> 0x31
        KeyEvent.KEYCODE_SEMICOLON -> 0x33
        KeyEvent.KEYCODE_APOSTROPHE -> 0x34
        KeyEvent.KEYCODE_GRAVE -> 0x35
        KeyEvent.KEYCODE_COMMA -> 0x36
        KeyEvent.KEYCODE_PERIOD -> 0x37
        KeyEvent.KEYCODE_SLASH -> 0x38
        KeyEvent.KEYCODE_CAPS_LOCK -> 0x39
        in KeyEvent.KEYCODE_F1..KeyEvent.KEYCODE_F12 -> 0x3A + code - KeyEvent.KEYCODE_F1
        KeyEvent.KEYCODE_SYSRQ -> 0x46
        KeyEvent.KEYCODE_SCROLL_LOCK -> 0x47
        KeyEvent.KEYCODE_BREAK -> 0x48
        KeyEvent.KEYCODE_INSERT -> 0x49
        KeyEvent.KEYCODE_MOVE_HOME -> 0x4A
        KeyEvent.KEYCODE_PAGE_UP -> 0x4B
        KeyEvent.KEYCODE_FORWARD_DEL -> USAGE_DELETE
        KeyEvent.KEYCODE_MOVE_END -> 0x4D
        KeyEvent.KEYCODE_PAGE_DOWN -> 0x4E
        KeyEvent.KEYCODE_DPAD_RIGHT -> 0x4F
        KeyEvent.KEYCODE_DPAD_LEFT -> 0x50
        KeyEvent.KEYCODE_DPAD_DOWN -> 0x51
        KeyEvent.KEYCODE_DPAD_UP -> 0x52
        KeyEvent.KEYCODE_NUM_LOCK -> 0x53
        KeyEvent.KEYCODE_NUMPAD_DIVIDE -> 0x54
        KeyEvent.KEYCODE_NUMPAD_MULTIPLY -> 0x55
        KeyEvent.KEYCODE_NUMPAD_SUBTRACT -> 0x56
        KeyEvent.KEYCODE_NUMPAD_ADD -> 0x57
        KeyEvent.KEYCODE_NUMPAD_ENTER -> 0x58
        in KeyEvent.KEYCODE_NUMPAD_1..KeyEvent.KEYCODE_NUMPAD_9 -> 0x59 + code - KeyEvent.KEYCODE_NUMPAD_1
        KeyEvent.KEYCODE_NUMPAD_0 -> 0x62
        KeyEvent.KEYCODE_NUMPAD_DOT -> 0x63
        KeyEvent.KEYCODE_MENU -> 0x65
        KeyEvent.KEYCODE_NUMPAD_EQUALS -> 0x67
        KeyEvent.KEYCODE_CTRL_LEFT -> 0xE0
        KeyEvent.KEYCODE_SHIFT_LEFT -> 0xE1
        KeyEvent.KEYCODE_ALT_LEFT -> 0xE2
        KeyEvent.KEYCODE_META_LEFT -> 0xE3
        KeyEvent.KEYCODE_CTRL_RIGHT -> 0xE4
        KeyEvent.KEYCODE_SHIFT_RIGHT -> 0xE5
        KeyEvent.KEYCODE_ALT_RIGHT -> 0xE6
        KeyEvent.KEYCODE_META_RIGHT -> 0xE7
        else -> null
    }

    private companion object {
        const val USAGE_ENTER = 0x28
        const val USAGE_BACKSPACE = 0x2A
        const val USAGE_DELETE = 0x4C
    }
}
