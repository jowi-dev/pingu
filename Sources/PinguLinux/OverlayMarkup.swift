import Foundation
import PinguCore
import PinguOverlay

/// Builds the Pango markup the Linux overlay draws.
///
/// Each function returns one line of markup. Colored `<span>` elements stand
/// in for the macOS overlay's attributed strings, so both overlays show the
/// same columns, colors, and tag shapes. Event text is escaped, so a title
/// with `<` or `&` shows as written.
public enum OverlayMarkup {
    /// The stream panel's header, such as `$ tail -f ~/.local/state/pingu/events.log`.
    public static func header(_ text: String, theme: OverlayTheme) -> String {
        span(text, color: theme.secondaryText)
    }

    /// One stream row: time, tag, project, source, and message. `opacity`
    /// dims the whole row, from `OverlayLine.opacity(age:)`.
    public static func streamRow(_ line: OverlayLine, theme: OverlayTheme, opacity: Double) -> String {
        let label = theme.tagLabel(line.tag.text, kind: line.kind, mode: .stream)
        let padding = String(repeating: " ", count: max(0, theme.tagColumnWidth(mode: .stream) - label.count) + 2)
        return span(line.time + "  ", color: theme.secondaryText, opacity: opacity)
            + tag(label, line: line, theme: theme, mode: .stream, opacity: opacity)
            + padding
            + span(OverlayLine.fit(line.project, width: OverlayLine.projectWidth) + " ", color: theme.primaryText, opacity: opacity)
            + span(OverlayLine.fit(line.source, width: OverlayLine.sourceWidth) + " ", color: theme.secondaryText, opacity: opacity)
            + span(line.message, color: theme.primaryText, opacity: opacity)
    }

    /// The one-line bar for the latest event: the tag, and the project,
    /// source, and message after it. They are separate so the renderer can
    /// put a gap between them.
    public static func bar(_ line: OverlayLine, theme: OverlayTheme) -> (tag: String, rest: String) {
        let label = theme.tagLabel(line.tag.text, kind: line.kind, mode: .line)
        let rest =
            span(line.project + "  ", color: theme.primaryText)
            + span(line.source + "  ", color: theme.secondaryText)
            + span(line.message, color: theme.primaryText)
        return (tag(label, line: line, theme: theme, mode: .line, opacity: nil), rest)
    }

    /// The bar's "+N more" count of the other events since it opened.
    public static func more(_ count: Int, theme: OverlayTheme) -> String {
        span("+\(count) more", color: theme.secondaryText)
    }

    /// An inverted tag is background-colored text on a block of the tag's
    /// color. Any other tag is bold text in the tag's color.
    private static func tag(
        _ label: String, line: OverlayLine, theme: OverlayTheme, mode: PinguConfig.OverlayMode, opacity: Double?
    ) -> String {
        if theme.isInverted(line.kind, mode: mode) {
            let alpha = opacity.map { " bgalpha=\"\(percent($0))\"" } ?? ""
            return "<span foreground=\"\(hex(theme.background))\" background=\"\(hex(line.tag.color))\"\(alpha)"
                + " weight=\"bold\">\(escape(label))</span>"
        }
        return span(label, color: line.tag.color, opacity: opacity, bold: true)
    }

    private static func span(_ text: String, color: RGB, opacity: Double? = nil, bold: Bool = false) -> String {
        var attributes = "foreground=\"\(hex(color))\""
        if let opacity { attributes += " alpha=\"\(percent(opacity))\"" }
        if bold { attributes += " weight=\"bold\"" }
        return "<span \(attributes)>\(escape(text))</span>"
    }

    private static func hex(_ color: RGB) -> String {
        String(format: "#%02x%02x%02x", color.red, color.green, color.blue)
    }

    private static func percent(_ opacity: Double) -> String {
        "\(Int((opacity * 100).rounded()))%"
    }

    /// Escapes the characters that Pango markup treats as syntax.
    static func escape(_ text: String) -> String {
        var escaped = ""
        for character in text {
            switch character {
            case "&": escaped += "&amp;"
            case "<": escaped += "&lt;"
            case ">": escaped += "&gt;"
            case "\"": escaped += "&quot;"
            case "'": escaped += "&apos;"
            default: escaped.append(character)
            }
        }
        return escaped
    }
}
