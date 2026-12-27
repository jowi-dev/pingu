import Foundation

/// Decides which received events reach the output handlers.
///
/// The router drops kinds the config turns off. It then drops repeats: an
/// event is a repeat when its repeat key matches an event delivered within
/// the repeat window. The repeat key is the source, the kind, the project,
/// and the session tty, or the session cwd when there is no tty. This also
/// collapses the Notification and PermissionRequest pair that Claude Code
/// sends for one permission prompt, because both map to `needs_input`.
///
/// A dropped repeat does not restart the window; only delivered events do.
public struct Router: Sendable {
    public private(set) var config: PinguConfig
    private var lastDelivered: [RepeatKey: Date] = [:]

    public init(config: PinguConfig) {
        self.config = config
    }

    /// Uses `config` from now on. The record of recent deliveries is kept,
    /// so an event sent just before a reload still counts for repeats.
    public mutating func update(_ config: PinguConfig) {
        self.config = config
    }

    struct RepeatKey: Hashable, Sendable {
        let source: String
        let kind: EventKind
        let project: String?
        let terminal: String?

        init(_ event: Event) {
            source = event.source
            kind = event.event
            project = event.project
            terminal = event.session?.tty ?? event.session?.cwd
        }
    }

    /// Returns true when `event`, received at `now`, should be delivered.
    /// Records the delivery so later repeats are dropped.
    public mutating func admit(_ event: Event, now: Date) -> Bool {
        guard config.isEnabled(event.event) else { return false }

        let key = RepeatKey(event)
        if let last = lastDelivered[key], now.timeIntervalSince(last) < config.repeatWindowSeconds {
            return false
        }
        lastDelivered[key] = now
        pruneExpired(now: now)
        return true
    }

    /// Forgets deliveries older than the window so the table stays small.
    private mutating func pruneExpired(now: Date) {
        guard lastDelivered.count > 256 else { return }
        lastDelivered = lastDelivered.filter { now.timeIntervalSince($0.value) < config.repeatWindowSeconds }
    }
}
