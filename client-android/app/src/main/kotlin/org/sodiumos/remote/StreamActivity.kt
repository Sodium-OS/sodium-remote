// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
package org.sodiumos.remote

import android.app.Activity
import android.app.AlertDialog
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.util.Log
import android.view.Gravity
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.ImageButton
import android.widget.PopupMenu
import android.widget.TextView
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import org.sodiumos.remote.android.AndroidVideo
import org.sodiumos.remote.core.ClientDisplay
import org.sodiumos.remote.core.Codec
import org.sodiumos.remote.core.CodecChoice
import org.sodiumos.remote.core.DisconnectReason
import org.sodiumos.remote.core.Hello
import org.sodiumos.remote.core.InputEvent
import org.sodiumos.remote.core.Msg
import org.sodiumos.remote.core.Os
import org.sodiumos.remote.core.RemoteClient
import org.sodiumos.remote.core.RemoteEvent
import org.sodiumos.remote.core.RemoteException
import org.sodiumos.remote.core.StreamFormat
import org.sodiumos.remote.core.StreamSettings
import org.sodiumos.remote.core.UiSize
import org.sodiumos.remote.core.protocolVersion

/**
 * The stream: full screen, the decoder drawing straight into the `SurfaceView` (no copy, no
 * drawing by the app), touch and keys to the computer.
 */
class StreamActivity : Activity(), SurfaceHolder.Callback {
    private val scope = MainScope()
    private lateinit var app: App
    private lateinit var hostId: String
    private lateinit var hostName: String
    private lateinit var root: FrameLayout
    private lateinit var surface: SurfaceView
    private lateinit var status: TextView
    private lateinit var keys: KeyInput
    private lateinit var touch: TouchInput

    private var core: RemoteClient? = null
    private var video: AndroidVideo? = null
    private var codec: Codec? = null
    private var format: StreamFormat? = null
    private var liveResize = false
    private var connected = false
    private var everConnected = false
    private var ended = false
    private val onEvent: (RemoteEvent) -> Unit = { handle(it) }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        app = App.of(this)
        hostId = intent.getStringExtra(EXTRA_ID) ?: return finish()
        hostName = intent.getStringExtra(EXTRA_NAME) ?: ""
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        window.attributes.layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES

        touch = TouchInput(::send).apply { mode = app.prefs.touchMode }
        keys = KeyInput(this, ::send)
        surface = SurfaceView(this).apply {
            holder.addCallback(this@StreamActivity)
            setOnGenericMotionListener { _, e -> touch.onGenericMotion(e) }
        }
        status = TextView(this).apply {
            setTextColor(Color.WHITE)
            textSize = 18f
            gravity = Gravity.CENTER
            text = getString(R.string.connecting_to_card, hostName)
        }
        val menu = ImageButton(this).apply {
            setImageResource(android.R.drawable.ic_menu_more)
            setBackgroundColor(Color.TRANSPARENT)
            alpha = 0.6f
            contentDescription = getString(R.string.settings)
            setOnClickListener { showMenu(it) }
        }
        root = FrameLayout(this).apply {
            setBackgroundColor(Color.BLACK)
            addView(keys, FrameLayout.LayoutParams(1, 1))
            addView(surface, FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT, Gravity.CENTER))
            addView(status, FrameLayout.LayoutParams(FrameLayout.LayoutParams.WRAP_CONTENT, FrameLayout.LayoutParams.WRAP_CONTENT, Gravity.CENTER))
            addView(menu, FrameLayout.LayoutParams(FrameLayout.LayoutParams.WRAP_CONTENT, FrameLayout.LayoutParams.WRAP_CONTENT, Gravity.TOP or Gravity.END))
            addOnLayoutChangeListener { _, l, t, r, b, ol, ot, or_, ob ->
                if (r - l != or_ - ol || b - t != ob - ot) {
                    fit()
                    if (connected && liveResize) core?.sendControl(Msg.Resize(display()))
                }
            }
        }
        setContentView(root)
        hideSystemBars()

        app.listen(onEvent)
        app.withCore { c ->
            core = c
            startIfReady()
        }
    }

    override fun onDestroy() {
        app.unlisten(onEvent)
        stopVideo()
        if (!ended) core?.disconnect()
        scope.cancel()
        super.onDestroy()
    }

    // MARK: the surface

    override fun surfaceCreated(holder: SurfaceHolder) = startIfReady()

    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {}

    /** The decoder must be done with the surface before this returns. */
    override fun surfaceDestroyed(holder: SurfaceHolder) = stopVideo()

    private fun startIfReady() {
        val c = core ?: return
        if (video != null || !surface.holder.surface.isValid) return
        val w = NativeBridge.windowFromSurface(surface.holder.surface)
        if (w == 0L) return
        video = try {
            AndroidVideo(c, w.toULong(), Decoders.picks)
        } catch (e: RemoteException) {
            Log.e(App.TAG, "no video path", e)
            return
        }
        codec?.let { video?.setCodec(it) }
        if (connected) {
            // A new surface after the app was away: the new decoder starts on a keyframe.
            c.sendControl(Msg.KeyframeRequest)
        } else if (!everConnected) {
            connect(false)
        }
    }

    private fun stopVideo() {
        video?.stop()
        video?.close()
        video = null
    }

    // MARK: connecting

    private fun connect(takeover: Boolean) {
        val c = core ?: return
        status.text = getString(R.string.connecting_to_card, hostName)
        status.visibility = View.VISIBLE
        val hello = hello()
        scope.launch {
            try {
                c.connect(hostId, hello, takeover)
            } catch (e: RemoteException) {
                failed(e)
            }
        }
    }

    private fun failed(e: RemoteException) {
        Log.i(App.TAG, "couldn't connect: $e")
        when (e) {
            is RemoteException.Busy -> AlertDialog.Builder(this)
                .setMessage(getString(R.string.in_use_by_take_over, e.by))
                .setPositiveButton(R.string.take_over) { _, _ -> connect(true) }
                .setNegativeButton(R.string.cancel) { _, _ -> finish() }
                .setOnCancelListener { finish() }
                .show()
            is RemoteException.Offline -> end(getString(R.string.isnt_online, hostName))
            else -> end(getString(R.string.couldnt_connect, hostName))
        }
    }

    private fun hello(): Hello {
        // What the phone decodes in hardware; the codec choice stays the computer's (Auto).
        val settings = StreamSettings(
            refreshMhz = 0u,
            uiSize = UiSize.MATCH_MAC,
            codec = CodecChoice.AUTO,
            bandwidthLimitKbps = 0u,
            optimisedLook = true,
        )
        // The protocol names three systems; a phone's keys follow PC conventions, so it says
        // Linux, and the flavor says what it really is (until a version adds Android and iOS).
        return Hello(
            version = protocolVersion(),
            name = "",
            display = display(),
            decode = Decoders.support(),
            settings = settings,
            clientOs = Os.LINUX,
            clientOsFlavor = "android",
        )
    }

    /** The stream the phone asks for: its whole screen, in pixels. */
    private fun display(): ClientDisplay {
        // Android 10 has no WindowMetrics: the display's real size is the same thing here.
        @Suppress("DEPRECATION")
        val screen = windowManager.defaultDisplay
        val real = android.util.DisplayMetrics().also { @Suppress("DEPRECATION") screen.getRealMetrics(it) }
        val w = if (root.width > 0) root.width else real.widthPixels
        val h = if (root.height > 0) root.height else real.heightPixels
        val density = resources.displayMetrics.density
        return ClientDisplay(
            width = w.coerceAtLeast(64).toUInt(),
            height = h.coerceAtLeast(64).toUInt(),
            // A phone held at arm's length shows a desktop well at about 60% of its own UI
            // density; the computer snaps this to a scale it offers.
            pixelsPerPoint = (density * 0.6f).coerceAtLeast(1f),
            refreshMhz = (screen.refreshRate * 1000).toUInt(),
            fullscreen = true,
            displayWidth = real.widthPixels.toUInt(),
            displayHeight = real.heightPixels.toUInt(),
        )
    }

    // MARK: events

    private fun handle(e: RemoteEvent) {
        when (e) {
            is RemoteEvent.Connected -> {
                if (everConnected) video?.reconnected()
                connected = true
                everConnected = true
            }
            is RemoteEvent.Control -> onControl(e.msg)
            is RemoteEvent.Reconnecting -> {
                connected = false
                status.text = getString(R.string.reconnecting)
                status.visibility = View.VISIBLE
            }
            is RemoteEvent.Disconnected -> {
                connected = false
                end(
                    when (e.reason) {
                        is DisconnectReason.EndedAtComputer -> getString(R.string.ended_at_computer)
                        is DisconnectReason.User -> return finish()
                        else -> getString(R.string.disconnected)
                    }
                )
            }
            else -> {}
        }
    }

    private fun onControl(m: Msg) {
        when (m) {
            is Msg.Welcome -> {
                liveResize = m.v1.liveResize
                setFormat(m.v1.format)
                status.visibility = View.GONE
            }
            is Msg.Format -> setFormat(m.v1)
            else -> {}
        }
    }

    private fun setFormat(f: StreamFormat) {
        format = f
        codec = f.codec
        video?.setCodec(f.codec)
        fit()
    }

    /**
     * The surface at the stream's aspect, centred: the decoder scales to the surface, so this is
     * what keeps the picture from stretching (bars where the computer's display has another shape).
     */
    private fun fit() {
        val f = format ?: return
        val rw = root.width
        val rh = root.height
        if (rw == 0 || rh == 0 || f.width == 0u || f.height == 0u) return
        val sw = f.width.toDouble()
        val sh = f.height.toDouble()
        val k = minOf(rw / sw, rh / sh)
        val lp = surface.layoutParams as FrameLayout.LayoutParams
        lp.width = (sw * k).toInt()
        lp.height = (sh * k).toInt()
        lp.gravity = Gravity.CENTER
        surface.layoutParams = lp
        touch.scale = 1.0 / k
    }

    private fun end(message: String) {
        ended = true
        stopVideo()
        status.text = message
        status.visibility = View.VISIBLE
        status.setOnClickListener { finish() }
    }

    // MARK: input

    private fun send(e: InputEvent) {
        if (connected) core?.sendInput(e)
    }

    override fun dispatchTouchEvent(e: MotionEvent): Boolean {
        // Menu button and the end card take their taps; everything else is the computer's.
        if (ended || !connected) return super.dispatchTouchEvent(e)
        val menuHit = root.getChildAt(3).let { e.x >= it.left && e.x < it.right && e.y >= it.top && e.y < it.bottom }
        if (menuHit) return super.dispatchTouchEvent(e)
        if (e.actionMasked == MotionEvent.ACTION_DOWN) {
            // Each move as it happens, not batched to the next frame.
            surface.requestUnbufferedDispatch(e)
        }
        val local = MotionEvent.obtain(e).apply { offsetLocation(-surface.left.toFloat(), -surface.top.toFloat()) }
        touch.onTouch(local)
        local.recycle()
        return true
    }

    override fun dispatchKeyEvent(e: KeyEvent): Boolean {
        when (e.keyCode) {
            KeyEvent.KEYCODE_BACK, KeyEvent.KEYCODE_VOLUME_UP, KeyEvent.KEYCODE_VOLUME_DOWN, KeyEvent.KEYCODE_VOLUME_MUTE ->
                return super.dispatchKeyEvent(e)
        }
        if (connected && keys.key(e)) return true
        return super.dispatchKeyEvent(e)
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) hideSystemBars() else send(InputEvent.ReleaseAll)
    }

    private fun showMenu(anchor: View) {
        PopupMenu(this, anchor).apply {
            menu.add(0, 1, 0, R.string.keyboard)
            menu.add(1, 2, 1, R.string.touch_trackpad).isChecked = touch.mode == TouchInput.Mode.Trackpad
            menu.add(1, 3, 2, R.string.touch_direct).isChecked = touch.mode == TouchInput.Mode.Direct
            menu.setGroupCheckable(1, true, true)
            menu.add(2, 4, 3, R.string.disconnect)
            setOnMenuItemClickListener {
                when (it.itemId) {
                    1 -> keys.showKeyboard()
                    2 -> setMode(TouchInput.Mode.Trackpad)
                    3 -> setMode(TouchInput.Mode.Direct)
                    4 -> finish()
                }
                true
            }
        }.show()
    }

    private fun setMode(m: TouchInput.Mode) {
        touch.mode = m
        app.prefs.touchMode = m
    }

    private fun hideSystemBars() {
        if (Build.VERSION.SDK_INT >= 30) {
            window.insetsController?.apply {
                hide(WindowInsets.Type.systemBars())
                systemBarsBehavior = WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            }
        } else {
            @Suppress("DEPRECATION")
            window.decorView.systemUiVisibility = View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY or View.SYSTEM_UI_FLAG_FULLSCREEN or
                View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or View.SYSTEM_UI_FLAG_LAYOUT_STABLE or
                View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
        }
    }

    companion object {
        private const val EXTRA_ID = "host"
        private const val EXTRA_NAME = "name"

        fun start(context: Context, id: String, name: String) {
            context.startActivity(Intent(context, StreamActivity::class.java).putExtra(EXTRA_ID, id).putExtra(EXTRA_NAME, name))
        }
    }
}
