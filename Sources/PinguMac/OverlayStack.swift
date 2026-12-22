import Foundation
import PinguCore

/// The events the open overlay shows, and when it dismisses itself.
///
/// Events append in arrival order, newest last, like `tail -f`. Each new
/// event moves the dismiss time to `dismissDelay` seconds after it. The
/// stack keeps only the newest `maxLines` events but counts every event
/// since the overlay opened, for one-line mode's "+N more".
public struct OverlayStack: Sendable {
    /// Seconds the overlay stays open after the last event.
    public static let dismissDelay: TimeInterval = 4
    /// The most lines stream mode shows by default.
    public static let defaultMaxLines = 8

    public let maxLines: Int
    /// The events on screen, oldest first.
    public private(set) var events: [Event] = []
    /// When the overlay should close, or nil when it is not open.
    public private(set) var dismissDate: Date?
    private var total = 0

    public init(maxLines: Int = defaultMaxLines) {
        self.maxLines = maxLines
    }

    public var latest: Event? { events.last }

    /// How many events arrived since the overlay opened, not counting the latest.
    public var moreCount: Int { max(0, total - 1) }

    public mutating func append(_ event: Event, now: Date) {
        events.append(event)
        if events.count > maxLines {
            events.removeFirst(events.count - maxLines)
        }
        total += 1
        dismissDate = now.addingTimeInterval(Self.dismissDelay)
    }

    public func isExpired(now: Date) -> Bool {
        guard let dismissDate else { return false }
        return now >= dismissDate
    }

    /// Empties the stack when the overlay closes.
    public mutating func clear() {
        events = []
        total = 0
        dismissDate = nil
    }
}
