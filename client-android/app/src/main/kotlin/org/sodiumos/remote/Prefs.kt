// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
package org.sodiumos.remote

import android.content.Context

/**
 * What the app remembers besides the core's own files: the server, how touch works, each computer's joystick and game
 * mode, and the app's language.
 */
class Prefs(context: Context) {
    private val p = context.getSharedPreferences("remote", Context.MODE_PRIVATE)

    data class Server(val url: String, val caPem: String, val token: String)

    /** The rendezvous server (Settings › Server). None: this network and addresses only. */
    var server: Server?
        get() = p.getString("server_url", null)?.let { Server(it, p.getString("server_ca", "")!!, p.getString("server_token", "")!!) }
        set(s) {
            p.edit().apply {
                if (s == null) {
                    remove("server_url"); remove("server_ca"); remove("server_token")
                } else {
                    putString("server_url", s.url); putString("server_ca", s.caPem); putString("server_token", s.token)
                }
            }.apply()
        }

    /** Trackpad (relative, like a laptop's) or touch (the finger is the pointer). */
    var touchMode: TouchInput.Mode
        get() = if (p.getString("touch_mode", "trackpad") == "direct") TouchInput.Mode.Direct else TouchInput.Mode.Trackpad
        set(m) = p.edit().putString("touch_mode", if (m == TouchInput.Mode.Direct) "direct" else "trackpad").apply()

    /** The joystick for one computer: none (the default, so office use sees nothing) or the keys it holds. */
    fun joystick(host: String): Joystick.Keys? =
        p.getString("joystick_$host", null)?.let { v -> Joystick.Keys.entries.firstOrNull { it.pref == v } }

    fun setJoystick(host: String, keys: Joystick.Keys?) =
        p.edit().apply { if (keys == null) remove("joystick_$host") else putString("joystick_$host", keys.pref) }.apply()

    /** Game mode in Settings: for a computer with no choice of its own. Off unless turned on. */
    var gameModeDefault: Boolean
        get() = p.getBoolean("game_mode", false)
        set(v) = p.edit().putBoolean("game_mode", v).apply()

    /** Game mode for one computer (`Msg.GameMode`): its own choice from the stream menu, or Settings' game mode. */
    fun gameMode(host: String): Boolean = p.getBoolean("game_mode_$host", gameModeDefault)

    fun setGameMode(host: String, on: Boolean) = p.edit().putBoolean("game_mode_$host", on).apply()

    /** The app's language on Android 12 and earlier (13 and later keep it themselves): a code of `Language`, or none. */
    var language: String?
        get() = p.getString("language", null)
        set(code) = p.edit().apply { if (code == null) remove("language") else putString("language", code) }.apply()

    /** The first launch asked which language to use (asked once, existing installs included). */
    var languageAsked: Boolean
        get() = p.getBoolean("language_asked", false)
        set(v) = p.edit().putBoolean("language_asked", v).apply()

    /** The stream menu button: the edge it is tucked into (0 none, 1 left, 2 right, 3 top, 4 bottom) and its offset as a fraction of the stream. Top right at first. */
    val menuEdge: Int get() = p.getInt("menu_edge", 0)
    val menuFx: Float get() = p.getFloat("menu_fx", 1f)
    val menuFy: Float get() = p.getFloat("menu_fy", 0f)

    fun setMenuPlace(edge: Int, fx: Float, fy: Float) =
        p.edit().putInt("menu_edge", edge).putFloat("menu_fx", fx).putFloat("menu_fy", fy).apply()
}
