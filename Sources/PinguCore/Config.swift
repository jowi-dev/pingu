import Foundation

/// The daemon's settings, read once at startup from
/// `$XDG_CONFIG_HOME/pingu/config.json` (default `~/.config/pingu/config.json`).
///
/// Unknown keys are ignored, so later features can add keys without breaking
/// older daemons.
public struct PinguConfig: Equatable, Sendable {
    /// The repeat window used when the config does not set one.
    public static let defaultRepeatWindowSeconds: Double = 3

    /// Kinds turned off in the `events` object. Kinds not listed are on.
    public var disabledKinds: Set<EventKind>
    /// How long, in seconds, an identical event counts as a repeat.
    public var repeatWindowSeconds: Double

    public init(disabledKinds: Set<EventKind> = [], repeatWindowSeconds: Double = defaultRepeatWindowSeconds) {
        self.disabledKinds = disabledKinds
        self.repeatWindowSeconds = repeatWindowSeconds
    }

    public func isEnabled(_ kind: EventKind) -> Bool {
        !disabledKinds.contains(kind)
    }

    /// Why a config file could not be used.
    public enum LoadError: Error, Equatable, CustomStringConvertible {
        case unreadable(String)
        case notJSONObject
        case invalidValue(key: String)

        public var description: String {
            switch self {
            case .unreadable(let reason): "cannot read config: \(reason)"
            case .notJSONObject: "config is not a JSON object"
            case .invalidValue(let key): "config key \"\(key)\" has an invalid value"
            }
        }
    }

    /// Parses config JSON. Throws `LoadError` when the JSON is not an object
    /// or a known key has the wrong type.
    public static func parse(_ data: Data) throws -> PinguConfig {
        guard let object = try? JSONSerialization.jsonObject(with: data), let fields = object as? [String: Any]
        else {
            throw LoadError.notJSONObject
        }

        var config = PinguConfig()
        if let events = fields["events"] {
            guard let toggles = events as? [String: Any] else { throw LoadError.invalidValue(key: "events") }
            for (name, value) in toggles {
                // An unknown kind name is ignored like any other unknown key.
                guard let kind = EventKind(rawValue: name) else { continue }
                guard let enabled = value as? Bool else {
                    throw LoadError.invalidValue(key: "events.\(name)")
                }
                if !enabled {
                    config.disabledKinds.insert(kind)
                }
            }
        }
        if let window = fields["repeat_window_seconds"] {
            guard let seconds = window as? Double, seconds >= 0 else {
                throw LoadError.invalidValue(key: "repeat_window_seconds")
            }
            config.repeatWindowSeconds = seconds
        }
        return config
    }

    /// Loads the config at `url`. A missing file gives the defaults. An
    /// unusable file gives the defaults plus the error, so the caller can log
    /// it and keep running.
    public static func load(from url: URL) -> (config: PinguConfig, error: LoadError?) {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return (PinguConfig(), nil)
        }
        do {
            let data = try Data(contentsOf: url)
            return (try parse(data), nil)
        } catch let error as LoadError {
            return (PinguConfig(), error)
        } catch {
            return (PinguConfig(), .unreadable(error.localizedDescription))
        }
    }
}
