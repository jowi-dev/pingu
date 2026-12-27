import Foundation

/// Turns received lines into delivered events.
///
/// For each line the pipeline decodes the event, sets `time` when the sender
/// left it out, caps `detail`, asks the router whether to deliver it, and
/// queues it for every output handler. It never stores or logs the text of a
/// line it rejects, only the reason.
public actor EventPipeline {
    /// The largest line the daemon accepts, in bytes.
    public static let maxLineBytes = 64 * 1024

    /// What happened to one received line.
    public enum Outcome: Equatable, Sendable {
        case delivered(Event)
        case dropped
        case rejected(String)
    }

    private var router: Router
    private let queues: [HandlerQueue]
    private let clock: @Sendable () -> Date
    private let log: @Sendable (String) -> Void

    /// - Parameters:
    ///   - config: the daemon's settings.
    ///   - handlers: every handler receives each delivered event.
    ///   - clock: the current time, injectable for tests.
    ///   - log: where rejected lines are reported, stderr by default.
    public init(
        config: PinguConfig,
        handlers: [any OutputHandler],
        clock: @escaping @Sendable () -> Date = Date.init,
        log: @escaping @Sendable (String) -> Void = StandardError.write
    ) {
        self.router = Router(config: config)
        self.queues = handlers.map(HandlerQueue.init)
        self.clock = clock
        self.log = log
    }

    /// Processes one line, without its trailing newline.
    @discardableResult
    public func receive(_ line: Data) -> Outcome {
        guard line.count <= Self.maxLineBytes else {
            return reject("line is longer than \(Self.maxLineBytes) bytes")
        }
        var event: Event
        do {
            event = try Event.decode(line: line)
        } catch {
            return reject("malformed event (\(Self.describe(error)))")
        }

        let now = clock()
        if event.time == nil {
            event.time = ISO8601DateFormatter().string(from: now)
        }
        if let detail = event.detail {
            event.detail = Event.capDetail(detail)
        }

        guard router.admit(event, now: now) else { return .dropped }
        for queue in queues {
            queue.enqueue(event)
        }
        return .delivered(event)
    }

    /// Uses `config` for the lines received from now on, and queues it for
    /// every handler behind the events already queued.
    public func apply(_ config: PinguConfig) {
        router.update(config)
        for queue in queues {
            queue.enqueue(config)
        }
    }

    /// Stops the handler queues after they finish the events already queued.
    public func finish() async {
        for queue in queues {
            await queue.finish()
        }
    }

    private func reject(_ reason: String) -> Outcome {
        log("pingud: skipped line: \(reason)")
        return .rejected(reason)
    }

    /// Describes a decoding error without quoting any of the line's content.
    private static func describe(_ error: any Error) -> String {
        switch error {
        case DecodingError.keyNotFound(let key, _):
            "missing \(key.stringValue)"
        case DecodingError.typeMismatch(_, let context), DecodingError.valueNotFound(_, let context):
            "bad \(context.codingPath.map(\.stringValue).joined(separator: "."))"
        case DecodingError.dataCorrupted(let context) where !context.codingPath.isEmpty:
            "bad \(context.codingPath.map(\.stringValue).joined(separator: "."))"
        default:
            "not JSON"
        }
    }
}

/// Feeds one handler its events and config changes in order on its own task,
/// so a slow handler only delays itself.
final class HandlerQueue: Sendable {
    private enum Item: Sendable {
        case event(Event)
        case config(PinguConfig)
    }

    private let continuation: AsyncStream<Item>.Continuation
    private let task: Task<Void, Never>

    init(_ handler: any OutputHandler) {
        let (stream, continuation) = AsyncStream<Item>.makeStream()
        self.continuation = continuation
        self.task = Task {
            for await item in stream {
                switch item {
                case .event(let event): await handler.handle(event)
                case .config(let config): await handler.apply(config)
                }
            }
        }
    }

    func enqueue(_ event: Event) {
        continuation.yield(.event(event))
    }

    func enqueue(_ config: PinguConfig) {
        continuation.yield(.config(config))
    }

    func finish() async {
        continuation.finish()
        await task.value
    }
}
