// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
package org.sodiumos.remote

import android.app.Activity
import android.app.AlertDialog
import android.os.Bundle
import android.text.InputFilter
import android.text.InputType
import android.view.Gravity
import android.view.Menu
import android.view.MenuItem
import android.view.View
import android.view.ViewGroup
import android.widget.BaseAdapter
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ListView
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
import org.sodiumos.remote.core.PairingHost
import org.sodiumos.remote.core.RemoteClient
import org.sodiumos.remote.core.RemoteEvent
import org.sodiumos.remote.core.RemoteException
import org.sodiumos.remote.core.parseServerLink

/** The paired computers: tap one to stream it; pair a new one or set the server from the menu. */
class MainActivity : Activity() {
    private val scope = MainScope()
    private lateinit var app: App
    private lateinit var list: ListView
    private lateinit var empty: TextView
    private var core: RemoteClient? = null
    private var hosts: List<Device> = emptyList()
    private var presence: Map<String, HostPresence> = emptyMap()
    private var refresher: Job? = null
    private val onEvent: (RemoteEvent) -> Unit = { e ->
        if (e is RemoteEvent.Presence || e is RemoteEvent.Revoked) refresh()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        app = App.of(this)
        title = getString(R.string.computers)
        list = ListView(this).apply {
            adapter = Hosts()
            setOnItemClickListener { _, _, i, _ -> hosts.getOrNull(i)?.let { StreamActivity.start(this@MainActivity, it.id, it.name) } }
            setOnItemLongClickListener { _, _, i, _ ->
                hosts.getOrNull(i)?.let { confirmForget(it) }
                true
            }
        }
        empty = TextView(this).apply {
            text = getString(R.string.no_computers)
            textSize = 18f
            gravity = Gravity.CENTER
        }
        setContentView(LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            addView(empty, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = 96 })
            addView(list, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))
        })
        app.listen(onEvent)
        app.withCore { core = it; refresh() }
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
        app.unlisten(onEvent)
        scope.cancel()
        super.onDestroy()
    }

    override fun onCreateOptionsMenu(menu: Menu): Boolean {
        menu.add(0, 1, 0, R.string.pair_computer_menu).setShowAsAction(MenuItem.SHOW_AS_ACTION_IF_ROOM)
        menu.add(0, 2, 1, R.string.server_settings)
        return true
    }

    override fun onOptionsItemSelected(item: MenuItem): Boolean {
        when (item.itemId) {
            1 -> findPairing()
            2 -> serverSettings()
            else -> return super.onOptionsItemSelected(item)
        }
        return true
    }

    private fun refresh() {
        val c = core ?: return
        hosts = c.paired().sortedBy { it.name.lowercase() }
        scope.launch {
            presence = c.presence().associateBy { it.host }
            (list.adapter as BaseAdapter).notifyDataSetChanged()
        }
        empty.visibility = if (hosts.isEmpty()) View.VISIBLE else View.GONE
        (list.adapter as BaseAdapter).notifyDataSetChanged()
    }

    private inner class Hosts : BaseAdapter() {
        override fun getCount() = hosts.size
        override fun getItem(i: Int) = hosts[i]
        override fun getItemId(i: Int) = i.toLong()
        override fun getView(i: Int, convert: View?, parent: ViewGroup): View {
            val v = convert ?: layoutInflater.inflate(android.R.layout.simple_list_item_2, parent, false)
            val d = hosts[i]
            val p = presence[d.id]
            v.findViewById<TextView>(android.R.id.text1)!!.text = d.name
            v.findViewById<TextView>(android.R.id.text2)!!.text = getString(
                when {
                    p?.asleepSince != null -> R.string.asleep
                    p?.online == true -> R.string.online
                    else -> R.string.offline
                }
            )
            return v
        }
    }

    private fun confirmForget(d: Device) {
        AlertDialog.Builder(this)
            .setMessage(getString(R.string.forget_q, d.name))
            .setPositiveButton(R.string.forget) { _, _ ->
                runCatching { core?.forget(d.id) }
                refresh()
            }
            .setNegativeButton(R.string.cancel, null)
            .show()
    }

    // MARK: pairing

    /** Computers with a pairing code open, on this network and through the server. */
    private fun findPairing() {
        val c = core ?: return
        val waiting = AlertDialog.Builder(this)
            .setMessage(R.string.checking)
            .setNegativeButton(R.string.cancel, null)
            .show()
        val job = scope.launch {
            val found = try {
                c.discoverPairing(3_000u)
            } catch (e: RemoteException) {
                waiting.dismiss()
                return@launch message(errorText(e))
            }
            waiting.dismiss()
            when (found.size) {
                0 -> AlertDialog.Builder(this@MainActivity)
                    .setTitle(R.string.no_pairing_open)
                    .setMessage(R.string.pair_how)
                    .setPositiveButton(R.string.try_again) { _, _ -> findPairing() }
                    .setNegativeButton(R.string.cancel, null)
                    .show()
                1 -> askCode(found[0])
                else -> AlertDialog.Builder(this@MainActivity)
                    .setTitle(R.string.pair_computer)
                    .setItems(found.map { it.name }.toTypedArray()) { _, i -> askCode(found[i]) }
                    .setNegativeButton(R.string.cancel, null)
                    .show()
            }
        }
        waiting.setOnDismissListener { if (job.isActive) job.cancel() }
    }

    private fun askCode(host: PairingHost) {
        val field = EditText(this).apply {
            inputType = InputType.TYPE_CLASS_NUMBER
            filters = arrayOf(InputFilter.LengthFilter(6))
            gravity = Gravity.CENTER
            textSize = 28f
        }
        AlertDialog.Builder(this)
            .setTitle(host.name)
            .setMessage(R.string.type_code)
            .setView(field)
            .setPositiveButton(R.string.add) { _, _ -> pair(host, field.text.toString()) }
            .setNegativeButton(R.string.cancel, null)
            .show()
        field.requestFocus()
    }

    private fun pair(host: PairingHost, code: String) {
        val c = core ?: return
        scope.launch {
            try {
                val d = c.pair(host, code)
                Toast.makeText(this@MainActivity, getString(R.string.is_paired, d.name), Toast.LENGTH_SHORT).show()
                refresh()
            } catch (e: RemoteException) {
                message(errorText(e))
            }
        }
    }

    private fun errorText(e: RemoteException): String = getString(
        when (e) {
            is RemoteException.WrongCode -> R.string.code_mismatch
            is RemoteException.PairingClosed -> R.string.pairing_closed
            is RemoteException.ServerBusy -> R.string.server_busy
            else -> R.string.no_pairing_open
        }
    )

    private fun message(text: String) {
        AlertDialog.Builder(this).setMessage(text).setPositiveButton(android.R.string.ok, null).show()
    }

    // MARK: server

    /** Settings › Server: a link from whoever runs the server, or none (this network only). */
    private fun serverSettings() {
        val field = EditText(this).apply {
            hint = "sodium-remote://server?…"
            setSingleLine()
            setText(app.prefs.server?.url ?: "")
        }
        AlertDialog.Builder(this)
            .setTitle(R.string.server_link)
            .setMessage(R.string.paste_link)
            .setView(field)
            .setPositiveButton(R.string.add_server) { _, _ -> addServer(field.text.toString().trim()) }
            .setNeutralButton(R.string.no_server) { _, _ ->
                app.prefs.server = null
                restartNote()
            }
            .setNegativeButton(R.string.cancel, null)
            .show()
    }

    private fun addServer(link: String) {
        val info = try {
            parseServerLink(link)
        } catch (e: RemoteException) {
            return message(getString(R.string.not_a_link))
        }
        val save = {
            app.prefs.server = Prefs.Server(info.url, info.caPem, info.token)
            restartNote()
        }
        if (info.official) return save()
        // Someone else's server: say what it can see, and that its certificate is trusted for it alone.
        val text = if (info.caPem.isEmpty()) getString(R.string.only_trusted_server)
        else getString(R.string.only_trusted_server) + "\n\n" + getString(R.string.trust_certificate)
        AlertDialog.Builder(this)
            .setTitle(info.label)
            .setMessage(text)
            .setPositiveButton(R.string.add_server) { _, _ -> save() }
            .setNegativeButton(R.string.cancel, null)
            .show()
    }

    /** The core reads the server when it starts, so the new one applies from the app's next start. */
    private fun restartNote() {
        Toast.makeText(this, R.string.server_next_time, Toast.LENGTH_LONG).show()
    }
}
