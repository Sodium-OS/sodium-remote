// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import Foundation
import RemoteCore
import UIKit

/// Fingers on the stream, turned into the protocol's pointer events (the Android app's TouchInput, the same
/// gestures). The protocol has no touch event, so a phone is a trackpad or a pen-like pointer:
///
/// - Trackpad: one finger moves the pointer (`pointerRel`), a tap clicks, tap then hold drags, two fingers scroll
///   (`axis` with `finger`, so momentum feels native on the computer), a two-finger tap right-clicks.
/// - Touch: the finger is the pointer (`pointerAbs`) and presses where it lands; two fingers still scroll and a
///   two-finger tap still right-clicks.
///
/// A mouse or trackpad on an iPad is not a finger: StreamView sends it as a pointer.
final class TouchInput {
    enum Mode: String {
        case trackpad, direct
    }

    var mode = Mode.trackpad
    /// View points → stream pixels, where the picture is drawn (StreamView's placement).
    var toStream: (CGPoint) -> CGPoint = { $0 }
    /// Stream pixels per view point.
    var scale = 1.0
    private let send: (InputEvent) -> Void

    /// The fingers down, in the order they landed.
    private var fingers: [UITouch] = []
    private var downAt: TimeInterval = 0
    private var downPoint = CGPoint.zero
    private var last = CGPoint.zero
    private var moved = false
    private var maxFingers = 0
    private var scrolling = false
    private var dragging = false
    private var lastTapUp: TimeInterval = 0
    private var scrollPoint = CGPoint.zero
    /// Where the fingers' centre was when the second one landed: a scroll starts once it moves past the slop.
    private var scrollStart = CGPoint.zero

    private static let tapTime = 0.2
    private static let doubleTapTime = 0.25
    /// Points a finger may wander and still tap.
    private static let slop = 8.0
    /// A phone's screen is small next to the computer's: the pointer moves farther.
    private static let speed = 1.6

    init(send: @escaping (InputEvent) -> Void) {
        self.send = send
    }

    func began(_ touches: Set<UITouch>, in view: UIView) {
        let first = fingers.isEmpty
        fingers.append(contentsOf: touches.sorted { $0.timestamp < $1.timestamp })
        if first, let t = fingers.first {
            let p = t.location(in: view)
            downAt = t.timestamp
            downPoint = p
            last = p
            moved = false
            maxFingers = 1
            scrolling = false
            switch mode {
            case .trackpad:
                if t.timestamp - lastTapUp < TouchInput.doubleTapTime {
                    // Tap, then hold: drag.
                    dragging = true
                    send(.button(button: .left, down: true))
                }
            case .direct:
                abs(p)
                send(.button(button: .left, down: true))
                dragging = true
            }
        }
        if fingers.count >= 2 {
            maxFingers = max(maxFingers, fingers.count)
            // A second finger turns a press into a scroll, not a drag.
            if dragging {
                send(.button(button: .left, down: false))
                dragging = false
            }
            scrollPoint = centroid(in: view)
            scrollStart = scrollPoint
        }
    }

    func moved(in view: UIView) {
        guard let t = fingers.first else { return }
        if fingers.count >= 2 {
            scroll(in: view)
            return
        }
        let p = t.location(in: view)
        if hypot(p.x - downPoint.x, p.y - downPoint.y) > TouchInput.slop { moved = true }
        if moved && maxFingers == 1 {
            switch mode {
            case .trackpad:
                let dx = Double(p.x - last.x) * scale
                let dy = Double(p.y - last.y) * scale
                send(.pointerRel(dx: dx * TouchInput.speed, dy: dy * TouchInput.speed, dxUnaccel: dx, dyUnaccel: dy))
            case .direct:
                abs(p)
            }
        }
        last = p
    }

    func ended(_ touches: Set<UITouch>, in view: UIView, cancelled: Bool) {
        let before = fingers.count
        fingers.removeAll { touches.contains($0) }
        if before >= 2 && fingers.count < 2 && scrolling { endScroll() }
        if let t = fingers.first {
            // A finger is still down: carry on from where it is.
            last = t.location(in: view)
            return
        }
        let now = touches.map(\.timestamp).max() ?? 0
        let tap = !moved && !cancelled && now - downAt < TouchInput.tapTime
        if dragging {
            send(.button(button: .left, down: false))
            dragging = false
        } else if tap && maxFingers == 2 {
            click(.right)
        } else if tap && maxFingers == 1 && mode == .trackpad {
            click(.left)
            lastTapUp = now
        }
        maxFingers = 0
    }

    /// Everything let go (the stream lost the screen).
    func reset() {
        if scrolling { endScroll() }
        if dragging { send(.button(button: .left, down: false)) }
        dragging = false
        fingers.removeAll()
        maxFingers = 0
    }

    private func abs(_ p: CGPoint) {
        let s = toStream(p)
        send(.pointerAbs(x: Double(s.x), y: Double(s.y)))
    }

    private func click(_ b: RemoteCore.Button) {
        send(.button(button: b, down: true))
        send(.button(button: b, down: false))
    }

    private func centroid(in view: UIView) -> CGPoint {
        let ps = fingers.prefix(2).map { $0.location(in: view) }
        guard !ps.isEmpty else { return .zero }
        return CGPoint(x: ps.map(\.x).reduce(0, +) / CGFloat(ps.count), y: ps.map(\.y).reduce(0, +) / CGFloat(ps.count))
    }

    private func scroll(in view: UIView) {
        let c = centroid(in: view)
        let dx = Double(c.x - scrollPoint.x) * scale
        let dy = Double(c.y - scrollPoint.y) * scale
        scrollPoint = c
        // From the centre where both fingers landed, not the first finger's point: that is half the fingers'
        // spread away, so every two-finger touch would scroll at once and a two-finger tap never right-click.
        if !scrolling && hypot(c.x - scrollStart.x, c.y - scrollStart.y) < TouchInput.slop { return }
        scrolling = true
        moved = true
        // Content follows the fingers, as on a phone and a laptop's trackpad.
        if dx != 0 || dy != 0 {
            send(.axis(source: .finger, axis: .vertical, value: -dy, value120: 0, stop: false, more: true))
            send(.axis(source: .finger, axis: .horizontal, value: -dx, value120: 0, stop: false, more: false))
        }
    }

    /// The end of a finger scroll: the computer starts momentum from here.
    private func endScroll() {
        scrolling = false
        send(.axis(source: .finger, axis: .vertical, value: 0, value120: 0, stop: true, more: true))
        send(.axis(source: .finger, axis: .horizontal, value: 0, value120: 0, stop: true, more: false))
    }
}
