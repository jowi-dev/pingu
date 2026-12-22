import Foundation
import PinguCore

/// A color as 8-bit red, green, and blue components.
public struct RGB: Equatable, Sendable {
    public var red: UInt8
    public var green: UInt8
    public var blue: UInt8

    /// Splits a 24-bit value such as `0x3ecf8e` into its components.
    public init(hex: UInt32) {
        red = UInt8((hex >> 16) & 0xff)
        green = UInt8((hex >> 8) & 0xff)
        blue = UInt8(hex & 0xff)
    }
}

/// The short colored tag the overlay shows for an event kind.
public struct OverlayTag: Equatable, Sendable {
    public var text: String
    public var color: RGB

    public init(text: String, color: RGB) {
        self.text = text
        self.color = color
    }

    /// The tag for `kind`. OK, WAIT, FAIL, and DONE come from the overlay
    /// design. Context limit uses WAIT's amber as WARN, and session start
    /// and end show a gray INFO.
    public init(_ kind: EventKind) {
        switch kind {
        case .taskComplete: self.init(text: "OK", color: RGB(hex: 0x3ecf8e))
        case .needsInput: self.init(text: "WAIT", color: RGB(hex: 0xf5b74f))
        case .error: self.init(text: "FAIL", color: RGB(hex: 0xff6b6b))
        case .jobDone: self.init(text: "DONE", color: RGB(hex: 0x7fb2ff))
        case .contextLimit: self.init(text: "WARN", color: RGB(hex: 0xf5b74f))
        case .sessionStart, .sessionEnd: self.init(text: "INFO", color: RGB(hex: 0x9a9a9a))
        }
    }
}

/// The columns of one overlay line: time, tag, project, source, and message.
public struct OverlayLine: Equatable, Sendable {
    /// The widest tag, so tags line up in stream mode.
    public static let tagWidth = 4
    public static let projectWidth = 14
    public static let sourceWidth = 8
    /// The opacity of the oldest lines in stream mode.
    public static let minimumOpacity = 0.7

    /// The local time as `HH:mm:ss`, or `--:--:--` when the event's time
    /// is missing or does not parse.
    public var time: String
    public var tag: OverlayTag
    /// The project, or `-` when the event names none.
    public var project: String
    public var source: String
    /// The title, then `: ` and the body when there is one, on one line.
    public var message: String

    public init(_ event: Event, timeZone: TimeZone = .current) {
        time = Self.clockTime(event.time, timeZone: timeZone)
        tag = OverlayTag(event.event)
        project = event.project.flatMap { $0.isEmpty ? nil : $0 } ?? "-"
        source = event.source
        var text = event.title
        if let body = event.body, !body.isEmpty {
            text += ": " + body
        }
        message = Self.singleLine(text)
    }

    /// Pads `text` with spaces to `width` characters, or cuts it to `width`
    /// characters ending in an ellipsis, so columns line up.
    public static func fit(_ text: String, width: Int) -> String {
        if text.count <= width {
            return text + String(repeating: " ", count: width - text.count)
        }
        return String(text.prefix(width - 1)) + "…"
    }

    /// The opacity of a stream line. `age` is 0 for the newest line and
    /// grows by one for each newer line. Each step dims by 10 percent until
    /// `minimumOpacity`.
    public static func opacity(age: Int) -> Double {
        max(minimumOpacity, 1.0 - 0.1 * Double(max(0, age)))
    }

    private static func clockTime(_ time: String?, timeZone: TimeZone) -> String {
        guard let time, let date = parse(time) else { return "--:--:--" }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
        return [parts.hour, parts.minute, parts.second]
            .map { String(format: "%02d", $0 ?? 0) }
            .joined(separator: ":")
    }

    private static func parse(_ time: String) -> Date? {
        let plain = ISO8601DateFormatter()
        if let date = plain.date(from: time) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: time)
    }

    /// Replaces line breaks with spaces, so one event never spans two rows.
    private static func singleLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ")
    }
}
