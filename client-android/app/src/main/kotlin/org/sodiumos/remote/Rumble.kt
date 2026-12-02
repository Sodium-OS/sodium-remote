// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
package org.sodiumos.remote

import android.content.Context
import android.media.AudioAttributes
import android.os.Build
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager

/**
 * The phone's own motor for the joystick's virtual pad (Controller): when a game rumbles that pad, the computer
 * sends `Msg.PadRumble` and the phone buzzes with it, as a controller in the hand would (the Mac app's Rumbler for
 * a real controller, the same mapping).
 *
 * A phone has one motor where a pad has two, so the stronger of the two sets the strength. A rumble lasts until the
 * next one, as on the pad: the buzz repeats until the game sets it still, the session ends or the stick leaves
 * Controller mode. From Android 13 it counts as physical emulation (a game's feel), which follows the phone's
 * vibration strength for touch and hardware feedback; media vibration, often off, doesn't silence it.
 */
class Rumble(context: Context) {
    private val vibrator: Vibrator? = (
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            context.getSystemService(VibratorManager::class.java)?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            context.getSystemService(Vibrator::class.java)
        }
    )?.takeIf { it.hasVibrator() }

    /** The strength now buzzing, 1 to 255, or 0 when still. */
    private var playing = 0

    /** The pad's motors, 0 to 65535 each, 0 = still. */
    fun set(low: UShort, high: UShort) {
        val v = vibrator ?: return
        val strong = maxOf(low.toInt(), high.toInt())
        val amp = if (strong == 0) 0 else (strong * 255 / 65535).coerceIn(1, 255)
        if (amp == playing) return
        playing = amp
        if (amp == 0) {
            v.cancel()
            return
        }
        // One second at the strength, repeated: a phone without strength control buzzes at its own.
        val level = if (v.hasAmplitudeControl()) amp else VibrationEffect.DEFAULT_AMPLITUDE
        val effect = VibrationEffect.createWaveform(longArrayOf(1000), intArrayOf(level), 0)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            v.vibrate(effect, VibrationAttributes.createForUsage(VibrationAttributes.USAGE_PHYSICAL_EMULATION))
        } else {
            @Suppress("DEPRECATION")
            v.vibrate(effect, AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_GAME).build())
        }
    }

    /** Still, now: the session ended, the app went away or the stick isn't a pad any more. */
    fun stop() = set(0u, 0u)
}
