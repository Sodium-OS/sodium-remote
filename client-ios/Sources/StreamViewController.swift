// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import CoreMedia
import Foundation
import RemoteCore
import RemoteKit
import SwiftUI
import UIKit
import VideoToolbox

/// One stream, full screen: the Mac's pipeline as is (Shared/: VideoToolbox → Metal, paced to the display, with the
/// stats, the receiver reports and the phase lock's vsync reports), the picture fitted to the safe area (clear of the
/// notch and the Dynamic Island) and above the on-screen keyboard, and touch and keys to the computer. The Mac's cards
/// (StreamOverlay.swift) say what is happening when there is no picture. Closing it disconnects. The joystick for games
/// (off unless chosen for this computer) is a view of its own above the picture, so one thumb walks with it while the
/// other uses the stream. As a controller, the stick has the pad's A, B, X and Y in the other corner, and the phone
/// buzzes when the game rumbles.
@MainActor
final class StreamViewController: UIViewController {
    private let target: StreamTarget
    private let model: AppModel
    private let close: () -> Void

    private var streamView: StreamView!
    private var joystick: JoystickView!
    private var padButtons: PadButtonsView!
    private let rumble = PhoneRumble()
    private let menuButton = UIButton(type: .system)
    private let keyField = KeyField()
    private let overlay: StreamOverlayModel
    private var overlayHost: UIHostingController<StreamOverlayView>!
    /// The connecting card waits 600 ms (the Mac's delay): a quick connection shows no card at all.
    private var connectingCard: DispatchWorkItem?

    private var core: RemoteClient?
    private var pipeline: MediaPipeline?
    private var clock: ClockMap?
    private var stats: StatsRecorder?
    private var observer: UUID?
    private var timer: Timer?
    private var format: StreamFormat?
    private var liveResize = false
    /// The computer's system, from its Welcome: the key table depends on it.
    private var hostOS: Os?
    /// `Welcome.features` (nil before the first `Welcome`), and whether the controller was checked against it.
    private var hostFeatures: UInt32?
    private var padsChecked = false
    private var connected = false
    private var everConnected = false
    private var started = false
    private var ended = false
    private var sentDisplay: ClientDisplay?
    /// Game mode for this computer: said to it after every Welcome while on (it forgets at each connection).
    private var gameMode = false

    init(target: StreamTarget, model: AppModel, close: @escaping () -> Void) {
        self.target = target
        self.model = model
        self.close = close
        overlay = StreamOverlayModel(hostName: target.name)
        gameMode = model.prefs.gameMode(host: target.id)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not from a storyboard")
    }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .all }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.letterboxNS
        let sv = StreamView { [weak self] e in self?.send(e) }
        sv.touch.mode = model.prefs.touchMode
        sv.translatesAutoresizingMaskIntoConstraints = false
        streamView = sv
        view.addSubview(sv)

        keyField.send = { [weak self] e in self?.send(e) }
        view.addSubview(keyField)

        // Placed by layoutChanged, in the bottom-left corner of what's clear of the notch and the keyboard.
        let js = JoystickView { [weak self] e in
            self?.send(e)
            if case .pad = e { self?.checkPads() }
        }
        js.isHidden = true
        joystick = js
        view.addSubview(js)
        // Controller mode's A, B, X and Y, in the bottom-right corner.
        let pb = PadButtonsView(joystick: js)
        pb.isHidden = true
        padButtons = pb
        view.addSubview(pb)

        overlay.close = { [weak self] in self?.leave() }
        overlay.retry = { [weak self] in self?.retry(takeover: false) }
        overlay.takeOver = { [weak self] in self?.retry(takeover: true) }
        let host = UIHostingController(rootView: StreamOverlayView(model: overlay))
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.isHidden = true
        addChild(host)
        view.addSubview(host.view)
        host.didMove(toParent: self)
        overlayHost = host

        // The round glass button over the picture (the Mac's over-video surface), a 44 pt target.
        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName: "ellipsis", withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold))
        config.baseForegroundColor = Theme.iconUI
        config.background.backgroundColor = Theme.hudGlassUI
        config.background.strokeColor = Theme.glassBorderUI
        config.background.strokeWidth = 1
        config.cornerStyle = .capsule
        menuButton.configuration = config
        menuButton.accessibilityLabel = String(localized: "More for \(target.name)")
        menuButton.showsMenuAsPrimaryAction = true
        menuButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(menuButton)
        updateMenu()

        // With no on-screen keyboard the picture goes to the bottom of the safe area; with one, it fits above it.
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            sv.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            sv.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            sv.topAnchor.constraint(equalTo: safe.topAnchor),
            sv.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            menuButton.topAnchor.constraint(equalTo: safe.topAnchor, constant: 8),
            menuButton.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -8),
            menuButton.widthAnchor.constraint(equalToConstant: 44),
            menuButton.heightAnchor.constraint(equalToConstant: 44),
        ])

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (vc: StreamViewController, _: UITraitCollection) in
            vc.layoutChanged()
        }

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(resignedActive), name: UIApplication.willResignActiveNotification, object: nil)
        nc.addObserver(self, selector: #selector(becameActive), name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        streamView.becomeFirstResponder()
        model.withCore { [weak self] c in self?.start(c) }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutChanged()
    }

    // MARK: Starting and ending

    private func start(_ c: RemoteClient, takeover: Bool = false) {
        guard !started, !ended else { return }
        started = true
        core = c
        observer = model.listen { [weak self] e in self?.handle(e) }
        let epoch = hostNow()
        let clock = ClockMap(epochHost: epoch)
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let dir = caches.appendingPathComponent(AppIdentity.dataFolder, isDirectory: true).appendingPathComponent("stats", isDirectory: true)
        guard let stats = try? StatsRecorder(directory: dir, epochNs: UInt64(epoch * 1e9), keep: 20),
              let presenter = Presenter(layer: streamView.metalLayer),
              let p = MediaPipeline(core: c, clock: clock, stats: stats, presenter: presenter) else {
            Log.error("Metal, VideoToolbox or the stats file isn't available")
            stop(card: .ended(title: String(localized: "Remote can’t show the stream"), body: nil, retry: String(localized: "Try again")))
            return
        }
        self.clock = clock
        self.stats = stats
        pipeline = p
        let hz = screenHz
        p.setRefresh(hz: Double(hz))
        presenter.start(preferredHz: hz)
        layoutChanged()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self = self, self.connected else { return }
                self.pipeline?.tick()
            }
        }
        connect(takeover: takeover)
    }

    /// The screen going away: the session ends for good.
    func end() {
        stopSession()
        NotificationCenter.default.removeObserver(self)
    }

    /// Stops the pipeline and disconnects; a card's Try now or Reconnect can start again.
    private func stopSession() {
        guard !ended || pipeline != nil else { return }
        // Nothing the stick or the buttons hold stays down on the computer, and the phone is still.
        joystick?.release()
        padButtons?.release()
        rumble.stop()
        ended = true
        connected = false
        timer?.invalidate()
        timer = nil
        if let o = observer { model.unlisten(o) }
        observer = nil
        model.listener.setVideoSink(nil)
        pipeline?.stop()
        pipeline = nil
        format = nil
        core?.disconnect()
    }

    /// The session is over: the card says why and offers to start again.
    private func stop(card: StreamCardKind) {
        stopSession()
        keyField.resignFirstResponder()
        show(card)
    }

    private func show(_ card: StreamCardKind?) {
        connectingCard?.cancel()
        connectingCard = nil
        overlay.card = card
        overlayHost.view.isHidden = card == nil
        menuButton.isHidden = card != nil
        updateJoystick()
    }

    /// A card's Try now, Reconnect or Take over: a new session on the same screen.
    private func retry(takeover: Bool) {
        guard let c = core ?? model.core else { return }
        if !ended { stopSession() }
        ended = false
        started = false
        show(nil)
        start(c, takeover: takeover)
    }

    private func leave() {
        end()
        close()
    }

    // MARK: Connecting

    private func connect(takeover: Bool) {
        guard let c = core, let stats = stats, let clock = clock else { return }
        let later = DispatchWorkItem { [weak self] in
            guard let self = self, !self.connected, !self.ended else { return }
            self.show(.connecting)
        }
        connectingCard?.cancel()
        connectingCard = later
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: later)
        stats.onConnectStart(nowUs: clock.recorderUs(host: hostNow()))
        model.listener.setVideoSink(pipeline)
        let h = hello()
        sentDisplay = h.display
        let id = target.id
        Log.info("connecting to \(deviceCode(id: id))\(takeover ? " (taking over)" : "")")
        Task { [weak self] in
            do {
                try await c.connect(host: id, hello: h, takeover: takeover)
            } catch let e as RemoteError {
                self?.connectFailed(e)
            } catch {
                self?.connectFailed(.Failed(message: "\(error)"))
            }
        }
    }

    private func connectFailed(_ e: RemoteError) {
        guard !ended else { return }
        Log.info("couldn't connect: \(e)")
        let name = target.name
        switch e {
        case .Busy(let by):
            stop(card: .askTakeover(by: by))
        case .Offline:
            stop(card: .offline)
        case .Failed(let message):
            stop(card: .ended(title: String(localized: "Couldn’t connect to \(name)"), body: message, retry: String(localized: "Try again")))
        default:
            stop(card: .ended(title: String(localized: "Couldn’t connect to \(name)"), body: nil, retry: String(localized: "Try again")))
        }
    }

    private func hello() -> Hello {
        // What this device decodes in hardware; the codec choice stays the computer's (Auto).
        let decode = DecodeSupport(hevc: VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC), h264: true, hevc444: false,
                                   av1: HardwareProbe.av1(), maxWidth: 0, maxHeight: 0)
        let settings = StreamSettings(refreshMhz: 0, uiSize: .matchMac, codec: .auto, bandwidthLimitKbps: 0, optimisedLook: true)
        // The protocol names three systems; an iPhone's and an iPad's keys follow the Mac's (Command, Option), so
        // it says Mac, and the flavor says what it really is.
        return Hello(version: protocolVersion(), name: "", display: display(), decode: decode, settings: settings, clientOs: .mac,
                     clientOsFlavor: UIDevice.current.userInterfaceIdiom == .pad ? "ipados" : "ios")
    }

    private var screenHz: Int {
        view.window?.windowScene?.screen.maximumFramesPerSecond ?? 60
    }

    /// The stream this device asks for: its safe area (the whole screen less the notch or the Dynamic Island and the
    /// home indicator), in pixels. The on-screen keyboard doesn't change it: the picture shrinks above the keyboard
    /// instead of the computer's display changing shape.
    private func display() -> ClientDisplay {
        let scale = view.window?.windowScene?.screen.nativeScale ?? traitCollection.displayScale
        let b = view.safeAreaLayoutGuide.layoutFrame.size
        let screen = view.window?.windowScene?.screen.bounds.size ?? b
        let w = Int((b.width * scale).rounded(.down))
        let h = Int((b.height * scale).rounded(.down))
        // A phone held at arm's length shows a desktop well at about 60% of its own UI density, a tablet at
        // about 75%; the computer snaps this to a scale it offers.
        let share: CGFloat = traitCollection.userInterfaceIdiom == .pad ? 0.75 : 0.6
        return ClientDisplay(width: UInt32(max(w, 64)), height: UInt32(max(h, 64)), pixelsPerPoint: Float(max(1, scale * share)),
                             refreshMhz: UInt32(screenHz * 1000), fullscreen: true,
                             displayWidth: UInt32(max(Int(screen.width * scale), 64)), displayHeight: UInt32(max(Int(screen.height * scale), 64)))
    }

    // MARK: Events

    private func handle(_ e: RemoteEvent) {
        guard !ended else { return }
        switch e {
        case .connected:
            if let c = core { clock?.sync(with: c) }
            pipeline?.reconnected()
            if let stats = stats, let clock = clock { stats.onConnected(nowUs: clock.recorderUs(host: hostNow())) }
            connected = true
            everConnected = true
            updateJoystick()
        case .control(let m):
            onControl(m)
        case .cursorShape(let hash, let image):
            streamView?.cursorShape(hash, image)
        case .cursorPosition(let x, let y, let visible, let shape):
            streamView?.cursorMoved(x: Double(x), y: Double(y), visible: visible, shape: shape)
        case .reconnecting:
            connected = false
            show(.connecting)
        case .disconnected(let reason):
            connected = false
            streamView?.clearCursor()
            onDisconnected(reason)
        default:
            break
        }
    }

    private func onControl(_ m: Msg) {
        switch m {
        case .welcome(let w):
            Log.info("welcome from \(w.name): \(w.format.width)×\(w.format.height) \(w.format.codec.label), live resize \(w.liveResize)")
            liveResize = w.liveResize
            hostOS = w.hostOs
            if hostFeatures != w.features { padsChecked = false }
            hostFeatures = w.features
            sendKeyTable()
            if gameMode { core?.sendControl(msg: .gameMode(true)) }
            updateMenu()
            setFormat(w.format)
            show(nil)
            // The screen may have turned while the computer answered.
            if liveResize, let d = sentDisplay, d != display() { sendResize() }
        case .format(let f):
            setFormat(f)
        case .padRumble(let id, let low, let high):
            // A game rumbling the joystick's pad (not a controller of the computer's own).
            if id == JoystickView.padId, padButtons?.isHidden == false { rumble.set(low: low, high: high) }
        default:
            break
        }
    }

    /// The Mac's end cards (client-mac Remote/Support.swift), in the words that don't name a Mac.
    private func onDisconnected(_ r: DisconnectReason) {
        let host = target.name
        let reconnect = String(localized: "Reconnect")
        switch r {
        case .user:
            leave()
        case .holdExpired:
            stop(card: .ended(title: String(localized: "Disconnected"),
                              body: String(localized: "\(host)’s 2-minute hold ended, so it put the desk back. Reconnect starts a new session."), retry: reconnect))
        case .hostShutdown:
            stop(card: .ended(title: String(localized: "Disconnected"), body: String(localized: "Remote stopped on \(host). Reconnect when it’s back."),
                              retry: reconnect))
        case .hostSleeping:
            stop(card: .ended(title: String(localized: "\(host) went to sleep"), body: nil, retry: reconnect))
        case .endedAtComputer:
            stop(card: .ended(title: String(localized: "Ended at the computer"),
                              body: String(localized: "Someone typed the password at \(host), which ends the remote session."), retry: reconnect))
        case .hostLocked:
            stop(card: .ended(title: String(localized: "\(host) is locked"), body: String(localized: "Unlock it at that computer, then reconnect."),
                              retry: reconnect))
        case .error(let e):
            stop(card: .ended(title: String(localized: "Disconnected"), body: e, retry: reconnect))
        case .takenOver(let by):
            stop(card: .takenOver(by: by))
        case .controlOff:
            stop(card: .ended(title: String(localized: "\(host) isn’t allowing control"),
                              body: String(localized: "Allow control on that computer, then try again."), retry: String(localized: "Try again")))
        default:
            stop(card: .ended(title: String(localized: "Disconnected"), body: nil, retry: reconnect))
        }
    }

    private func setFormat(_ f: StreamFormat) {
        format = f
        pipeline?.decoder.setCodec(f.codec)
        stats?.setDecoder(decoderName, stream: "\(f.codec.label) \(f.width)×\(f.height)@\(Double(f.refreshMhz) / 1000)")
        layoutChanged()
    }

    /// The band round the picture: the Mac's letterbox token, dark or light with the system.
    private var letterbox: SIMD4<Double> {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        Theme.letterboxNS.resolvedColor(with: traitCollection).getRed(&r, green: &g, blue: &b, alpha: &a)
        return SIMD4<Double>(Double(r), Double(g), Double(b), 1)
    }

    /// The decoder the stats name; not translated.
    private let decoderName = "VideoToolbox" // i18n:ok

    /// The drawable follows the view; the picture is fitted with its aspect kept (bars where the computer's display
    /// has another shape), and touch maps through the same placement.
    private func layoutChanged() {
        guard let sv = streamView else { return }
        let scale = view.window?.windowScene?.screen.nativeScale ?? traitCollection.displayScale
        sv.contentScaleFactor = scale
        let size = CGSize(width: (sv.bounds.width * scale).rounded(), height: (sv.bounds.height * scale).rounded())
        pipeline?.presenter.setLayout(drawableSize: size, fitAlways: true, background: letterbox)
        if let f = format, f.width > 0, f.height > 0, size.width > 0, size.height > 0 {
            let sw = Double(f.width)
            let sh = Double(f.height)
            let k = min(Double(size.width) / sw, Double(size.height) / sh)
            // The presenter's own placement (Presenter.encode, fitted): whole pixels from the top left.
            let x0 = ((Double(size.width) - sw * k) / 2).rounded(.down)
            let y0 = ((Double(size.height) - sh * k) / 2).rounded(.down)
            let s = Double(scale)
            sv.touch.scale = s / k
            sv.touch.toStream = { p in
                CGPoint(x: min(max((Double(p.x) * s - x0) / k, 0), sw - 1), y: min(max((Double(p.y) * s - y0) / k, 0), sh - 1))
            }
            // The pointer, the other way: stream pixels to view points.
            sv.setPlacement(fromStream: { p in CGPoint(x: (Double(p.x) * k + x0) / s, y: (Double(p.y) * k + y0) / s) },
                            pointsPerPixel: CGFloat(k / s))
        }
        placeJoystick()
        if connected && liveResize, let d = sentDisplay, d != display() {
            sendResize()
        }
    }

    /// The joystick's zone: the bottom left of the stream view's area (the safe area above the keyboard), not of the
    /// picture inside it, so the stick sits over the bars when there are some; the pad's buttons in the bottom right.
    private func placeJoystick() {
        guard let js = joystick, let pb = padButtons, let sv = streamView, sv.frame.width > 0, sv.frame.height > 0
        else { return }
        let short = min(view.bounds.width, view.bounds.height)
        js.frame = js.zone(in: sv.frame, shortSide: short)
        pb.frame = pb.zone(in: sv.frame, shortSide: short)
        updateJoystick()
    }

    /// Shown when chosen for this computer, over the picture only: not under a card or over the on-screen keyboard.
    private func updateJoystick() {
        guard let js = joystick else { return }
        let keys = model.prefs.joystick(host: target.id)
        if let k = keys {
            js.keys = k
        } else if js.keys == .controller {
            // Off after Controller: the stick unplugs its pad from the computer.
            js.keys = .wasd
        }
        let keyboardUp = view.keyboardLayoutGuide.layoutFrame.minY < view.safeAreaLayoutGuide.layoutFrame.maxY - 1
        js.isHidden = keys == nil || !connected || overlay.card != nil || keyboardUp
        // Controller: the pad's A, B, X and Y on the right, and the phone buzzes with the game.
        padButtons?.isHidden = js.isHidden || keys != .controller
        if padButtons?.isHidden != false { rumble.stop() }
    }

    private func sendResize() {
        let d = display()
        sentDisplay = d
        core?.sendControl(msg: .resize(d))
    }

    // MARK: Input

    private func send(_ e: InputEvent) {
        guard connected, let c = core else { return }
        _ = c.sendInput(event: e)
    }

    /// The joystick's controller is in use: if the computer can't take it, a note says why, once.
    private func checkPads() {
        guard let have = hostFeatures, !padsChecked else { return }
        padsChecked = true
        guard have & HostFeature.pads == 0 else { return }
        let name = target.name
        overlay.showNote(have & HostFeature.listed == 0
            ? String(localized: "Game controllers need a newer Sodium Remote on \(name). Update it there to use them.")
            : String(localized: "\(name) can’t take game controllers."))
    }

    /// An iPad's keyboard has ⌘ and Option, as a Mac's: on a Windows or Linux computer the Mac's key table makes ⌘
    /// act as Ctrl (⌘C copies, ⌘← goes to the line's start), unless "PC keys" passes every key through as pressed.
    /// A Mac needs no table: ⌘ is already ⌘ there.
    private func sendKeyTable() {
        guard let os = hostOS, let c = core else { return }
        let rules = os != .mac && model.prefs.macKeys ? macDefaultKeyTable() : []
        c.sendControl(msg: .keyTable(rules))
    }

    private func setMacKeys(_ on: Bool) {
        model.prefs.macKeys = on
        sendKeyTable()
        updateMenu()
    }

    private func updateMenu() {
        let mode = streamView?.touch.mode ?? model.prefs.touchMode
        let keyboard = UIAction(title: String(localized: "Keyboard"), image: UIImage(systemName: "keyboard")) { [weak self] _ in
            guard let self = self else { return }
            if self.keyField.isFirstResponder {
                self.keyField.resignFirstResponder()
                self.streamView.becomeFirstResponder()
            } else {
                self.keyField.becomeFirstResponder()
            }
        }
        let trackpad = UIAction(title: String(localized: "Trackpad"), state: mode == .trackpad ? .on : .off) { [weak self] _ in
            self?.setMode(.trackpad)
        }
        let direct = UIAction(title: String(localized: "Touch"), state: mode == .direct ? .on : .off) { [weak self] _ in
            self?.setMode(.direct)
        }
        // Games: the joystick for this computer, or none.
        let stick = model.prefs.joystick(host: target.id)
        let stickOff = UIAction(title: String(localized: "Off"), state: stick == nil ? .on : .off) { [weak self] _ in
            self?.setJoystick(nil)
        }
        let stickWasd = UIAction(title: String(localized: "WASD"), state: stick == .wasd ? .on : .off) { [weak self] _ in
            self?.setJoystick(.wasd)
        }
        let stickArrows = UIAction(title: String(localized: "Arrow keys"), state: stick == .arrows ? .on : .off) { [weak self] _ in
            self?.setJoystick(.arrows)
        }
        let stickPad = UIAction(title: String(localized: "Controller"), state: stick == .controller ? .on : .off) { [weak self] _ in
            self?.setJoystick(.controller)
        }
        let joystickMenu = UIMenu(title: String(localized: "Joystick"), image: UIImage(systemName: "gamecontroller"),
                                  options: .singleSelection, children: [stickOff, stickWasd, stickArrows, stickPad])
        // Games: only fresh frames from this computer, no sharpening of a still picture.
        let game = UIAction(title: String(localized: "Game mode"), state: gameMode ? .on : .off) { [weak self] _ in
            guard let self = self else { return }
            self.setGameMode(!self.gameMode)
        }
        let macKeys = model.prefs.macKeys
        let mac = UIAction(title: String(localized: "Mac keys (⌘ acts as Ctrl)"), state: macKeys ? .on : .off) { [weak self] _ in
            self?.setMacKeys(true)
        }
        let pc = UIAction(title: String(localized: "PC keys (passed through)"), state: macKeys ? .off : .on) { [weak self] _ in
            self?.setMacKeys(false)
        }
        let disconnect = UIAction(title: String(localized: "Disconnect"), image: UIImage(systemName: "xmark"), attributes: .destructive) { [weak self] _ in
            self?.leave()
        }
        var items: [UIMenuElement] = [keyboard, joystickMenu, game, UIMenu(options: .displayInline, children: [trackpad, direct])]
        // Only for a Windows or Linux computer: to a Mac, every key goes as pressed.
        if let os = hostOS, os != .mac { items.append(UIMenu(options: .displayInline, children: [mac, pc])) }
        items.append(UIMenu(options: .displayInline, children: [disconnect]))
        menuButton.menu = UIMenu(children: items)
    }

    private func setJoystick(_ keys: JoystickView.Keys?) {
        model.prefs.setJoystick(keys, host: target.id)
        updateJoystick()
        updateMenu()
    }

    private func setGameMode(_ on: Bool) {
        gameMode = on
        model.prefs.setGameMode(on, host: target.id)
        if connected { core?.sendControl(msg: .gameMode(on)) }
        updateMenu()
    }

    private func setMode(_ m: TouchInput.Mode) {
        streamView.touch.reset()
        streamView.touch.mode = m
        model.prefs.touchMode = m
        updateMenu()
    }

    @objc private func resignedActive() {
        // Nothing stays held on the computer while this app is away.
        streamView.touch.reset()
        joystick.release()
        padButtons.release()
        rumble.stop()
        send(.releaseAll)
    }

    @objc private func becameActive() {
        // Back from the background: the decoder starts again on a keyframe.
        if connected { core?.sendControl(msg: .keyframeRequest) }
    }
}
