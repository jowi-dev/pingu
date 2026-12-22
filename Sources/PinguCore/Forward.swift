import Foundation

/// One entry of the config's `forward` list: a place the daemon also sends
/// each delivered event to.
public struct Forward: Equatable, Sendable {
    /// Where the event goes.
    public enum Target: Equatable, Sendable {
        /// A shell command run through `/bin/sh -c`. It reads the event line on stdin.
        case command(String)
        /// An http or https URL that receives the event as an HTTP POST.
        case webhook(URL)
    }

    /// How long a command or webhook may take before the daemon gives up on it.
    public static let defaultTimeout: Duration = .seconds(5)

    public var target: Target
    /// The kinds this forward receives, or `nil` for every kind.
    public var kinds: Set<EventKind>?

    public init(target: Target, kinds: Set<EventKind>? = nil) {
        self.target = target
        self.kinds = kinds
    }

    /// Why a `forward` entry was skipped. The description is the reason
    /// that the daemon logs.
    enum EntryError: Error, CustomStringConvertible {
        case notObject
        case bothTargets
        case noTarget
        case notString(key: String)
        case emptyCommand
        case badURL
        case badEvents

        var description: String {
            switch self {
            case .notObject: "is not an object"
            case .bothTargets: "has both command and webhook"
            case .noTarget: "has neither command nor webhook"
            case .notString(let key): "\(key) is not a string"
            case .emptyCommand: "command is empty"
            case .badURL: "webhook is not an http or https URL"
            case .badEvents: "events is not a list of strings"
            }
        }
    }

    /// Builds a forward from one decoded JSON entry of the `forward` list.
    static func parse(entry: Any) throws(EntryError) -> Forward {
        guard let fields = entry as? [String: Any] else { throw .notObject }
        let command = fields["command"]
        let webhook = fields["webhook"]

        let target: Target
        switch (command, webhook) {
        case (.some, .some):
            throw .bothTargets
        case (nil, nil):
            throw .noTarget
        case (.some(let value), nil):
            guard let text = value as? String else { throw .notString(key: "command") }
            guard !text.isEmpty else { throw .emptyCommand }
            target = .command(text)
        case (nil, .some(let value)):
            guard let text = value as? String else { throw .notString(key: "webhook") }
            guard
                let url = URL(string: text),
                let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
                url.host?.isEmpty == false
            else {
                throw .badURL
            }
            target = .webhook(url)
        }

        var kinds: Set<EventKind>?
        if let events = fields["events"] {
            guard let names = events as? [Any], let strings = names as? [String] else { throw .badEvents }
            // An unknown kind name is ignored, like unknown names in the top-level `events` object.
            kinds = Set(strings.compactMap(EventKind.init(rawValue:)))
        }
        return Forward(target: target, kinds: kinds)
    }
}

extension Forward {
    /// Builds the output handler that delivers events to this forward. When
    /// `kinds` is set, the handler ignores events of other kinds.
    ///
    /// - Parameters:
    ///   - timeout: how long a command or request may take.
    ///   - runner: starts command processes, injectable for tests.
    ///   - log: where failures are reported, stderr by default.
    public func makeHandler(
        timeout: Duration = Forward.defaultTimeout,
        runner: any ProcessRunner = ShellProcessRunner(),
        log: @escaping @Sendable (String) -> Void = StandardError.write
    ) -> any OutputHandler {
        let handler: any OutputHandler =
            switch target {
            case .command(let command):
                CommandForwardHandler(command: command, timeout: timeout, runner: runner, log: log)
            case .webhook(let url):
                WebhookForwardHandler(url: url, timeout: timeout, log: log)
            }
        guard let kinds else { return handler }
        return KindFilteredHandler(kinds: kinds, wrapped: handler)
    }
}

/// Passes on only events whose kind is in `kinds`.
struct KindFilteredHandler: OutputHandler {
    let kinds: Set<EventKind>
    let wrapped: any OutputHandler

    func handle(_ event: Event) async {
        guard kinds.contains(event.event) else { return }
        await wrapped.handle(event)
    }
}
