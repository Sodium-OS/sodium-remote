// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
package org.sodiumos.remote

import android.app.Application
import android.content.Context
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.util.Log
import org.sodiumos.remote.core.ClientListener
import org.sodiumos.remote.core.ClientSettings
import org.sodiumos.remote.core.RemoteClient
import org.sodiumos.remote.core.RemoteEvent
import java.util.concurrent.CopyOnWriteArraySet

/**
 * One `RemoteClient` for the app's life. Its events arrive on a Rust thread and are handed to
 * the main thread; video frames never come this way once a stream's `AndroidVideo` takes them.
 */
class App : Application() {
    private val main = Handler(Looper.getMainLooper())
    private val listeners = CopyOnWriteArraySet<(RemoteEvent) -> Unit>()
    private val waiting = mutableListOf<(RemoteClient) -> Unit>()
    private var multicast: WifiManager.MulticastLock? = null
    private var multicastUsers = 0

    @Volatile
    var core: RemoteClient? = null
        private set

    lateinit var prefs: Prefs
        private set

    override fun onCreate() {
        super.onCreate()
        prefs = Prefs(this)
        Language.migrate(this)
        NativeBridge.init(this)
        // The core's start reads the key and opens sockets: off the main thread.
        Thread({
            val c = runCatching { RemoteClient(settings(), DeviceStore(this), Listener()) }
                .onFailure { Log.e(TAG, "the core didn't start", it) }
                .getOrNull()
            main.post {
                core = c
                if (c != null) waiting.forEach { it(c) }
                waiting.clear()
            }
        }, "core-start").start()
    }

    /** Runs `f` on the main thread once the core is up. */
    fun withCore(f: (RemoteClient) -> Unit) {
        core?.let(f) ?: waiting.add(f)
    }

    fun listen(l: (RemoteEvent) -> Unit) = listeners.add(l)
    fun unlisten(l: (RemoteEvent) -> Unit) = listeners.remove(l)

    /**
     * Android drops multicast on Wi-Fi unless an app holds this lock, and mDNS needs it.
     * Held while a screen that looks for computers is open.
     */
    fun multicast(on: Boolean) {
        if (on && multicastUsers++ == 0) {
            val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
            multicast = wifi.createMulticastLock("sodium-remote-mdns").apply {
                setReferenceCounted(false)
                acquire()
            }
        } else if (!on && multicastUsers > 0 && --multicastUsers == 0) {
            multicast?.release()
            multicast = null
        }
    }

    /** The name other computers see: the one the user gave the phone, else its model. */
    fun deviceName(): String =
        Settings.Global.getString(contentResolver, Settings.Global.DEVICE_NAME)?.takeIf { it.isNotBlank() }
            ?: Build.MODEL

    private fun settings(): ClientSettings {
        val server = prefs.server
        return ClientSettings(
            name = deviceName(),
            rendezvous = server != null,
            rendezvousUrl = server?.url ?: "",
            rendezvousCaPem = server?.caPem ?: "",
            rendezvousToken = server?.token ?: "",
            mdns = true,
            fps = 60u,
            lanHints = emptyList(),
            relayOnly = false,
        )
    }

    private inner class Listener : ClientListener {
        override fun onEvent(event: RemoteEvent) {
            main.post { listeners.forEach { it(event) } }
        }
    }

    companion object {
        const val TAG = "SodiumRemote"
        fun of(context: Context) = context.applicationContext as App
    }
}
