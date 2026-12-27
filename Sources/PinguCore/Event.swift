import Foundation

/// The kind of thing that happened. The raw values are the wire names used in
/// the `event` field of an event line. Decoding an unknown name fails, so the
/// daemon rejects an event with an unknown kind as malformed.
public enum EventKind: String, Codable, CaseIterable, Sendable {
    case taskComplete = "task_complete"
    case needsInput = "needs_input"
    case error = "error"
    case jobDone = "job_done"
    case sessionStart = "session_start"
    case sessionEnd = "session_end"
    case contextLimit = "context_limit"

    /// The short tag shown for this kind. OK, WAIT, FAIL, and DONE come from
    /// the overlay design. Context limit shows WARN, and session start and
    /// end show INFO.
    public var tag: String {
        switch self {
        case .taskComplete: "OK"
        case .needsInput: "WAIT"
        case .error: "FAIL"
        case .jobDone: "DONE"
        case .contextLimit: "WARN"
        case .sessionStart, .sessionEnd: "INFO"
        }
    }
}

/// What the daemon needs to find the terminal an event came from, for
/// click-to-focus and for the check that skips events from a focused
/// terminal. Every field is optional because senders fill in only what they
/// can find.
public struct SessionInfo: Codable, Equatable, Sendable {
    public var terminalBundleID: String?
    public var tty: String?
    public var cwd: String?
    /// The path of the tmux server's socket, when the sender runs in tmux.
    public var tmuxSocket: String?
    /// The tmux pane id, such as `%81`, when the sender runs in tmux.
    public var tmuxPane: String?

    public init(
        terminalBundleID: String? = nil, tty: String? = nil, cwd: String? = nil,
        tmuxSocket: String? = nil, tmuxPane: String? = nil
    ) {
        self.terminalBundleID = terminalBundleID
        self.tty = tty
        self.cwd = cwd
        self.tmuxSocket = tmuxSocket
        self.tmuxPane = tmuxPane
    }

    enum CodingKeys: String, CodingKey {
        case terminalBundleID = "terminal_bundle_id"
        case tty
        case cwd
        case tmuxSocket = "tmux_socket"
        case tmuxPane = "tmux_pane"
    }
}

/// One event, as sent over the socket and stored in `events.log`.
///
/// On the wire an event is one line of JSON with snake_case keys. `source`,
/// `event`, and `title` are required; every other field is optional. The
/// daemon fills in `time` when the sender leaves it out.
public struct Event: Codable, Equatable, Sendable {
    /// The most lines of `detail` an event keeps.
    public static let maxDetailLines = 20
    /// The most bytes of `detail` an event keeps.
    public static let maxDetailBytes = 4096

    /// The sending tool, such as `claude` or `tskmstr`.
    public var source: String
    public var event: EventKind
    public var title: String
    public var body: String?
    public var project: String?
    /// The tail of a failed command's output. See `capDetail(_:)`.
    public var detail: String?
    public var session: SessionInfo?
    /// An ISO 8601 timestamp.
    public var time: String?

    public init(
        source: String,
        event: EventKind,
        title: String,
        body: String? = nil,
        project: String? = nil,
        detail: String? = nil,
        session: SessionInfo? = nil,
        time: String? = nil
    ) {
        self.source = source
        self.event = event
        self.title = title
        self.body = body
        self.project = project
        self.detail = detail
        self.session = session
        self.time = time
    }

    /// Decodes one event from a line of JSON. Throws when the line is not
    /// valid JSON, a required field is missing, or the kind is unknown.
    public static func decode(line: Data) throws -> Event {
        try JSONDecoder().decode(Event.self, from: line)
    }

    /// Encodes the event as one line of JSON with no trailing newline.
    /// JSON escapes newlines inside strings, so the result never spans lines.
    public func encodedLine() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    /// Keeps the tail of `text`: at most the last `maxDetailLines` lines and
    /// at most the last `maxDetailBytes` bytes of UTF-8, whichever is smaller.
    /// The byte cut never splits a character.
    public static func capDetail(_ text: String) -> String {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        // A trailing newline produces an empty last element that is not a line.
        if lines.count > 1, lines.last?.isEmpty == true {
            lines.removeLast()
        }
        var result = lines.suffix(maxDetailLines).joined(separator: "\n")
        let utf8 = result.utf8
        if utf8.count > maxDetailBytes {
            var start = utf8.index(utf8.endIndex, offsetBy: -maxDetailBytes)
            // Move forward to the next character boundary so no character is split.
            while start < result.endIndex, start.samePosition(in: result) == nil {
                start = utf8.index(after: start)
            }
            result = String(result[start...])
        }
        return result
    }
}
