// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import CoreHaptics

/// The phone's own Taptic Engine for the joystick's virtual pad (Controller): when a game rumbles that pad, the
/// computer sends `Msg.padRumble` and the phone buzzes with it, as a controller in the hand would (the Mac app's
/// Rumbler for a real controller, the same mapping, on the phone's engine). The Android app's Rumble, the same
/// behaviour.
///
/// A phone has one motor where a pad has two: the stronger sets the strength and their mix the sharpness. A rumble
/// lasts until the next one, as on the pad: the buzz loops until the game sets it still, the session ends or the stick
/// leaves Controller mode. Phones without the engine stay still.
final class PhoneRumble {
    private var engine: CHHapticEngine?
    private var player: CHHapticAdvancedPatternPlayer?
    private var playing = false

    /// The pad's motors, 0 to 65535 each, 0 = still.
    func set(low: UInt16, high: UInt16) {
        let strong = Float(max(low, high)) / 65535
        if strong == 0 {
            if playing { try? player?.stop(atTime: CHHapticTimeImmediate) }
            playing = false
            return
        }
        guard let p = ready() else { return }
        let sharp = Float(high) / Float(max(1, Int(low) + Int(high)))
        do {
            try p.sendParameters([
                CHHapticDynamicParameter(parameterID: .hapticIntensityControl, value: strong, relativeTime: 0),
                CHHapticDynamicParameter(parameterID: .hapticSharpnessControl, value: sharp - 0.5, relativeTime: 0),
            ], atTime: CHHapticTimeImmediate)
            if !playing { try p.start(atTime: CHHapticTimeImmediate) }
            playing = true
        } catch {
            // The system stopped the engine (the app went away, or it was reset): the next rumble makes a new one.
            Log.error("phone rumble: \(error)")
            engine = nil
            player = nil
            playing = false
        }
    }

    /// Still, and the engine off: the session ended, the app went away or the stick isn't a pad any more.
    func stop() {
        set(low: 0, high: 0)
        engine?.stop(completionHandler: nil)
        engine = nil
        player = nil
    }

    /// The engine and a looping buzz at full strength, scaled by the intensity control; made on the first rumble.
    private func ready() -> CHHapticAdvancedPatternPlayer? {
        if let p = player { return p }
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return nil }
        do {
            let e = try CHHapticEngine()
            e.playsHapticsOnly = true
            try e.start()
            let event = CHHapticEvent(eventType: .hapticContinuous, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 1),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.5),
            ], relativeTime: 0, duration: 30)
            let p = try e.makeAdvancedPlayer(with: CHHapticPattern(events: [event], parameters: []))
            p.loopEnabled = true
            engine = e
            player = p
            return p
        } catch {
            Log.error("phone haptics: \(error)")
            return nil
        }
    }
}
