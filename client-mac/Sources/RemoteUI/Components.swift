// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import RemoteKit
import SwiftUI

// MARK: - Materials

#if os(macOS)
/// macOS's blur behind a view (NSVisualEffectView), for glass surfaces.
public struct BlurView: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    var blending: NSVisualEffectView.BlendingMode

    public init(material: NSVisualEffectView.Material = .hudWindow, blending: NSVisualEffectView.BlendingMode = .withinWindow) {
        self.material = material
        self.blending = blending
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = blending
        v.state = .active
        return v
    }

    public func updateNSView(_ v: NSVisualEffectView, context: Context) {
        v.material = material
        v.blendingMode = blending
    }
}

/// The blur under a glass surface.
private func glassBlur() -> some View {
    BlurView(material: .hudWindow, blending: .withinWindow)
}
#else
/// UIKit's material under a glass surface, on iPhone and iPad.
private func glassBlur() -> some View {
    Rectangle().fill(.ultraThinMaterial)
}
#endif

/// A glass surface: blur, the token's tint, a hairline border, a soft shadow.
struct GlassSurface: ViewModifier {
    var tint: Color
    var radius: CGFloat
    var shadow: Bool = true

    func body(content: Content) -> some View {
        content
            .background(
                ZStack {
                    glassBlur()
                    tint
                }
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            )
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.glassBorder, lineWidth: 1))
            .shadow(color: shadow ? Theme.shadow : .clear, radius: shadow ? 18 : 0, x: 0, y: shadow ? 10 : 0)
    }
}

/// A surface over the live picture: the glass tint on a firmer base, a hairline border, a soft shadow; no blur.
/// An in-window blur (NSVisualEffectView, `.withinWindow`) samples the video layer under it, so the window server
/// re-composites and blurs the picture before every frame can be shown: with the stats panel open that cost two
/// refreshes on every frame (deadline to on screen 50 ms instead of 16.7) and dropped a sixth of them (measured on a
/// MacBook Air, 2026-11-28).
struct OverVideoSurface: ViewModifier {
    var tint: Color
    var radius: CGFloat
    var shadow: Bool = true

    func body(content: Content) -> some View {
        content
            .background(
                ZStack {
                    Theme.overVideoBase
                    tint
                }
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            )
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.glassBorder, lineWidth: 1))
            .shadow(color: shadow ? Theme.shadow : .clear, radius: shadow ? 18 : 0, x: 0, y: shadow ? 10 : 0)
    }
}

extension View {
    func glassSurface(_ tint: Color, radius: CGFloat, shadow: Bool = true) -> some View {
        modifier(GlassSurface(tint: tint, radius: radius, shadow: shadow))
    }

    /// `glassSurface` for views drawn over the live picture (`OverVideoSurface`).
    func overVideo(_ tint: Color, radius: CGFloat, shadow: Bool = true) -> some View {
        modifier(OverVideoSurface(tint: tint, radius: radius, shadow: shadow))
    }
}

// MARK: - Type and touch sizes

/// The kit's type: the Mac's points, and on iPhone and iPad the Dynamic Type style a step up for reading at arm's
/// length (it follows the reader's text size too).
public enum KitType {
    #if os(macOS)
    public static let button = Font.system(size: 13, weight: .semibold)
    public static let buttonIcon = Font.system(size: 13, weight: .medium)
    public static let icon = Font.system(size: 14, weight: .regular)
    public static let pill = Font.system(size: 11.5, weight: .semibold)
    public static let pillIcon = Font.system(size: 10, weight: .semibold)
    public static let rowTitle = Font.system(size: 13)
    public static let rowSub = Font.system(size: 12)
    public static let foot = Font.system(size: 12)
    public static let header = Font.system(size: 12, weight: .semibold)
    public static let cardIcon = Font.system(size: 18, weight: .regular)
    public static let segment = Font.system(size: 12)
    #else
    public static let button = Font.body.weight(.semibold)
    public static let buttonIcon = Font.body.weight(.medium)
    public static let icon = Font.title3
    public static let pill = Font.footnote.weight(.semibold)
    public static let pillIcon = Font.caption2.weight(.semibold)
    public static let rowTitle = Font.body
    public static let rowSub = Font.subheadline
    public static let foot = Font.footnote
    public static let header = Font.footnote.weight(.semibold)
    public static let cardIcon = Font.title3
    public static let segment = Font.subheadline
    #endif
}

/// The kit's sizes that a finger needs bigger than a pointer: 44 pt targets on iPhone and iPad.
public enum KitSize {
    #if os(macOS)
    public static let iconButton: CGFloat = 28
    public static let pill: CGFloat = 20
    public static let cardIcon: CGFloat = 40
    public static let segment: CGFloat = 24
    #else
    public static let iconButton: CGFloat = 44
    public static let pill: CGFloat = 24
    public static let cardIcon: CGFloat = 44
    public static let segment: CGFloat = 32
    #endif
}

// MARK: - Buttons (kits.btn: primary, secondary, ghost, danger, dangerSolid)

public enum ButtonKind {
    case primary, secondary, ghost, danger, dangerSolid
}

/// Kit buttons that fill their row's width (a phone's sheet), set with `kitButtonsWide()`.
private struct KitButtonWideKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    public var kitButtonWide: Bool {
        get { self[KitButtonWideKey.self] }
        set { self[KitButtonWideKey.self] = newValue }
    }
}

extension View {
    /// The kit buttons inside share their row's width.
    public func kitButtonsWide(_ on: Bool = true) -> some View {
        environment(\.kitButtonWide, on)
    }
}

struct RemoteButtonStyle: ButtonStyle {
    var kind: ButtonKind
    var height: CGFloat
    var wide = false

    func makeBody(configuration: Configuration) -> some View {
        let fg: Color
        let bg: Color
        switch kind {
        case .primary:
            fg = Theme.onAccent
            bg = Theme.accent
        case .secondary:
            fg = Theme.text
            bg = Theme.btn2
        case .ghost:
            fg = Theme.text
            bg = Color.clear
        case .danger:
            fg = Theme.dangerFg
            bg = Theme.dangerBg
        case .dangerSolid:
            fg = Color.white
            bg = Theme.danger
        }
        return configuration.label
            .font(KitType.button)
            .foregroundColor(fg)
            .padding(.horizontal, 14)
            .frame(maxWidth: wide ? .infinity : nil)
            .frame(height: height)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(bg))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.black.opacity(configuration.isPressed ? 0.12 : 0)))
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

/// A text button in one of the kit's kinds, with an optional SF Symbol.
public struct KitButton: View {
    let title: Text
    let kind: ButtonKind
    let icon: String?
    let height: CGFloat
    let action: () -> Void
    @Environment(\.kitButtonWide) private var wide

    public init(_ title: LocalizedStringKey, kind: ButtonKind = .secondary, icon: String? = nil, height: CGFloat = 30, action: @escaping () -> Void) {
        self.title = Text(title)
        self.kind = kind
        self.icon = icon
        self.height = height
        self.action = action
    }

    /// A title that is already text (a name, or a string translated elsewhere); never looked up.
    public init(verbatim title: String, kind: ButtonKind = .secondary, icon: String? = nil, height: CGFloat = 30, action: @escaping () -> Void) {
        self.title = Text(verbatim: title)
        self.kind = kind
        self.icon = icon
        self.height = height
        self.action = action
    }

    public var body: some View {
        SwiftUI.Button(action: action) {
            HStack(spacing: 6) {
                if let i = icon {
                    Image(systemName: i).font(KitType.buttonIcon)
                }
                title.lineLimit(1)
            }
        }
        .buttonStyle(RemoteButtonStyle(kind: kind, height: height, wide: wide))
    }
}

/// A square icon button (the title bar's `wbtn`: 28 pt, radius 8).
public struct IconButton: View {
    let symbol: String
    let label: LocalizedStringKey
    let on: Bool
    let action: () -> Void
    @State private var hovering = false

    public init(_ symbol: String, label: LocalizedStringKey, on: Bool = false, action: @escaping () -> Void) {
        self.symbol = symbol
        self.label = label
        self.on = on
        self.action = action
    }

    public var body: some View {
        SwiftUI.Button(action: action) {
            Image(systemName: symbol)
                .font(KitType.icon)
                .foregroundColor(Theme.icon)
                .frame(width: KitSize.iconButton, height: KitSize.iconButton)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(on ? Theme.open : (hovering ? Theme.hover2 : Color.clear)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

// MARK: - Pills, dots, bars

public enum PillKind {
    case ok, neutral, warn, accent, danger
}

/// kits.pill: a small rounded label, optionally with an icon.
public struct StatusPill: View {
    let text: Text
    let kind: PillKind
    let icon: String?

    public init(_ text: LocalizedStringKey, kind: PillKind, icon: String? = nil) {
        self.text = Text(text)
        self.kind = kind
        self.icon = icon
    }

    /// A pill whose words are already text (a product name, or a string translated elsewhere).
    public init(verbatim text: String, kind: PillKind, icon: String? = nil) {
        self.text = Text(verbatim: text)
        self.kind = kind
        self.icon = icon
    }

    public var body: some View {
        let colors: (Color, Color)
        switch kind {
        case .ok: colors = (Theme.successBg, Theme.success)
        case .neutral: colors = (Theme.raised, Theme.text2)
        case .warn: colors = (Theme.warningBg, Theme.warning)
        case .accent: colors = (Theme.accentSoft, Theme.accentInk)
        case .danger: colors = (Theme.dangerBg, Theme.dangerFg)
        }
        return HStack(spacing: 4) {
            if let i = icon { Image(systemName: i).font(KitType.pillIcon) }
            text.font(KitType.pill).lineLimit(1)
        }
        .foregroundColor(colors.1)
        .padding(.horizontal, 8)
        .frame(height: KitSize.pill)
        .background(Capsule().fill(colors.0))
    }
}

/// The quality dot (green good; amber fair, poor or a TCP relay).
public struct QualityDot: View {
    let band: QualityBand
    let size: CGFloat

    public init(_ band: QualityBand, size: CGFloat = 6) {
        self.band = band
        self.size = size
    }

    public var body: some View {
        Circle().fill(QualityDot.color(band)).frame(width: size, height: size)
    }

    static func color(_ b: QualityBand) -> Color {
        switch b {
        case .good: return Theme.success
        case .fair, .poor: return Theme.warning
        case .none: return Theme.text3
        }
    }
}

/// Three rising bars, like Wi-Fi strength; coloured only when not good.
public struct QualityBars: View {
    let band: QualityBand

    public init(_ band: QualityBand) {
        self.band = band
    }

    public var body: some View {
        let c: Color = band == .good ? Theme.icon : (band == .none ? Theme.text3 : Theme.warning)
        return HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<3, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(c.opacity(i < band.bars ? 1 : 0.28))
                    .frame(width: 3, height: CGFloat(5 + i * 3))
            }
        }
        .frame(height: 12, alignment: .bottom)
    }
}

/// The glyph for a route kind (kitr PATHS).
public struct RouteIcon: View {
    let kind: RouteKind
    let size: CGFloat

    public init(_ kind: RouteKind, size: CGFloat = 13) {
        self.kind = kind
        self.size = size
    }

    public var body: some View {
        Group {
            switch kind {
            case .direct:
                DirectGlyph().stroke(style: StrokeStyle(lineWidth: 1.333 * size / 16, lineCap: .round, lineJoin: .round))
            case .relayUDP, .relayTCP, .relayTLS:
                RelayGlyph().stroke(style: StrokeStyle(lineWidth: 1.333 * size / 16, lineCap: .round, lineJoin: .round))
            case .lan:
                Image(systemName: "cable.connector").font(.system(size: size * 0.85))
            case .vpn, .tailscale:
                Image(systemName: "lock.shield").font(.system(size: size * 0.85))
            }
        }
        .frame(width: size, height: size)
    }
}

/// sodiumshell-path-direct: two ends joined by a line (16 × 16 artboard).
struct DirectGlyph: Shape {
    func path(in r: CGRect) -> Path {
        let s = r.width / 16
        var p = Path()
        p.addEllipse(in: CGRect(x: (3 - 1.667) * s, y: (8 - 1.667) * s, width: 3.333 * s, height: 3.333 * s))
        p.addEllipse(in: CGRect(x: (13 - 1.667) * s, y: (8 - 1.667) * s, width: 3.333 * s, height: 3.333 * s))
        p.move(to: CGPoint(x: 4.667 * s, y: 8 * s))
        p.addLine(to: CGPoint(x: 11.333 * s, y: 8 * s))
        return p
    }
}

/// sodiumshell-path-relay: two ends and the relay between them.
struct RelayGlyph: Shape {
    func path(in r: CGRect) -> Path {
        let s = r.width / 16
        var p = Path()
        p.addEllipse(in: CGRect(x: (2.667 - 1.333) * s, y: (8 - 1.333) * s, width: 2.667 * s, height: 2.667 * s))
        p.addEllipse(in: CGRect(x: (13.333 - 1.333) * s, y: (8 - 1.333) * s, width: 2.667 * s, height: 2.667 * s))
        p.addRoundedRect(in: CGRect(x: 5.667 * s, y: 5.667 * s, width: 4.667 * s, height: 4.667 * s), cornerSize: CGSize(width: 1.333 * s, height: 1.333 * s))
        p.move(to: CGPoint(x: 4 * s, y: 8 * s))
        p.addLine(to: CGPoint(x: 5.667 * s, y: 8 * s))
        p.move(to: CGPoint(x: 10.333 * s, y: 8 * s))
        p.addLine(to: CGPoint(x: 12 * s, y: 8 * s))
        return p
    }
}

/// sodiumshell-remote: a display with an arrow leaving it (16 × 16 artboard).
struct RemoteGlyph: Shape {
    func path(in r: CGRect) -> Path {
        let s = r.width / 16
        var p = Path()
        p.addRoundedRect(in: CGRect(x: 1.667 * s, y: 2.333 * s, width: 12.667 * s, height: 8.667 * s), cornerSize: CGSize(width: 1.667 * s, height: 1.667 * s))
        p.move(to: CGPoint(x: 5.333 * s, y: 13.667 * s))
        p.addLine(to: CGPoint(x: 10.667 * s, y: 13.667 * s))
        p.move(to: CGPoint(x: 8 * s, y: 11 * s))
        p.addLine(to: CGPoint(x: 8 * s, y: 13.667 * s))
        p.move(to: CGPoint(x: 6.333 * s, y: 8.333 * s))
        p.addLine(to: CGPoint(x: 9.667 * s, y: 5 * s))
        p.move(to: CGPoint(x: 7 * s, y: 5 * s))
        p.addLine(to: CGPoint(x: 9.667 * s, y: 5 * s))
        p.addLine(to: CGPoint(x: 9.667 * s, y: 7.667 * s))
        return p
    }
}

/// The Remote app tile: the app's own icon (App/AppIcon.icns, the same drawing as sodiumos.com's).
public struct AppTile: View {
    let size: CGFloat

    public init(size: CGFloat) {
        self.size = size
    }

    public var body: some View {
        #if os(macOS)
        Image(nsImage: NSImage(named: NSImage.applicationIconName) ?? NSImage())
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
        #else
        // iOS has no API for the app's own icon: the same drawing ships as the AppTile image.
        Image(decorative: "AppTile") // i18n:ok (an asset name)
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
        #endif
    }
}

/// The path chip: quality dot, route glyph, "Direct · 9 ms"; amber when warned.
public struct PathChip: View {
    let chip: LinkView.Chip
    let open: Bool
    let height: CGFloat
    let action: () -> Void

    public init(_ chip: LinkView.Chip, open: Bool = false, height: CGFloat = 24, action: @escaping () -> Void) {
        self.chip = chip
        self.open = open
        self.height = height
        self.action = action
    }

    public var body: some View {
        let warn = chip.tone != .normal
        let red = chip.tone == .red
        let fg: Color = red ? Theme.dangerFg : (warn ? Theme.warning : Theme.text)
        let bg: Color = red ? Theme.dangerBg : (warn ? Theme.warningBg : (open ? Theme.open : Theme.raised))
        return SwiftUI.Button(action: action) {
            HStack(spacing: 6) {
                if red {
                    Circle().fill(Theme.danger).frame(width: 6, height: 6)
                } else {
                    QualityDot(warn ? .fair : QualityBand.of(rttMs: chip.rttMs, route: chip.route))
                }
                if let r = chip.route, !red {
                    RouteIcon(r, size: 14)
                }
                Text(chip.text).font(.system(size: 12, weight: .medium)).lineLimit(1)
            }
            .foregroundColor(fg)
            .padding(.leading, 8)
            .padding(.trailing, 10)
            .frame(height: height)
            .background(Capsule().fill(bg))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Path: \(chip.text)"))
    }
}

// MARK: - Segmented control, switch, rows and groups (kits: segc, sw, row, group)

/// The kit's segmented control.
public struct Segmented<T: Hashable>: View {
    let options: [(T, LocalizedStringKey)]
    @Binding var selection: T
    var disabled: Bool = false

    public init(_ options: [(T, LocalizedStringKey)], selection: Binding<T>, disabled: Bool = false) {
        self.options = options
        self._selection = selection
        self.disabled = disabled
    }

    public var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<options.count, id: \.self) { i in
                let on = options[i].0 == selection
                SwiftUI.Button {
                    selection = options[i].0
                } label: {
                    Text(options[i].1)
                        .font(KitType.segment.weight(on ? .semibold : .regular))
                        .foregroundColor(on ? Theme.segSelText : Theme.menuText)
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .frame(height: KitSize.segment)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(on ? Theme.segSel : Color.clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.segBg))
        .opacity(disabled ? 0.45 : 1)
        .disabled(disabled)
    }
}

/// A switch in the accent.
public struct KitSwitch: View {
    @Binding var isOn: Bool
    let label: LocalizedStringKey

    public init(_ label: LocalizedStringKey, isOn: Binding<Bool>) {
        self.label = label
        self._isOn = isOn
    }

    public var body: some View {
        Toggle(label, isOn: $isOn)
            .toggleStyle(.switch)
            .labelsHidden()
            .tint(Theme.accent)
            .controlSize(.small)
    }
}

/// A Settings-style row: title and subtitle on the left, a control on the right.
public struct KitRow<Trailing: View>: View {
    let title: Text
    let sub: Text?
    let trailing: Trailing

    public init(_ title: LocalizedStringKey, sub: LocalizedStringKey? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = Text(title)
        self.sub = sub.map { Text($0) }
        self.trailing = trailing()
    }

    /// A subtitle built from a `Text` (interpolations, or a choice between messages).
    public init(_ title: LocalizedStringKey, subText: Text?, @ViewBuilder trailing: () -> Trailing) {
        self.title = Text(title)
        self.sub = subText
        self.trailing = trailing()
    }

    /// Rows whose words are already text: a name, or a string translated elsewhere.
    public init(verbatim title: String, sub: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = Text(verbatim: title)
        self.sub = sub.map { Text(verbatim: $0) }
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                title.font(KitType.rowTitle).foregroundColor(Theme.text)
                if let s = sub {
                    s.font(KitType.rowSub).foregroundColor(Theme.text2).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 46)
    }
}

/// A titled group: a 12 / 600 uppercase header, then a raised panel of rows
/// with hairlines between them, then an optional footnote.
public struct KitGroup<Content: View>: View {
    let title: Text?
    let foot: Text?
    let content: Content

    public init(_ title: LocalizedStringKey? = nil, foot: LocalizedStringKey? = nil, @ViewBuilder content: () -> Content) {
        self.title = title.map { Text($0) }
        self.foot = foot.map { Text($0) }
        self.content = content()
    }

    /// A footnote built from a `Text` (interpolations, or a choice between messages).
    public init(_ title: LocalizedStringKey? = nil, footText: Text?, @ViewBuilder content: () -> Content) {
        self.title = title.map { Text($0) }
        self.foot = footText
        self.content = content()
    }

    /// A group whose title or footnote is already text (translated elsewhere).
    public init(verbatimTitle: String?, verbatimFoot: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = verbatimTitle.map { Text(verbatim: $0) }
        self.foot = verbatimFoot.map { Text(verbatim: $0) }
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title = title {
                SectionHeader(title).padding(.horizontal, 4)
            }
            VStack(spacing: 0) {
                content
            }
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.raised2))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hair2, lineWidth: 1))
            if let f = foot {
                f.font(KitType.foot).foregroundColor(Theme.text2).padding(.horizontal, 4).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The hairline between rows of a group.
public struct RowDivider: View {
    public init() {}
    public var body: some View {
        Rectangle().fill(Theme.hair2).frame(height: 1).padding(.horizontal, 14)
    }
}

/// An uppercase section header (12 / 600, text3).
public struct SectionHeader: View {
    let text: Text

    public init(_ text: LocalizedStringKey) {
        self.text = Text(text)
    }

    public init(_ text: Text) {
        self.text = text
    }

    public var body: some View {
        text
            .textCase(.uppercase)
            .font(KitType.header)
            .tracking(0.3)
            .foregroundColor(Theme.text3)
    }
}

/// A round 40 pt icon tile for cards (card_parts).
public struct CardIcon: View {
    let symbol: String
    let bg: Color
    let fg: Color

    public init(_ symbol: String, bg: Color = Theme.raised, fg: Color = Theme.icon) {
        self.symbol = symbol
        self.bg = bg
        self.fg = fg
    }

    public var body: some View {
        Image(systemName: symbol)
            .font(KitType.cardIcon)
            .foregroundColor(fg)
            .frame(width: KitSize.cardIcon, height: KitSize.cardIcon)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(bg))
    }
}

/// A small spinner (process-working).
public struct Spinner: View {
    let size: CGFloat

    public init(size: CGFloat = 14) {
        self.size = size
    }

    public var body: some View {
        ProgressView()
            .progressViewStyle(.circular)
            .controlSize(.small)
            .scaleEffect(size / 16)
            .frame(width: size, height: size)
            .tint(Theme.accentInk)
    }
}

/// A keycap (kits.kbd).
public struct Keycap: View {
    let text: String  // a key's name; shown as is

    public init(_ text: String) {
        self.text = text
    }

    public var body: some View {
        Text(verbatim: text)
            .font(.system(size: 12, weight: .medium))
            .foregroundColor(Theme.menuText)
            .frame(minWidth: 22)
            .padding(.horizontal, 4)
            .frame(height: 22)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Theme.btn2))
    }
}

// MARK: - macOS 13

extension View {
    /// `onChange(of:)` with the new value. The two-value form is macOS 14; on 13 this uses the older one.
    func onChangeOf<V: Equatable>(_ value: V, perform action: @escaping (V) -> Void) -> some View {
        modifier(ChangeOf(value: value, action: action))
    }

    /// Return on a focused card, without the system's focus ring: `onKeyPress` and `focusEffectDisabled` on
    /// macOS 14; on 13 a default-action button that exists only while `active` (the card has focus) does it,
    /// and the system ring shows beside the card's own. `action` returns false to let the key go on.
    func returnKey(active: Bool, _ action: @escaping () -> Bool) -> some View {
        modifier(ReturnKey(active: active, action: action))
    }
}

private struct ChangeOf<V: Equatable>: ViewModifier {
    let value: V
    let action: (V) -> Void

    func body(content: Content) -> some View {
        if #available(macOS 14.0, *) {
            content.onChange(of: value) { _, new in action(new) }
        } else {
            content.onChange(of: value, perform: action)
        }
    }
}

private struct ReturnKey: ViewModifier {
    let active: Bool
    let action: () -> Bool

    func body(content: Content) -> some View {
        if #available(macOS 14.0, *) {
            content
                .focusEffectDisabled()
                .onKeyPress(.return) { action() ? .handled : .ignored }
        } else {
            content.background {
                if active {
                    Button(action: { _ = action() }) { EmptyView() }
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.plain)
                        .frame(width: 0, height: 0)
                        .opacity(0)
                        .accessibilityHidden(true)
                }
            }
        }
    }
}
