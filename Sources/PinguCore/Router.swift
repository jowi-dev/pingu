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
///
/// A `session_end` from a source other than Claude replaces Claude's own
/// `session_end` for the same terminal. A tool such as tskmstr sends its
/// event, with a reason in the title, just before it kills the session.
/// Claude Code then sends a generic "Session ended" event. The router drops
/// that Claude event when it arrives within `sessionEndReasonWindowSeconds`
/// of the other tool's event for the same terminal. When the other tool's
/// event set `tmux_pane`, the terminal matches by pane. Otherwise it matches
/// by `cwd`. When Claude's event arrives first, both are delivered.
public struct Router: Sendable {
    /// How long another tool's `session_end` replaces Claude's, in seconds.
    public static let sessionEndReasonWindowSeconds: TimeInterval = 10

    public private(set) var config: PinguConfig
    private var lastDelivered: [RepeatKey: Date] = [:]
    /// When another tool last delivered a `session_end` for each terminal.
    private var sessionEndReasons: [Terminal: Date] = [:]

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

    /// The terminal a `session_end` names, for matching another tool's event
    /// to Claude's.
    enum Terminal: Hashable, Sendable {
        case pane(String)
        case cwd(String)
    }

    /// Returns true when `event`, received at `now`, should be delivered.
    /// Records the delivery so later repeats are dropped.
    public mutating func admit(_ event: Event, now: Date) -> Bool {
        guard config.isEnabled(event.event) else { return false }
        if isReplacedSessionEnd(event, now: now) { return false }

        let key = RepeatKey(event)
        if let last = lastDelivered[key], now.timeIntervalSince(last) < config.repeatWindowSeconds {
            return false
        }
        lastDelivered[key] = now
        recordSessionEndReason(event, now: now)
        pruneExpired(now: now)
        return true
    }

    /// True when `event` is Claude's `session_end` and another tool delivered
    /// a `session_end` for its pane or cwd within the reason window.
    private func isReplacedSessionEnd(_ event: Event, now: Date) -> Bool {
        guard event.event == .sessionEnd, event.source == ClaudeHook.source else { return false }
        let terminals = [event.session?.tmuxPane.map(Terminal.pane), event.session?.cwd.map(Terminal.cwd)]
        return terminals.contains { terminal in
            guard let terminal, let delivered = sessionEndReasons[terminal] else { return false }
            return now.timeIntervalSince(delivered) < Self.sessionEndReasonWindowSeconds
        }
    }

    /// Remembers the terminal of a `session_end` that another tool delivered.
    private mutating func recordSessionEndReason(_ event: Event, now: Date) {
        guard event.event == .sessionEnd, event.source != ClaudeHook.source else { return }
        if let pane = event.session?.tmuxPane {
            sessionEndReasons[.pane(pane)] = now
        } else if let cwd = event.session?.cwd {
            sessionEndReasons[.cwd(cwd)] = now
        }
    }

    /// Forgets deliveries older than the window so the table stays small.
    private mutating func pruneExpired(now: Date) {
        if lastDelivered.count > 256 {
            lastDelivered = lastDelivered.filter { now.timeIntervalSince($0.value) < config.repeatWindowSeconds }
        }
        if sessionEndReasons.count > 256 {
            sessionEndReasons = sessionEndReasons.filter {
                now.timeIntervalSince($0.value) < Self.sessionEndReasonWindowSeconds
            }
        }
    }
}
