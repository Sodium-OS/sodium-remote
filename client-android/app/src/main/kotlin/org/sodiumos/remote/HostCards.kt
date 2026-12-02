// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
package org.sodiumos.remote

import android.content.Context
import android.text.format.DateFormat
import android.text.format.DateUtils
import org.sodiumos.remote.core.Device
import org.sodiumos.remote.core.HostPresence
import org.sodiumos.remote.core.deviceCode
import java.util.Calendar
import java.util.Date

/** A paired computer's state on its row or card (the Mac's RemoteKit `HostState`). */
sealed class HostState {
    object Online : HostState()
    object Offline : HostState()
    object Connecting : HostState()
    data class Asleep(val since: Long) : HostState()
}

/** A paired computer as its row or card shows it: the Mac's card, without the picture this device doesn't keep. */
data class HostCard(val id: String, val name: String, val code: String, val state: HostState, val line: String) {
    companion object {
        /** The state and the second line as the Mac works them out (RemoteKit's `HostLine.line`). */
        fun make(c: Context, d: Device, p: HostPresence?, connecting: Boolean, now: Long = System.currentTimeMillis()): HostCard {
            val state = when {
                connecting -> HostState.Connecting
                p?.asleepSince != null -> HostState.Asleep(p.asleepSince!!.toLong() * 1000)
                p?.online == true || p?.onLan == true -> HostState.Online
                else -> HostState.Offline
            }
            val connected = d.lastConnected?.let { it.toLong() * 1000 }
            val seen = p?.lastSeen?.let { it.toLong() * 1000 }
            val line = when (state) {
                HostState.Online -> connected?.let { c.getString(R.string.line_last_connected, HostLine.time(c, it, now)) }
                    ?: c.getString(R.string.line_not_connected)
                is HostState.Asleep -> c.getString(R.string.line_asleep_since, HostLine.timeShort(c, state.since, now))
                HostState.Offline -> seen?.let { c.getString(R.string.line_last_seen, HostLine.ago(it, now)) }
                    ?: c.getString(R.string.offline)
                HostState.Connecting -> c.getString(R.string.line_finding_path)
            }
            return HostCard(d.id, d.name, deviceCode(d.id), state, line)
        }
    }
}

/** The Mac's ways of saying when (RemoteKit's `HostLine`), in the phone's language and its 12- or 24-hour clock. */
object HostLine {
    private fun sameDay(a: Long, b: Long): Boolean {
        val x = Calendar.getInstance().apply { timeInMillis = a }
        val y = Calendar.getInstance().apply { timeInMillis = b }
        return x.get(Calendar.YEAR) == y.get(Calendar.YEAR) && x.get(Calendar.DAY_OF_YEAR) == y.get(Calendar.DAY_OF_YEAR)
    }

    private fun clock(c: Context, t: Long): String = DateFormat.getTimeFormat(c).format(Date(t))

    /** "today, 09:12", "yesterday, 18:40", "3 Nov, 10:02". */
    fun time(c: Context, t: Long, now: Long): String = when {
        sameDay(t, now) -> c.getString(R.string.today_at, clock(c, t))
        sameDay(t, now - DateUtils.DAY_IN_MILLIS) -> c.getString(R.string.yesterday_at, clock(c, t))
        else -> DateUtils.formatDateTime(c, t, DateUtils.FORMAT_SHOW_DATE or DateUtils.FORMAT_NO_YEAR or
            DateUtils.FORMAT_ABBREV_MONTH or DateUtils.FORMAT_SHOW_TIME)
    }

    /** The same, but only the time of day when it is today. */
    fun timeShort(c: Context, t: Long, now: Long): String = if (sameDay(t, now)) clock(c, t) else time(c, t, now)

    /** "3 weeks ago". */
    fun ago(t: Long, now: Long): String =
        DateUtils.getRelativeTimeSpanString(t, now, DateUtils.MINUTE_IN_MILLIS).toString()
}
