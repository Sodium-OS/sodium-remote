// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
package org.sodiumos.remote

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Rect
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.Gravity
import android.view.InputDevice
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
import android.widget.ImageView
import android.widget.PopupMenu
import android.widget.Toast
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
 * The stream: the decoder drawing straight into the `SurfaceView` (no copy, no drawing by the app), touch and keys to
 * the computer. Either way up: the picture is fitted with its shape kept, clear of the camera cutout and above the
 * on-screen keyboard, with the letterbox colour round it. The Mac's and the iOS app's cards say what's happening.
 *
 * Touch lands on a layer over the picture; the joystick (games, off unless chosen for this computer) sits above it,
 * sized to its corner, and the layout splits fingers between the two, so one thumb walks while the other aims. As a
 * controller, the stick has the pad's A, B, X and Y in the other corner, and the phone buzzes when the game rumbles.
 */
class StreamActivity : Activity(), SurfaceHolder.Callback {
    private val scope = MainScope()
    private val main = Handler(Looper.getMainLooper())
    private lateinit var app: App
    private lateinit var kit: Kit
    private lateinit var hostId: String
    private lateinit var hostName: String
    /** `Welcome.features` (null before the first `Welcome`), and whether the joystick's controller was checked against it. */
    private var hostFeatures: UInt? = null
    private var padsChecked = false
    private lateinit var root: FrameLayout
    private lateinit var surface: SurfaceView
    private lateinit var overlay: StreamOverlay
    private lateinit var menuButton: ImageButton
    private lateinit var keys: KeyInput
    private lateinit var touch: TouchInput
    private lateinit var touchLayer: View
    private lateinit var joystick: Joystick
    private lateinit var padButtons: PadButtons
    private lateinit var rumble: Rumble

    private var core: RemoteClient? = null
    private var video: AndroidVideo? = null
    private var codec: Codec? = null
    private var format: StreamFormat? = null
    private var insets = Insets(Rect(), Rect(), 0)
    private var liveResize = false
    private var connecting = false
    private var connected = false
    private var everConnected = false
    /** The app stopped the session itself (a card is up, or it's leaving): its Disconnected is no news. */
    private var ended = false
    private var sentDisplay: ClientDisplay? = null
    /** Game mode for this computer: said to it after every Welcome while on (it forgets at each connection). */
    private var gameMode = false
    private val onEvent: (RemoteEvent) -> Unit = { handle(it) }
    private val showConnecting = Runnable { if (!connected && !ended) show(StreamCard.Connecting) }

    override fun attachBaseContext(base: Context) {
        super.attachBaseContext(Language.wrap(base))
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        app = App.of(this)
        kit = Kit(this)
        hostId = intent.getStringExtra(EXTRA_ID) ?: return finish()
        hostName = intent.getStringExtra(EXTRA_NAME) ?: ""
        gameMode = app.prefs.gameMode(hostId)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        window.edgeToEdge()

        touch = TouchInput(::send).apply { mode = app.prefs.touchMode }
        keys = KeyInput(this, ::send)
        surface = SurfaceView(this).apply {
            holder.addCallback(this@StreamActivity)
            setOnGenericMotionListener { _, e -> touch.onGenericMotion(e) }
        }
        touchLayer = object : View(this) {
            override fun onTouchEvent(e: MotionEvent) = streamTouch(this, e)
        }
        joystick = Joystick(this) { e ->
            send(e)
            if (e is InputEvent.Pad) checkPads()
        }.apply { visibility = View.GONE }
        padButtons = PadButtons(this, joystick).apply { visibility = View.GONE }
        rumble = Rumble(this)
        menuButton = ImageButton(this).apply {
            scaleType = ImageView.ScaleType.CENTER
            contentDescription = getString(R.string.more_for, hostName)
            tooltipText = contentDescription
            setOnClickListener { showMenu(it) }
            visibility = View.GONE
        }
        overlay = StreamOverlay(this, hostName).apply {
            close = { leave() }
            retry = { retry(false) }
            takeOver = { retry(true) }
        }
        root = FrameLayout(this).apply {
            addView(keys, FrameLayout.LayoutParams(1, 1))
            addView(surface, FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT))
            addView(touchLayer, FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT))
            addView(joystick, FrameLayout.LayoutParams(0, 0, Gravity.TOP or Gravity.LEFT))
            addView(padButtons, FrameLayout.LayoutParams(0, 0, Gravity.TOP or Gravity.LEFT))
            addView(menuButton, FrameLayout.LayoutParams(kit.dp(44), kit.dp(44), Gravity.TOP or Gravity.END))
            addView(this@StreamActivity.overlay, FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT))
            addOnLayoutChangeListener { _, l, t, r, b, ol, ot, or_, ob ->
                if (r - l != or_ - ol || b - t != ob - ot) layoutChanged()
            }
            onInsets {
                insets = it
                layoutChanged()
            }
        }
        style()
        setContentView(root)
        hideSystemBars()

        app.listen(onEvent)
        app.withCore { c ->
            core = c
            startVideo()
        }
    }

    override fun onDestroy() {
        KeyCapture.set(this, false)
        app.unlisten(onEvent)
        main.removeCallbacks(showConnecting)
        stopVideo()
        rumble.stop()
        if (!ended) core?.disconnect()
        scope.cancel()
        super.onDestroy()
    }

    /** Turning the device and dark mode don't restart the stream: the colours and the layout follow. */
    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        style()
        overlay.restyle()
        layoutChanged()
    }

    private fun style() {
        root.setBackgroundColor(kit.color(R.color.letterbox))
        // The Mac's HUD button: a small glass capsule over the picture.
        menuButton.background = kit.pressable(kit.round(R.color.hud_glass, 22, R.color.glass_border), 22)
        menuButton.setImageDrawable(getDrawable(R.drawable.ic_more)!!.mutate().also { it.setTint(kit.color(R.color.icon)) })
    }

    // MARK: the surface

    override fun surfaceCreated(holder: SurfaceHolder) = startVideo()

    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {}

    /** The decoder must be done with the surface before this returns. */
    override fun surfaceDestroyed(holder: SurfaceHolder) = stopVideo()

    /** The decoder on the surface, once both are there; the first time, the session too. */
    private fun startVideo() {
        val c = core ?: return
        if (video == null) {
            if (!surface.holder.surface.isValid) return
            val w = NativeBridge.windowFromSurface(surface.holder.surface)
            if (w == 0L) return
            video = try {
                AndroidVideo(c, w.toULong(), Decoders.picks)
            } catch (e: RemoteException) {
                Log.e(App.TAG, "no video path", e)
                stop(StreamCard.Ended(getString(R.string.cant_show_stream), null, getString(R.string.try_again)))
                return
            }
            codec?.let { video?.setCodec(it) }
            if (connected) {
                // A new surface after the app was away: the new decoder starts on a keyframe.
                c.sendControl(Msg.KeyframeRequest)
                return
            }
        }
        if (!everConnected && !connecting && !ended) connect(false)
    }

    private fun stopVideo() {
        video?.stop()
        video?.close()
        video = null
    }

    // MARK: connecting

    private fun connect(takeover: Boolean) {
        val c = core ?: return
        connecting = true
        // The card only if it takes a while: on the same network the picture is usually there first.
        main.removeCallbacks(showConnecting)
        main.postDelayed(showConnecting, 600)
        val hello = hello()
        sentDisplay = hello.display
        scope.launch {
            try {
                c.connect(hostId, hello, takeover)
                connecting = false
            } catch (e: RemoteException) {
                connecting = false
                connectFailed(e)
            }
        }
    }

    private fun connectFailed(e: RemoteException) {
        if (ended) return
        Log.i(App.TAG, "couldn't connect: $e")
        val title = getString(R.string.couldnt_connect, hostName)
        stop(
            when (e) {
                is RemoteException.Busy -> StreamCard.AskTakeover(e.by)
                is RemoteException.Offline -> StreamCard.Offline
                is RemoteException.Failed -> StreamCard.Ended(title, e.detail, getString(R.string.try_again))
                else -> StreamCard.Ended(title, null, getString(R.string.try_again))
            }
        )
    }

    /** The session ends here and the card says why; the decoder stays for a retry. */
    private fun stop(card: StreamCard) {
        // Nothing left held down on the computer, and the phone still.
        joystick.release()
        padButtons.release()
        rumble.stop()
        send(InputEvent.ReleaseAll)
        ended = true
        if (connected || connecting) core?.disconnect()
        connected = false
        keys.hideKeyboard()
        show(card)
    }

    private fun show(card: StreamCard?) {
        main.removeCallbacks(showConnecting)
        overlay.card = card
        updateMenu()
    }

    /** The menu button only over the picture, not under a card; the joystick too, and not over the keyboard. */
    private fun updateMenu() {
        menuButton.visibility = if (overlay.card == null && connected) View.VISIBLE else View.GONE
        val keys = app.prefs.joystick(hostId)
        if (keys != null) {
            joystick.keys = keys
        } else if (joystick.keys == Joystick.Keys.Controller) {
            // Off after Controller: the stick unplugs its pad from the computer.
            joystick.keys = Joystick.Keys.Wasd
        }
        val shown = keys != null && overlay.card == null && connected && insets.ime == 0
        joystick.visibility = if (shown) View.VISIBLE else View.GONE
        // Controller: the pad's A, B, X and Y on the right, and the phone buzzes with the game.
        val pad = shown && keys == Joystick.Keys.Controller
        padButtons.visibility = if (pad) View.VISIBLE else View.GONE
        if (!pad) rumble.stop()
    }

    /** A card's Try now, Reconnect or Take over: a new session on the same screen. */
    private fun retry(takeover: Boolean) {
        if (!ended) core?.disconnect()
        ended = false
        connected = false
        show(null)
        if (video == null) startVideo()
        if (video != null) connect(takeover)
    }

    /** Close or Disconnect: back to the list (leaving ends the session, in onDestroy). */
    private fun leave() = finish()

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

    /**
     * The stream the phone asks for: its screen in pixels, either way up, less the camera cutout. Not less the
     * keyboard: the computer's desktop shouldn't change shape each time it comes up.
     */
    private fun display(): ClientDisplay {
        // Android 10 has no WindowMetrics: the display's real size is the same thing here.
        @Suppress("DEPRECATION")
        val screen = windowManager.defaultDisplay
        val real = android.util.DisplayMetrics().also { @Suppress("DEPRECATION") screen.getRealMetrics(it) }
        val cut = insets.cutout
        val w = (if (root.width > 0) root.width else real.widthPixels) - cut.left - cut.right
        val h = (if (root.height > 0) root.height else real.heightPixels) - cut.top - cut.bottom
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

    /** The screen turned, the keyboard came or went, or the window changed size. */
    private fun layoutChanged() {
        fit()
        val lp = menuButton.layoutParams as FrameLayout.LayoutParams
        lp.topMargin = kit.dp(8) + insets.cutout.top
        val rtl = root.layoutDirection == View.LAYOUT_DIRECTION_RTL
        lp.marginEnd = kit.dp(8) + if (rtl) insets.cutout.left else insets.cutout.right
        menuButton.layoutParams = lp
        placeJoystick()
        if (connected && liveResize) {
            val d = display()
            if (d != sentDisplay) {
                sentDisplay = d
                core?.sendControl(Msg.Resize(d))
            }
        }
    }

    /**
     * The joystick's corner: the bottom left of what's clear of the cutout and the keyboard, not of the picture; the
     * pad's buttons in the bottom right.
     */
    private fun placeJoystick() {
        val cut = insets.cutout
        val area = Rect(cut.left, cut.top, root.width - cut.right, root.height - maxOf(cut.bottom, insets.ime))
        if (area.width() > 0 && area.height() > 0) {
            joystick.place(minOf(root.width, root.height))
            val z = joystick.zone(area)
            val lp = joystick.layoutParams as FrameLayout.LayoutParams
            lp.width = z.width()
            lp.height = z.height()
            lp.leftMargin = z.left
            lp.topMargin = z.top
            joystick.layoutParams = lp
            val b = padButtons.zone(area, minOf(root.width, root.height))
            val bp = padButtons.layoutParams as FrameLayout.LayoutParams
            bp.width = b.width()
            bp.height = b.height()
            bp.leftMargin = b.left
            bp.topMargin = b.top
            padButtons.layoutParams = bp
        }
        updateMenu()
    }

    // MARK: events

    private fun handle(e: RemoteEvent) {
        when (e) {
            is RemoteEvent.Connected -> {
                if (ended) return
                if (everConnected) video?.reconnected()
                connected = true
                everConnected = true
                KeyCapture.set(this, true)
                updateMenu()
            }
            is RemoteEvent.Control -> if (!ended) onControl(e.msg)
            is RemoteEvent.Reconnecting -> {
                if (ended) return
                connected = false
                show(StreamCard.Connecting)
            }
            is RemoteEvent.Disconnected -> {
                if (ended) return
                connected = false
                onDisconnected(e.reason)
            }
            else -> {}
        }
    }

    /** The Mac's end cards (client-mac Remote/Support.swift), in the words that don't name a Mac, as on iOS. */
    private fun onDisconnected(r: DisconnectReason) {
        val reconnect = getString(R.string.reconnect)
        val disconnected = getString(R.string.disconnected)
        stop(
            when (r) {
                is DisconnectReason.User -> return finish()
                is DisconnectReason.HoldExpired -> StreamCard.Ended(disconnected, getString(R.string.hold_ended, hostName), reconnect)
                is DisconnectReason.HostShutdown -> StreamCard.Ended(disconnected, getString(R.string.remote_stopped, hostName), reconnect)
                is DisconnectReason.HostSleeping -> StreamCard.Ended(getString(R.string.went_to_sleep, hostName), null, reconnect)
                is DisconnectReason.EndedAtComputer ->
                    StreamCard.Ended(getString(R.string.ended_at_computer), getString(R.string.typed_password, hostName), reconnect)
                is DisconnectReason.HostLocked ->
                    StreamCard.Ended(getString(R.string.is_locked, hostName), getString(R.string.unlock_then), reconnect)
                is DisconnectReason.Error -> StreamCard.Ended(disconnected, r.v1, reconnect)
                is DisconnectReason.TakenOver -> StreamCard.TakenOver(r.by)
                is DisconnectReason.ControlOff -> StreamCard.Ended(getString(R.string.not_allowing_control, hostName),
                    getString(R.string.allow_control), getString(R.string.try_again))
                else -> StreamCard.Ended(disconnected, null, reconnect)
            }
        )
    }

    private fun onControl(m: Msg) {
        when (m) {
            is Msg.Welcome -> {
                if (hostFeatures != m.v1.features) padsChecked = false
                hostFeatures = m.v1.features
                liveResize = m.v1.liveResize
                if (gameMode) core?.sendControl(Msg.GameMode(true))
                setFormat(m.v1.format)
                show(null)
                // The screen may have turned while the computer answered.
                layoutChanged()
            }
            is Msg.Format -> setFormat(m.v1)
            // A game rumbling the joystick's pad (not a controller of the computer's own).
            is Msg.PadRumble -> if (m.id == Joystick.PAD_ID && padButtons.visibility == View.VISIBLE) rumble.set(m.low, m.high)
            else -> {}
        }
    }

    /** The joystick's controller is in use: if the computer can't take it, a toast says why, once. */
    private fun checkPads() {
        val have = hostFeatures ?: return
        if (padsChecked) return
        padsChecked = true
        if ((have and HostFeature.PADS) != 0u) return
        val text = if ((have and HostFeature.LISTED) == 0u) getString(R.string.pads_need_update, hostName)
            else getString(R.string.pads_not_here, hostName)
        Toast.makeText(this, text, Toast.LENGTH_LONG).show()
    }

    private fun setFormat(f: StreamFormat) {
        format = f
        codec = f.codec
        video?.setCodec(f.codec)
        fit()
    }

    /**
     * The surface at the stream's aspect, centred in what's clear of the cutout and the keyboard: the decoder scales
     * to the surface, so this is what keeps the picture from stretching (bars where the computer's display has
     * another shape).
     */
    private fun fit() {
        val f = format ?: return
        val cut = insets.cutout
        val left = cut.left
        val top = cut.top
        val aw = root.width - cut.left - cut.right
        val ah = root.height - cut.top - maxOf(cut.bottom, insets.ime)
        if (aw <= 0 || ah <= 0 || f.width == 0u || f.height == 0u) return
        val sw = f.width.toDouble()
        val sh = f.height.toDouble()
        val k = minOf(aw / sw, ah / sh)
        val w = (sw * k).toInt()
        val h = (sh * k).toInt()
        val lp = surface.layoutParams as FrameLayout.LayoutParams
        lp.width = w
        lp.height = h
        lp.gravity = Gravity.TOP or Gravity.LEFT
        lp.leftMargin = left + (aw - w) / 2
        lp.topMargin = top + (ah - h) / 2
        surface.layoutParams = lp
        touch.scale = 1.0 / k
    }

    // MARK: input

    private fun send(e: InputEvent) {
        if (connected) core?.sendInput(e)
    }

    /**
     * Fingers on the touch layer: the computer's. The menu button, the joystick and a card are above it and take
     * their own; the layout hands this layer only the fingers that landed on it.
     */
    private fun streamTouch(layer: View, e: MotionEvent): Boolean {
        if (ended || !connected || overlay.card != null) return false
        if (e.actionMasked == MotionEvent.ACTION_DOWN) {
            // Each move as it happens, not batched to the next frame.
            layer.requestUnbufferedDispatch(e)
        }
        val local = MotionEvent.obtain(e).apply { offsetLocation(-surface.left.toFloat(), -surface.top.toFloat()) }
        touch.onTouch(local)
        local.recycle()
        return true
    }

    override fun dispatchKeyEvent(e: KeyEvent): Boolean {
        when (e.keyCode) {
            // A mouse's right or back button, which some phones also send as Back: the button already went
            // to the computer, and it isn't a way out of the stream.
            KeyEvent.KEYCODE_BACK -> return connected && e.isFromSource(InputDevice.SOURCE_MOUSE) || super.dispatchKeyEvent(e)
            KeyEvent.KEYCODE_VOLUME_UP, KeyEvent.KEYCODE_VOLUME_DOWN, KeyEvent.KEYCODE_VOLUME_MUTE ->
                return super.dispatchKeyEvent(e)
        }
        if (connected && keys.key(e)) return true
        return super.dispatchKeyEvent(e)
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            hideSystemBars()
        } else {
            joystick.release()
            padButtons.release()
            rumble.stop()
            send(InputEvent.ReleaseAll)
        }
    }

    private fun showMenu(anchor: View) {
        PopupMenu(this, anchor, Gravity.END).apply {
            setForceShowIcon(true)
            fun icon(id: Int, tint: Int = R.color.icon) = getDrawable(id)!!.mutate().also { it.setTint(kit.color(tint)) }
            menu.add(0, 1, 0, R.string.keyboard).setIcon(icon(R.drawable.ic_keyboard))
            // Games: the joystick for this computer, or none.
            val stick = app.prefs.joystick(hostId)
            menu.addSubMenu(3, 10, 1, R.string.joystick).apply {
                item.setIcon(icon(R.drawable.ic_gamepad))
                add(4, 11, 0, R.string.off).isChecked = stick == null
                add(4, 12, 1, R.string.joystick_wasd).isChecked = stick == Joystick.Keys.Wasd
                add(4, 13, 2, R.string.joystick_arrows).isChecked = stick == Joystick.Keys.Arrows
                add(4, 14, 3, R.string.joystick_controller).isChecked = stick == Joystick.Keys.Controller
                setGroupCheckable(4, true, true)
            }
            // Games: only fresh frames from this computer, no sharpening of a still picture.
            menu.add(5, 5, 1, R.string.game_mode).apply {
                isCheckable = true
                isChecked = gameMode
            }
            menu.add(1, 2, 2, R.string.touch_trackpad).isChecked = touch.mode == TouchInput.Mode.Trackpad
            menu.add(1, 3, 3, R.string.touch_direct).isChecked = touch.mode == TouchInput.Mode.Direct
            menu.setGroupCheckable(1, true, true)
            menu.add(2, 4, 4, R.string.disconnect).setIcon(icon(R.drawable.ic_close, R.color.danger))
            setOnMenuItemClickListener {
                when (it.itemId) {
                    1 -> keys.showKeyboard()
                    2 -> setMode(TouchInput.Mode.Trackpad)
                    3 -> setMode(TouchInput.Mode.Direct)
                    4 -> leave()
                    5 -> setGameMode(!gameMode)
                    11 -> setJoystick(null)
                    12 -> setJoystick(Joystick.Keys.Wasd)
                    13 -> setJoystick(Joystick.Keys.Arrows)
                    14 -> setJoystick(Joystick.Keys.Controller)
                }
                true
            }
        }.show()
    }

    private fun setJoystick(keys: Joystick.Keys?) {
        app.prefs.setJoystick(hostId, keys)
        updateMenu()
    }

    private fun setGameMode(on: Boolean) {
        gameMode = on
        app.prefs.setGameMode(hostId, on)
        if (connected) core?.sendControl(Msg.GameMode(on))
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

/**
 * `Welcome.features`: core's `msg::feature` bits (UniFFI has no constants). [LISTED] says the computer sent the list at
 * all: Sodium Remote 0.2.4 and older don't, so 0 there means "older", not "can't".
 */
object HostFeature {
    const val LISTED: UInt = 1u
    const val PADS: UInt = 2u
    const val GAME_MODE: UInt = 4u
}
