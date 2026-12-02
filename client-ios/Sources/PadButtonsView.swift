// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import UIKit

/// The A, B, X and Y buttons of the joystick's virtual pad (Controller mode), in the bottom-right corner where the right
/// thumb rests, laid out as on an Xbox controller: A at the bottom, B right, X left, Y at the top. The Android app's
/// PadButtons, the same behaviour.
///
/// - Fingers: each finger holds the button under it, so A and B together take two fingers, and a finger slid from one
///   button to the next lets go of the first, as on mobile games' buttons. A press taps.
/// - Touches between them: only the buttons themselves take touches; a finger landing between or around them goes on
///   to the stream below, so the right thumb can still aim around them.
///
/// The buttons are sent with the stick, as one pad (`JoystickView.setButtons`).
final class PadButtonsView: UIView {
    /// The four buttons: label, `PadState` button bit, and where each sits round the centre (in button offsets).
    private struct Button {
        let label: String
        let bit: UInt16
        let dx: CGFloat
        let dy: CGFloat
    }

    private let buttons = [
        Button(label: "A", bit: 0x1000, dx: 0, dy: 1), // i18n:ok
        Button(label: "B", bit: 0x2000, dx: 1, dy: 0), // i18n:ok
        Button(label: "X", bit: 0x4000, dx: -1, dy: 0), // i18n:ok
        Button(label: "Y", bit: 0x8000, dx: 0, dy: -1), // i18n:ok
    ]

    private let joystick: JoystickView
    private let haptics = UIImpactFeedbackGenerator(style: .light)
    /// A button's radius, points: 24 to 34 pt, from the screen's short side.
    private var r: CGFloat = 28
    /// From the centre of the four to each button's centre.
    private var offset: CGFloat { r * 1.7 }
    /// The button under each finger.
    private var fingers: [ObjectIdentifier: Int] = [:]
    private var held: UInt16 = 0

    /// A finger counts on a button within this many radii of its centre.
    private static let hit: CGFloat = 1.2
    /// As far in from the screen's edges as the stick is from its corner.
    private static let margin: CGFloat = 28

    init(joystick: JoystickView) {
        self.joystick = joystick
        super.init(frame: .zero)
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
        isMultipleTouchEnabled = true
        isAccessibilityElement = false
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (v: PadButtonsView, _: UITraitCollection) in
            v.setNeedsDisplay()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not from a storyboard")
    }

    /// Where the four buttons go inside `area` (what's clear of the notch and the keyboard): the bottom right.
    func zone(in area: CGRect, shortSide: CGFloat) -> CGRect {
        r = min(max(shortSide * 0.07, 24), 34)
        let size = (offset + r * Self.hit) * 2
        let inset = Self.margin - (Self.hit - 1) * r
        setNeedsDisplay()
        return CGRect(x: max(area.minX, area.maxX - inset - size), y: max(area.minY, area.maxY - inset - size),
                      width: size, height: size)
    }

    private func spot(_ b: Button) -> CGPoint {
        CGPoint(x: bounds.midX + b.dx * offset, y: bounds.midY + b.dy * offset)
    }

    /// The button under a point: within a little more than its radius, so a thumb's edge still counts.
    private func button(at p: CGPoint) -> Int? {
        buttons.indices.first { hypot(p.x - spot(buttons[$0]).x, p.y - spot(buttons[$0]).y) <= r * Self.hit }
    }

    /// Only the buttons take touches; the rest of this square is the stream's.
    override func point(inside p: CGPoint, with event: UIEvent?) -> Bool {
        button(at: p) != nil
    }

    // MARK: Fingers

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            if let i = button(at: t.location(in: self)) { fingers[ObjectIdentifier(t)] = i }
        }
        update()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        // A finger slid onto another button holds that one instead; slid off them all, it holds none.
        for t in touches {
            fingers[ObjectIdentifier(t)] = button(at: t.location(in: self))
        }
        update()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches { fingers[ObjectIdentifier(t)] = nil }
        update()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        touchesEnded(touches, with: event)
    }

    /// Sends the buttons held when they changed, with a tap for each new press.
    private func update() {
        let now = fingers.values.reduce(UInt16(0)) { $0 | buttons[$1].bit }
        guard now != held else { return }
        if now & ~held != 0 {
            haptics.impactOccurred()
            haptics.prepare()
        }
        held = now
        joystick.setButtons(now)
        setNeedsDisplay()
    }

    /// Lets go of every button (hidden, the session ended or the app went away).
    func release() {
        fingers.removeAll()
        update()
    }

    override var isHidden: Bool {
        didSet {
            if isHidden && !fingers.isEmpty { release() }
            if !isHidden { haptics.prepare() }
        }
    }

    // MARK: Drawing

    override func draw(_ rect: CGRect) {
        let t = traitCollection
        func c(_ color: UIColor, _ alpha: CGFloat = 1) -> UIColor {
            let r = color.resolvedColor(with: t)
            return r.withAlphaComponent(r.cgColor.alpha * alpha)
        }
        let font = UIFont.systemFont(ofSize: r * 0.62, weight: .semibold)
        for b in buttons {
            let p = spot(b)
            let on = held & b.bit != 0
            let circle = UIBezierPath(arcCenter: p, radius: r, startAngle: 0, endAngle: 2 * .pi, clockwise: true)
            // Dimmed at rest, like the stick, so the picture shows through; the accent while pressed.
            (on ? c(Theme.accentUI, 0.9) : c(Theme.hudGlassUI, 0.55)).setFill()
            circle.fill()
            c(Theme.glassBorderUI, on ? 1 : 0.55).setStroke()
            circle.lineWidth = 1
            circle.stroke()
            let s = NSAttributedString(string: b.label, attributes: [
                .font: font, .foregroundColor: c(on ? Theme.accentInkUI : Theme.text3UI, on ? 1 : 0.67),
            ])
            let size = s.size()
            s.draw(at: CGPoint(x: p.x - size.width / 2, y: p.y - size.height / 2))
        }
    }
}
