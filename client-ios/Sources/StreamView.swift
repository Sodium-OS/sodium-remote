// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import QuartzCore
import RemoteCore
import UIKit

/// The stream's surface: a CAMetalLayer the presenter (Shared/Presenter.swift) draws into, and the input that lands
/// on it. Fingers go to `TouchInput`; a mouse or trackpad on an iPad is a pointer: it moves (hover), clicks with its
/// buttons and scrolls, at the place it points to.
final class StreamView: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }
    var metalLayer: CAMetalLayer { layer as! CAMetalLayer }

    let touch: TouchInput
    private let send: (InputEvent) -> Void
    /// The pointer's buttons held, per indirect touch.
    private var pointerButtons: [ObjectIdentifier: [RemoteCore.Button]] = [:]
    private var scrollLast = CGPoint.zero

    init(send: @escaping (InputEvent) -> Void) {
        self.send = send
        touch = TouchInput(send: send)
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        backgroundColor = .black
        metalLayer.isOpaque = true
        cursorLayer.isHidden = true
        cursorLayer.contentsGravity = .resize
        layer.addSublayer(cursorLayer)

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(hovered(_:)))
        addGestureRecognizer(hover)
        // Scrolling from a trackpad or a mouse wheel only: fingers on the screen are TouchInput's.
        let scroll = UIPanGestureRecognizer(target: self, action: #selector(scrolled(_:)))
        scroll.allowedScrollTypesMask = .all
        scroll.allowedTouchTypes = []
        addGestureRecognizer(scroll)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not from a storyboard")
    }

    override var canBecomeFirstResponder: Bool { true }

    // MARK: Fingers and the iPad's pointer

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        let fingers = touches.filter { $0.type != .indirectPointer }
        if !fingers.isEmpty { touch.began(fingers, in: self) }
        for t in touches where t.type == .indirectPointer {
            pointer(t)
            let buttons = Self.buttons(event?.buttonMask ?? .primary)
            pointerButtons[ObjectIdentifier(t)] = buttons
            for b in buttons { send(.button(button: b, down: true)) }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        if touches.contains(where: { $0.type != .indirectPointer }) { touch.moved(in: self) }
        for t in touches where t.type == .indirectPointer { pointer(t) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        finish(touches, cancelled: false)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        finish(touches, cancelled: true)
    }

    private func finish(_ touches: Set<UITouch>, cancelled: Bool) {
        let fingers = touches.filter { $0.type != .indirectPointer }
        if !fingers.isEmpty { touch.ended(fingers, in: self, cancelled: cancelled) }
        for t in touches where t.type == .indirectPointer {
            pointer(t)
            for b in pointerButtons.removeValue(forKey: ObjectIdentifier(t)) ?? [] { send(.button(button: b, down: false)) }
        }
    }

    private func pointer(_ t: UITouch) {
        let s = touch.toStream(t.location(in: self))
        send(.pointerAbs(x: Double(s.x), y: Double(s.y)))
    }

    private static func buttons(_ m: UIEvent.ButtonMask) -> [RemoteCore.Button] {
        var out: [RemoteCore.Button] = []
        if m.contains(.primary) { out.append(.left) }
        if m.contains(.secondary) { out.append(.right) }
        if m.contains(.button(3)) { out.append(.middle) }
        return out.isEmpty ? [.left] : out
    }

    @objc private func hovered(_ g: UIHoverGestureRecognizer) {
        guard g.state == .began || g.state == .changed else { return }
        let s = touch.toStream(g.location(in: self))
        send(.pointerAbs(x: Double(s.x), y: Double(s.y)))
    }

    /// A trackpad's two-finger scroll or a wheel: as a finger scroll, so the computer adds its own momentum.
    @objc private func scrolled(_ g: UIPanGestureRecognizer) {
        let p = g.translation(in: self)
        switch g.state {
        case .began:
            scrollLast = p
        case .changed:
            let dx = Double(p.x - scrollLast.x) * touch.scale
            let dy = Double(p.y - scrollLast.y) * touch.scale
            scrollLast = p
            send(.axis(source: .finger, axis: .vertical, value: -dy, value120: 0, stop: false, more: true))
            send(.axis(source: .finger, axis: .horizontal, value: -dx, value120: 0, stop: false, more: false))
        default:
            send(.axis(source: .finger, axis: .vertical, value: 0, value120: 0, stop: true, more: true))
            send(.axis(source: .finger, axis: .horizontal, value: 0, value120: 0, stop: true, more: false))
        }
    }

    // MARK: The computer's pointer

    /// The host draws no pointer into the picture: it sends the shape and the position apart (as to the Mac app,
    /// where macOS draws it). Here it is a layer over the picture, at the picture's own scale.
    private let cursorLayer = CALayer()
    private var cursorImages: [UInt64: (image: CGImage, hot: CGPoint, size: CGSize)] = [:]
    /// Bytes of the shapes kept. The host sends each shape once, so none is dropped later: past the budget a new one is.
    private var cursorBytes = 0
    private static let cursorBudget = 16 << 20
    private var cursorShape: UInt64 = 0
    private var cursorAt = CGPoint.zero
    private var cursorVisible = false
    /// Stream pixels → view points (the inverse of `touch.toStream`), and view points per stream pixel.
    private var fromStream: (CGPoint) -> CGPoint = { $0 }
    private var pointsPerPixel: CGFloat = 1

    func setPlacement(fromStream: @escaping (CGPoint) -> CGPoint, pointsPerPixel: CGFloat) {
        self.fromStream = fromStream
        self.pointsPerPixel = pointsPerPixel
        placeCursor()
    }

    func cursorShape(_ hash: UInt64, _ img: CursorImage) {
        if cursorImages[hash] == nil {
            guard cursorBytes + img.pixels.count <= Self.cursorBudget else { return }
            cursorBytes += img.pixels.count
        }
        guard let cg = Self.image(img) else { return }
        cursorImages[hash] = (cg, CGPoint(x: Int(img.hotX), y: Int(img.hotY)), CGSize(width: Int(img.width), height: Int(img.height)))
        if hash == cursorShape { placeCursor() }
    }

    /// `x`, `y`: the hotspot in stream pixels.
    func cursorMoved(x: Double, y: Double, visible: Bool, shape: UInt64) {
        cursorAt = CGPoint(x: x, y: y)
        cursorVisible = visible
        cursorShape = shape
        placeCursor()
    }

    /// The session ended: no pointer until the next one sends it.
    func clearCursor() {
        cursorVisible = false
        placeCursor()
    }

    private func placeCursor() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard cursorVisible, let c = cursorImages[cursorShape] else {
            cursorLayer.isHidden = true
            return
        }
        cursorLayer.contents = c.image
        let at = fromStream(CGPoint(x: cursorAt.x - c.hot.x, y: cursorAt.y - c.hot.y))
        cursorLayer.frame = CGRect(x: at.x, y: at.y, width: c.size.width * pointsPerPixel, height: c.size.height * pointsPerPixel)
        cursorLayer.isHidden = false
    }

    /// `CursorImage`: premultiplied BGRA (little-endian ARGB), `width * 4` bytes a row.
    private static func image(_ img: CursorImage) -> CGImage? {
        let w = Int(img.width), h = Int(img.height)
        guard w > 0, h > 0, img.pixels.count >= w * h * 4,
              let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: img.pixels as CFData) else { return nil }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: cs, bitmapInfo: info,
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    // MARK: A hardware keyboard

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = HardwareKeys.handle(presses, down: true, send: send)
        if !rest.isEmpty { super.pressesBegan(rest, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = HardwareKeys.handle(presses, down: false, send: send)
        if !rest.isEmpty { super.pressesEnded(rest, with: event) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = HardwareKeys.handle(presses, down: false, send: send)
        if !rest.isEmpty { super.pressesCancelled(rest, with: event) }
    }
}
