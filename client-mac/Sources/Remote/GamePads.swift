// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import CoreHaptics
import Foundation
import GameController
import RemoteCore

/// The Mac's game controllers (Xbox, PlayStation, Switch and MFi pads, through GameController) sent to the host
/// while the stream window is key. The host makes an Xbox 360 pad of each, so every controller goes in the Xbox
/// layout: face buttons by position, sticks −32768…32767 with up positive, triggers 0…255. A change is sent once
/// (input events are resent until acknowledged); a new connection or focus coming back sends every state again,
/// and focus going puts the host's pads at rest. The host's rumble plays on the controller's haptics.
@MainActor
final class GamePads {
    static let capacity = 4

    /// Sends one event to the host.
    var send: ((InputEvent) -> Void)?

    private var slots: [GCController?] = Array(repeating: nil, count: GamePads.capacity)
    private var last: [PadState?] = Array(repeating: nil, count: GamePads.capacity)
    private var rumblers: [Rumbler?] = Array(repeating: nil, count: GamePads.capacity)
    private var observers: [NSObjectProtocol] = []

    /// The stream window is key and connected: controllers go to the host.
    var active = false {
        didSet {
            guard active != oldValue else { return }
            if active {
                sendAll()
            } else {
                rest()
                for r in rumblers { r?.set(low: 0, high: 0) }
            }
        }
    }

    func start() {
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] n in
            guard let c = n.object as? GCController else { return }
            MainActor.assumeIsolated { self?.attach(c) }
        })
        observers.append(nc.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] n in
            guard let c = n.object as? GCController else { return }
            MainActor.assumeIsolated { self?.detach(c) }
        })
        for c in GCController.controllers() { attach(c) }
    }

    func stop() {
        active = false
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers = []
        for c in slots.compactMap({ $0 }) { c.extendedGamepad?.valueChangedHandler = nil }
        for r in rumblers { r?.stop() }
        slots = Array(repeating: nil, count: GamePads.capacity)
        rumblers = Array(repeating: nil, count: GamePads.capacity)
    }

    /// A new connection: the host has none of the states yet.
    func resend() {
        last = Array(repeating: nil, count: GamePads.capacity)
        if active { sendAll() }
    }

    /// The host's `PadRumble`.
    func rumble(id: UInt8, low: UInt16, high: UInt16) {
        let i = Int(id)
        guard active, i < GamePads.capacity, let c = slots[i] else { return }
        if rumblers[i] == nil { rumblers[i] = Rumbler(c) }
        rumblers[i]?.set(low: low, high: high)
    }

    private func attach(_ c: GCController) {
        guard c.extendedGamepad != nil, !slots.contains(where: { $0 === c }),
              let i = slots.firstIndex(where: { $0 == nil }) else { return }
        slots[i] = c
        Log.info("game controller \(i + 1): \(c.vendorName ?? "unknown")")
        c.extendedGamepad?.valueChangedHandler = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.changed(i) }
        }
        changed(i)
    }

    private func detach(_ c: GCController) {
        guard let i = slots.firstIndex(where: { $0 === c }) else { return }
        slots[i] = nil
        rumblers[i]?.stop()
        rumblers[i] = nil
        if last[i] != nil {
            last[i] = nil
            if active { send?(.padRemoved(id: UInt8(i))) }
        }
    }

    private func changed(_ i: Int) {
        guard active, let g = slots[i]?.extendedGamepad else { return }
        let s = GamePads.state(g, id: UInt8(i))
        if last[i] != s {
            last[i] = s
            send?(.pad(s))
        }
    }

    private func sendAll() {
        for i in 0..<GamePads.capacity { changed(i) }
    }

    private func rest() {
        for i in 0..<GamePads.capacity where last[i] != nil {
            last[i] = nil
            send?(.pad(PadState(id: UInt8(i), buttons: 0, leftTrigger: 0, rightTrigger: 0, leftX: 0, leftY: 0, rightX: 0, rightY: 0)))
        }
    }

    // The protocol's buttons: XInput's wButtons bits.
    private static let dpadUp: UInt16 = 0x0001, dpadDown: UInt16 = 0x0002, dpadLeft: UInt16 = 0x0004, dpadRight: UInt16 = 0x0008
    private static let start: UInt16 = 0x0010, back: UInt16 = 0x0020, leftStick: UInt16 = 0x0040, rightStick: UInt16 = 0x0080
    private static let leftShoulder: UInt16 = 0x0100, rightShoulder: UInt16 = 0x0200, guide: UInt16 = 0x0400
    private static let a: UInt16 = 0x1000, b: UInt16 = 0x2000, x: UInt16 = 0x4000, y: UInt16 = 0x8000

    static func state(_ g: GCExtendedGamepad, id: UInt8) -> PadState {
        var buttons: UInt16 = 0
        let pressed: [(GCControllerButtonInput?, UInt16)] = [
            (g.buttonA, a), (g.buttonB, b), (g.buttonX, x), (g.buttonY, y),
            (g.leftShoulder, leftShoulder), (g.rightShoulder, rightShoulder),
            (g.buttonMenu, start), (g.buttonOptions, back), (g.buttonHome, guide),
            (g.leftThumbstickButton, leftStick), (g.rightThumbstickButton, rightStick),
            (g.dpad.up, dpadUp), (g.dpad.down, dpadDown), (g.dpad.left, dpadLeft), (g.dpad.right, dpadRight),
        ]
        for (button, bit) in pressed where button?.isPressed == true { buttons |= bit }
        return PadState(id: id, buttons: buttons,
                        leftTrigger: trigger(g.leftTrigger.value), rightTrigger: trigger(g.rightTrigger.value),
                        leftX: axis(g.leftThumbstick.xAxis.value), leftY: axis(g.leftThumbstick.yAxis.value),
                        rightX: axis(g.rightThumbstick.xAxis.value), rightY: axis(g.rightThumbstick.yAxis.value))
    }

    /// −1…1 (up and right positive, as GameController has them) → −32768…32767, 0 → 0.
    static func axis(_ v: Float) -> Int16 {
        let v = Double(Swift.max(-1, Swift.min(1, v)))
        return Int16(clamping: Int((v * (v < 0 ? 32768 : 32767)).rounded()))
    }

    /// 0…1 → 0…255.
    static func trigger(_ v: Float) -> UInt8 {
        UInt8(clamping: Int((Double(Swift.max(0, Swift.min(1, v))) * 255).rounded()))
    }
}

/// A controller's rumble on CoreHaptics: one looping continuous event, its intensity the stronger motor and its
/// sharpness from how much of it is the light, high-frequency one.
@MainActor
private final class Rumbler {
    private var engine: CHHapticEngine?
    private var player: CHHapticAdvancedPatternPlayer?
    private var playing = false

    init(_ c: GCController) {
        guard let e = c.haptics?.createEngine(withLocality: .default) else { return }
        do {
            try e.start()
            let event = CHHapticEvent(eventType: .hapticContinuous, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 1),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.5),
            ], relativeTime: 0, duration: 30)
            let p = try e.makeAdvancedPlayer(with: CHHapticPattern(events: [event], parameters: []))
            p.loopEnabled = true
            engine = e
            player = p
        } catch {
            Log.error("game controller haptics: \(error)")
        }
    }

    func set(low: UInt16, high: UInt16) {
        guard let p = player else { return }
        let strong = Float(max(low, high)) / 65535
        do {
            if strong == 0 {
                if playing { try p.stop(atTime: CHHapticTimeImmediate) }
                playing = false
                return
            }
            let sharp = Float(high) / Float(max(1, Int(low) + Int(high)))
            try p.sendParameters([
                CHHapticDynamicParameter(parameterID: .hapticIntensityControl, value: strong, relativeTime: 0),
                CHHapticDynamicParameter(parameterID: .hapticSharpnessControl, value: sharp - 0.5, relativeTime: 0),
            ], atTime: CHHapticTimeImmediate)
            if !playing { try p.start(atTime: CHHapticTimeImmediate) }
            playing = true
        } catch {
            Log.error("game controller rumble: \(error)")
        }
    }

    func stop() {
        set(low: 0, high: 0)
        engine?.stop(completionHandler: nil)
        player = nil
        engine = nil
    }
}
