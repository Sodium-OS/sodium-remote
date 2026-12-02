// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import RemoteCore
import UIKit

/// The on-screen joystick for games (the Android app's Joystick, the same behaviour): a stick in the bottom corner
/// that holds the computer's movement keys, WASD or the arrows, as a keyboard would.
///
/// - Floating: this view is the zone the stick may start in (the bottom left of the screen). A thumb landing anywhere
///   in it puts the stick under the thumb, as in mobile MOBAs, so the thumb never has to find the stick; on release it
///   goes back to its place, dimmed.
/// - Eight directions: the angle picks one of eight 45° sectors, so diagonals hold two keys (W and D). A sector changes
///   only once the thumb is 8° past its edge, and the dead zone is wider to leave than to enter, so a thumb resting on
///   a boundary doesn't make the keys flicker.
/// - Keys: most PC games walk with WASD. It sends only the downs and ups of the keys it changes, as HID usages
///   (positions, so WASD is the same keys on an AZERTY computer).
/// - Controller: the left stick of a virtual Xbox pad the computer plugs in (`InputEvent.pad`), analog, for games
///   that take a controller: how far the thumb goes is how fast the character walks, in any direction. A small
///   round dead zone, then the full range; the knob's own throw, not the screen, is full tilt. The A, B, X and Y
///   buttons (PadButtonsView) are on the same pad, so this view keeps the whole pad state and sends it when any of it
///   changes.
///
/// It's a sibling above the stream view, sized to its zone: a finger outside the zone goes to the stream as usual, so
/// one thumb walks while the other aims.
final class JoystickView: UIView {
    /// What the stick drives: keys (up, left, down, right, as HID usages on the keyboard page) or a pad's left stick.
    enum Keys: String {
        case wasd, arrows, controller

        var usages: (up: UInt16, left: UInt16, down: UInt16, right: UInt16) {
            switch self {
            case .wasd: return (0x1A, 0x04, 0x16, 0x07)
            case .arrows, .controller: return (0x52, 0x50, 0x51, 0x4F)
            }
        }

        /// Drawn on the rim: key caps, not words.
        var labels: [String] {
            switch self {
            case .wasd: return ["W", "A", "S", "D"] // i18n:ok
            case .arrows: return ["↑", "←", "↓", "→"] // i18n:ok
            case .controller: return []
            }
        }
    }

    var keys = Keys.wasd {
        didSet {
            guard keys != oldValue else { return }
            if oldValue == .controller {
                // The pad is let go and unplugged: nothing is left on the computer for this stick or its buttons.
                padButtons = 0
                stick(0, 0)
                send(.padRemoved(id: Self.padId))
                lastPad = nil
            }
            release()
        }
    }

    private let send: (InputEvent) -> Void
    private let haptics = UISelectionFeedbackGenerator()
    /// The stick's radius, points: about a sixth of the screen's short side, 52 to 76 pt.
    private var radius: CGFloat = 64
    private var home = CGPoint.zero
    private var center0 = CGPoint.zero
    private var knob = CGPoint.zero
    private var finger: UITouch?
    /// The sector held (0 = right, counter-clockwise in 45° steps), or -1 in the dead zone.
    private var sector = -1
    private var held: Set<UInt16> = []
    /// Controller: the left stick (up and right positive) and the face buttons held, and the state last sent.
    private var padX: Int16 = 0
    private var padY: Int16 = 0
    private var padButtons: UInt16 = 0
    private var lastPad: PadState?
    /// Controller: the stick's direction for the drawing (radians, UIKit's, or nil when centred).
    private var stickAngle: Double?

    /// The pad this stick is on the computer: the last of the four ids, so a controller paired to the phone later can
    /// take the first ones. The computer's games see pads in the order they were plugged in, not by id.
    static let padId: UInt8 = 3
    /// Controller: the round dead zone, as a share of the knob's throw.
    private static let padDead = 0.12
    /// The dead zone, as a share of the radius: entered above deadIn, left below deadOut.
    private static let deadIn: CGFloat = 0.25
    private static let deadOut: CGFloat = 0.18
    /// Degrees past a sector's edge before the next one takes over.
    private static let hysteresis = 8.0
    /// Clear of the screen's edges, where the system's own swipes start.
    private static let margin: CGFloat = 28

    init(send: @escaping (InputEvent) -> Void) {
        self.send = send
        super.init(frame: .zero)
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
        isMultipleTouchEnabled = true
        isAccessibilityElement = false
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (v: JoystickView, _: UITraitCollection) in
            v.setNeedsDisplay()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not from a storyboard")
    }

    /// The zone a thumb may start the stick in, inside `area` (what's clear of the notch and the keyboard), sized from
    /// the screen's short side.
    func zone(in area: CGRect, shortSide: CGFloat) -> CGRect {
        let r = min(max(shortSide * 0.16, 52), 76)
        if r != radius {
            radius = r
            setNeedsLayout()
        }
        let w = min(max(area.width * 0.42, r * 2 + 56), area.width)
        let h = min(max(area.height * 0.62, r * 2 + 56), area.height)
        return CGRect(x: area.minX, y: area.maxY - h, width: w, height: h)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        home = CGPoint(x: Self.margin + radius, y: bounds.height - Self.margin - radius)
        if finger == nil {
            center0 = home
            knob = home
        }
        setNeedsDisplay()
    }

    // MARK: The thumb

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        // Other fingers that land in the zone while the stick is held are ignored, not sent as clicks.
        guard finger == nil, let t = touches.first(where: { $0.type == .direct }) else { return }
        finger = t
        haptics.prepare()
        // Under the thumb, kept whole inside the zone.
        let p = t.location(in: self)
        center0 = CGPoint(x: min(max(p.x, radius), max(radius, bounds.width - radius)),
                          y: min(max(p.y, radius), max(radius, bounds.height - radius)))
        move(to: p)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = finger, touches.contains(t) else { return }
        move(to: t.location(in: self))
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let t = finger, touches.contains(t) { release() }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let t = finger, touches.contains(t) { release() }
    }

    private func move(to p: CGPoint) {
        var dx = p.x - center0.x
        var dy = p.y - center0.y
        let d = hypot(dx, dy)
        if d > radius {
            dx *= radius / d
            dy *= radius / d
        }
        knob = CGPoint(x: center0.x + dx, y: center0.y + dy)
        if keys == .controller {
            drive(dx: Double(dx), dy: Double(dy), distance: Double(d))
            setNeedsDisplay()
            return
        }
        let m = d / radius
        let s: Int
        if m < Self.deadOut || (m < Self.deadIn && sector < 0) {
            s = -1
        } else {
            s = sectorFor(degrees: atan2(-Double(dy), Double(dx)) * 180 / .pi)
        }
        if s != sector {
            sector = s
            hold(keysHeld(in: s))
            if s >= 0 {
                haptics.selectionChanged()
                haptics.prepare()
            }
        }
        setNeedsDisplay()
    }

    /// Controller: the left stick from the thumb's offset, up and right positive, the dead zone taken out so a
    /// thumb just past it walks slowly rather than jumping to a third of full speed.
    private func drive(dx: Double, dy: Double, distance d: Double) {
        let m = min(d / Double(radius), 1)
        guard m > Self.padDead, d > 0 else {
            stickAngle = nil
            stick(0, 0)
            return
        }
        let mag = (m - Self.padDead) / (1 - Self.padDead)
        let x = dx / d * mag
        let y = -dy / d * mag
        stickAngle = atan2(dy, dx)
        stick(Int16((x * 32767).rounded()), Int16((y * 32767).rounded()))
    }

    private func stick(_ x: Int16, _ y: Int16) {
        padX = x
        padY = y
        sendPad()
    }

    /// Controller: the face buttons held (PadButtonsView), as `PadState` button bits. Ignored in the other modes.
    func setButtons(_ bits: UInt16) {
        guard keys == .controller else { return }
        padButtons = bits
        sendPad()
    }

    /// Sends the pad when it changed (the newest state wins on the computer).
    private func sendPad() {
        let s = PadState(id: Self.padId, buttons: padButtons, leftTrigger: 0, rightTrigger: 0, leftX: padX, leftY: padY,
                         rightX: 0, rightY: 0)
        if s == lastPad { return }
        lastPad = s
        send(.pad(s))
    }

    /// The sector for an angle (degrees, counter-clockwise from right), staying in the current one near its edges.
    private func sectorFor(degrees: Double) -> Int {
        let a = (degrees + 360).truncatingRemainder(dividingBy: 360)
        if sector >= 0 {
            var off = abs(a - Double(sector) * 45).truncatingRemainder(dividingBy: 360)
            if off > 180 { off = 360 - off }
            if off <= 22.5 + Self.hysteresis { return sector }
        }
        return Int((a / 45).rounded()) % 8
    }

    private func keysHeld(in s: Int) -> Set<UInt16> {
        let k = keys.usages
        switch s {
        case 0: return [k.right]
        case 1: return [k.up, k.right]
        case 2: return [k.up]
        case 3: return [k.up, k.left]
        case 4: return [k.left]
        case 5: return [k.down, k.left]
        case 6: return [k.down]
        case 7: return [k.down, k.right]
        default: return []
        }
    }

    /// Ups first, then downs: a turn from W+D to W lets go of D without a moment of W alone missing.
    private func hold(_ want: Set<UInt16>) {
        for k in held.subtracting(want) { send(.key(usage: k, down: false)) }
        for k in want.subtracting(held) { send(.key(usage: k, down: true)) }
        held = want
    }

    /// Lets go of every key the stick holds and puts it back in its place (thumb up, hidden, or the app away).
    func release() {
        finger = nil
        sector = -1
        hold([])
        if keys == .controller {
            stickAngle = nil
            stick(0, 0)
        }
        center0 = home
        knob = home
        setNeedsDisplay()
    }

    override var isHidden: Bool {
        didSet { if isHidden && (finger != nil || !held.isEmpty) { release() } }
    }

    // MARK: Drawing

    override func draw(_ rect: CGRect) {
        let active = finger != nil
        // Dimmed at rest, so it doesn't hide much of the picture; clear while it's in use.
        let a: CGFloat = active ? 1 : 0.55
        let t = traitCollection
        func c(_ color: UIColor, _ alpha: CGFloat = 1) -> UIColor {
            let r = color.resolvedColor(with: t)
            return r.withAlphaComponent(r.cgColor.alpha * alpha)
        }
        let r = radius

        let base = UIBezierPath(arcCenter: center0, radius: r, startAngle: 0, endAngle: 2 * .pi, clockwise: true)
        c(Theme.hudGlassUI, a).setFill()
        base.fill()
        c(Theme.glassBorderUI, a).setStroke()
        base.lineWidth = 1
        base.stroke()

        // The direction held: a band on the rim, 45° wide for keys, narrower and exact for the controller's stick.
        let mid: Double?
        let half: Double
        if keys == .controller {
            mid = stickAngle
            half = 12 * .pi / 180
        } else {
            // UIKit's y grows down, so the counter-clockwise sector angle is negated.
            mid = sector >= 0 ? -Double(sector) * 45 * .pi / 180 : nil
            half = 18 * .pi / 180
        }
        if let mid = mid {
            let band = UIBezierPath(arcCenter: center0, radius: r - 3, startAngle: CGFloat(mid - half),
                                    endAngle: CGFloat(mid + half), clockwise: true)
            band.lineWidth = 4
            band.lineCapStyle = .round
            c(Theme.accentUI).setStroke()
            band.stroke()
        }

        // The four keys round the rim, the held ones in the accent.
        let k = keys.usages
        let codes = [k.up, k.left, k.down, k.right]
        let lr = r * 0.68
        let spots = [CGPoint(x: 0, y: -lr), CGPoint(x: -lr, y: 0), CGPoint(x: 0, y: lr), CGPoint(x: lr, y: 0)]
        let font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        for i in 0..<keys.labels.count {
            let on = held.contains(codes[i])
            let s = NSAttributedString(string: keys.labels[i],
                                       attributes: [.font: font, .foregroundColor: c(on ? Theme.accentInkUI : Theme.text3UI, a)])
            let size = s.size()
            s.draw(at: CGPoint(x: center0.x + spots[i].x - size.width / 2, y: center0.y + spots[i].y - size.height / 2))
        }

        // The knob.
        let kr = r * 0.42
        let knobPath = UIBezierPath(arcCenter: knob, radius: kr, startAngle: 0, endAngle: 2 * .pi, clockwise: true)
        (active ? c(Theme.accentUI, 0.9) : c(Theme.hudGlassUI, a)).setFill()
        knobPath.fill()
        c(Theme.glassBorderUI, a).setStroke()
        knobPath.lineWidth = 1
        knobPath.stroke()
    }
}

extension Theme {
    /// The kit's tokens the joystick draws with, as UIColors (light and dark).
    static let text3UI = dynNS(hex(0x9EA4B2), hex(0x575D6C))
    static let accentUI = hex(0x9AA8FF)
    static let accentInkUI = dynNS(hex(0x9AA8FF), hex(0x344BDB))
}
