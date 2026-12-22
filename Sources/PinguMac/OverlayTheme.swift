import Foundation
import PinguCore

/// The colors and effects the overlay draws with. A theme is plain data, so
/// a new theme is a new value here and in `PinguConfig.OverlayTheme`, with no
/// new drawing code.
public struct OverlayTheme: Equatable, Sendable {
    /// The panel fill.
    public var background: RGB
    /// The panel fill's opacity, from 0 to 1.
    public var backgroundOpacity: Double
    /// Project and message text.
    public var primaryText: RGB
    /// The header, time, source, and "+N more" text.
    public var secondaryText: RGB
    /// A one-point line around the panel, or nil for none.
    public var border: RGB?
    /// The color of each kind's tag. Every theme must name every kind.
    public var tagColors: [EventKind: RGB]
    /// Kinds whose tag is inverted in stream mode: background-colored text
    /// on a block of the tag's color.
    public var streamInvertedKinds: Set<EventKind>
    /// Kinds whose tag is inverted in one-line mode.
    public var lineInvertedKinds: Set<EventKind>
    /// Whether tags that are not inverted are drawn in brackets, as `[OK]`.
    public var bracketsPlainTags: Bool
    /// Whether text gets a soft glow in its own color.
    public var glow: Bool
    /// Whether the panel gets faint horizontal scan lines.
    public var scanLines: Bool
    /// Whether the panel darkens toward its edges, like the curve of a tube.
    public var darkEdges: Bool

    /// The theme the config names.
    public static func named(_ name: PinguConfig.OverlayTheme) -> OverlayTheme {
        switch name {
        case .standard: standard
        case .amberCRT: amberCRT
        }
    }

    /// White text on black with one color per tag, from the overlay design.
    /// Context limit uses WAIT's color, and session start and end are gray.
    static let standard = OverlayTheme(
        background: RGB(hex: 0x000000),
        backgroundOpacity: 0.92,
        primaryText: RGB(hex: 0xebebeb),
        secondaryText: RGB(hex: 0x8c8c8c),
        border: nil,
        tagColors: [
            .taskComplete: RGB(hex: 0x3ecf8e),
            .needsInput: RGB(hex: 0xf5b74f),
            .error: RGB(hex: 0xff6b6b),
            .jobDone: RGB(hex: 0x7fb2ff),
            .contextLimit: RGB(hex: 0xf5b74f),
            .sessionStart: RGB(hex: 0x9a9a9a),
            .sessionEnd: RGB(hex: 0x9a9a9a),
        ],
        streamInvertedKinds: [],
        lineInvertedKinds: Set(EventKind.allCases),
        bracketsPlainTags: false,
        glow: false,
        scanLines: false,
        darkEdges: false)

    /// Amber phosphor on near-black. Every tag has the same color, so WAIT,
    /// FAIL, and WARN are inverted to mark severity by shape instead.
    static let amberCRT: OverlayTheme = {
        let amber = RGB(hex: 0xffb000)
        let severe: Set<EventKind> = [.needsInput, .error, .contextLimit]
        return OverlayTheme(
            background: RGB(hex: 0x0e0a04),
            backgroundOpacity: 0.95,
            primaryText: amber,
            secondaryText: RGB(hex: 0xe69e00),
            border: amber,
            tagColors: Dictionary(uniqueKeysWithValues: EventKind.allCases.map { ($0, amber) }),
            streamInvertedKinds: severe,
            lineInvertedKinds: severe,
            bracketsPlainTags: true,
            glow: true,
            scanLines: true,
            darkEdges: true)
    }()

    /// The color of `kind`'s tag, or the primary text color if the theme
    /// leaves the kind out.
    public func tagColor(_ kind: EventKind) -> RGB {
        tagColors[kind] ?? primaryText
    }

    public func isInverted(_ kind: EventKind, mode: PinguConfig.OverlayMode) -> Bool {
        switch mode {
        case .stream: streamInvertedKinds.contains(kind)
        case .line: lineInvertedKinds.contains(kind)
        }
    }

    /// The tag text as drawn: padded by one space on each side when inverted,
    /// in brackets when the theme brackets plain tags, else unchanged.
    public func tagLabel(_ text: String, kind: EventKind, mode: PinguConfig.OverlayMode) -> String {
        if isInverted(kind, mode: mode) { return " " + text + " " }
        if bracketsPlainTags { return "[" + text + "]" }
        return text
    }

    /// The width of the tag column, in characters: the widest label of any kind.
    public func tagColumnWidth(mode: PinguConfig.OverlayMode) -> Int {
        EventKind.allCases
            .map { tagLabel(OverlayTag.text($0), kind: $0, mode: mode).count }
            .max() ?? OverlayLine.tagWidth
    }
}

extension RGB {
    /// The WCAG relative luminance, from 0 for black to 1 for white.
    public var relativeLuminance: Double {
        func linear(_ component: UInt8) -> Double {
            let value = Double(component) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// The WCAG contrast ratio with `other`, from 1 to 21.
    public func contrast(with other: RGB) -> Double {
        let lighter = max(relativeLuminance, other.relativeLuminance)
        let darker = min(relativeLuminance, other.relativeLuminance)
        return (lighter + 0.05) / (darker + 0.05)
    }

    /// This color drawn at `opacity` over `background`.
    public func blended(over background: RGB, opacity: Double) -> RGB {
        func mix(_ top: UInt8, _ bottom: UInt8) -> UInt32 {
            UInt32((Double(top) * opacity + Double(bottom) * (1 - opacity)).rounded())
        }
        return RGB(
            hex: mix(red, background.red) << 16 | mix(green, background.green) << 8 | mix(blue, background.blue))
    }
}
