import Foundation

/// The daemon's settings, read at startup and again on SIGHUP from
/// `$XDG_CONFIG_HOME/pingu/config.json` (default `~/.config/pingu/config.json`).
///
/// Unknown keys are ignored, so later features can add keys without breaking
/// older daemons.
public struct PinguConfig: Equatable, Sendable {
    /// The repeat window used when the config does not set one.
    public static let defaultRepeatWindowSeconds: Double = 3
    /// The sound volume used when the config does not set one.
    public static let defaultSoundVolume: Double = 0.3

    /// How the overlay shows events, set by `overlay.mode`.
    public enum OverlayMode: String, Sendable {
        /// A log-tail panel near the top of the screen, one line per event.
        case stream
        /// A thin bar along the bottom of the screen with only the latest event.
        case line
    }

    /// The overlay's colors and effects, set by `overlay.theme`. The colors
    /// themselves live with the drawing code; this names which set to use.
    public enum OverlayTheme: String, Sendable, CaseIterable {
        /// White text on black with one color per tag. Written `default`.
        case standard = "default"
        /// Amber on near-black with glow and scan lines, like an old CRT.
        case amberCRT = "amber-crt"
    }

    /// Kinds turned off in the `events` object. Kinds not listed are on.
    public var disabledKinds: Set<EventKind>
    /// How long, in seconds, an identical event counts as a repeat.
    public var repeatWindowSeconds: Double
    /// The overlay mode. Defaults to `stream`.
    public var overlayMode: OverlayMode
    /// True when `overlay.mode` is `notify`, which sends each event to a
    /// desktop notification instead of the overlay. Only Linux accepts
    /// `notify`. Defaults to false.
    public var desktopNotifications: Bool
    /// The overlay theme. Defaults to `standard`.
    public var overlayTheme: OverlayTheme
    /// Whether events play a sound, set by `sound.enabled`. Defaults to true.
    public var soundEnabled: Bool
    /// The sound volume from 0 to 1, set by `sound.volume`.
    public var soundVolume: Double
    /// Sound names that replace the defaults, set by `sound.names`. An empty
    /// name silences that kind. Kinds not listed keep the platform default.
    public var soundNames: [EventKind: String]
    /// Where else to send each delivered event, from the `forward` list.
    public var forwards: [Forward]
    /// Problems that did not stop the config from loading, such as a skipped
    /// `forward` entry or an `overlay.mode` this platform cannot draw. The
    /// daemon logs each one when it loads the config.
    public var warnings: [String]

    public init(
        disabledKinds: Set<EventKind> = [],
        repeatWindowSeconds: Double = defaultRepeatWindowSeconds,
        overlayMode: OverlayMode = .stream,
        desktopNotifications: Bool = false,
        overlayTheme: OverlayTheme = .standard,
        soundEnabled: Bool = true,
        soundVolume: Double = defaultSoundVolume,
        soundNames: [EventKind: String] = [:],
        forwards: [Forward] = [],
        warnings: [String] = []
    ) {
        self.disabledKinds = disabledKinds
        self.repeatWindowSeconds = repeatWindowSeconds
        self.overlayMode = overlayMode
        self.desktopNotifications = desktopNotifications
        self.overlayTheme = overlayTheme
        self.soundEnabled = soundEnabled
        self.soundVolume = soundVolume
        self.soundNames = soundNames
        self.forwards = forwards
        self.warnings = warnings
    }

    /// The sound name for `kind`, or nil when the kind plays nothing.
    /// `sound.names` wins over the platform's `defaults`, and an empty name
    /// silences the kind. `sound.enabled: false` silences every kind.
    public func soundName(for kind: EventKind, defaults: [EventKind: String]) -> String? {
        guard soundEnabled else { return nil }
        let name = soundNames[kind] ?? defaults[kind]
        guard let name, !name.isEmpty else { return nil }
        return name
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

    /// Parses config JSON for `platform`. Throws `LoadError` when the JSON is
    /// not an object or a known key has the wrong type.
    ///
    /// The top-level `"macos"` and `"linux"` objects take the same keys as
    /// the top level. The one for `platform` is merged over the top-level
    /// keys before parsing, one key at a time. A nested object such as
    /// `overlay` is merged the same way. Any other value, a list included,
    /// replaces the top-level value. The other platform's section is ignored.
    ///
    /// An invalid entry inside the `forward` list does not throw. The entry
    /// is skipped and a line naming its index and the reason goes into
    /// `warnings`. A `forward` value that is not a list does throw.
    public static func parse(_ data: Data, platform: Platform = .current) throws -> PinguConfig {
        guard let object = try? JSONSerialization.jsonObject(with: data), var fields = object as? [String: Any]
        else {
            throw LoadError.notJSONObject
        }
        if let section = fields[platform.rawValue] {
            guard let overrides = section as? [String: Any] else {
                throw LoadError.invalidValue(key: platform.rawValue)
            }
            fields = merge(overrides, over: fields)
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
        if let overlay = fields["overlay"] {
            try parseOverlay(overlay, platform: platform, into: &config)
        }
        if let sound = fields["sound"] {
            try parseSound(sound, into: &config)
        }
        if let forward = fields["forward"] {
            guard let entries = forward as? [Any] else { throw LoadError.invalidValue(key: "forward") }
            for (index, entry) in entries.enumerated() {
                do {
                    config.forwards.append(try Forward.parse(entry: entry))
                } catch {
                    config.warnings.append("forward[\(index)] skipped: \(error)")
                }
            }
        }
        return config
    }

    /// Merges `overrides` over `base` one key at a time. When both values
    /// for a key are objects, they are merged the same way.
    private static func merge(_ overrides: [String: Any], over base: [String: Any]) -> [String: Any] {
        var merged = base
        for (key, value) in overrides {
            if let inner = value as? [String: Any], let baseInner = base[key] as? [String: Any] {
                merged[key] = merge(inner, over: baseInner)
            } else {
                merged[key] = value
            }
        }
        return merged
    }

    /// Parses the `overlay` object. A mode name that this platform cannot
    /// draw does not throw: it adds a warning and leaves the mode at `stream`,
    /// so one machine's style never breaks the rest of a shared file.
    private static func parseOverlay(_ value: Any, platform: Platform, into config: inout PinguConfig) throws {
        guard let overlay = value as? [String: Any] else { throw LoadError.invalidValue(key: "overlay") }
        if let mode = overlay["mode"] {
            guard let name = mode as? String else { throw LoadError.invalidValue(key: "overlay.mode") }
            if let parsed = OverlayMode(rawValue: name) {
                config.overlayMode = parsed
            } else if name == "notify" && platform == .linux {
                config.desktopNotifications = true
            } else {
                config.warnings.append(#"overlay.mode "\#(name)" is not available on \#(platform.rawValue); using stream"#)
            }
        }
        if let theme = overlay["theme"] {
            guard let name = theme as? String, let parsed = OverlayTheme(rawValue: name) else {
                throw LoadError.invalidValue(key: "overlay.theme")
            }
            config.overlayTheme = parsed
        }
    }

    private static func parseSound(_ value: Any, into config: inout PinguConfig) throws {
        guard let sound = value as? [String: Any] else { throw LoadError.invalidValue(key: "sound") }
        if let enabled = sound["enabled"] {
            guard let flag = enabled as? Bool else { throw LoadError.invalidValue(key: "sound.enabled") }
            config.soundEnabled = flag
        }
        if let volume = sound["volume"] {
            guard let level = volume as? Double, (0...1).contains(level) else {
                throw LoadError.invalidValue(key: "sound.volume")
            }
            config.soundVolume = level
        }
        if let names = sound["names"] {
            guard let table = names as? [String: Any] else { throw LoadError.invalidValue(key: "sound.names") }
            for (kindName, value) in table {
                // An unknown kind name is ignored like any other unknown key.
                guard let kind = EventKind(rawValue: kindName) else { continue }
                guard let soundName = value as? String else {
                    throw LoadError.invalidValue(key: "sound.names.\(kindName)")
                }
                config.soundNames[kind] = soundName
            }
        }
    }

    /// Loads the config at `url`. A missing file gives the defaults. An
    /// unusable file gives the defaults plus the error, so the caller can log
    /// it and keep running.
    public static func load(
        from url: URL, platform: Platform = .current
    ) -> (config: PinguConfig, error: LoadError?) {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return (PinguConfig(), nil)
        }
        do {
            let data = try Data(contentsOf: url)
            return (try parse(data, platform: platform), nil)
        } catch let error as LoadError {
            return (PinguConfig(), error)
        } catch {
            return (PinguConfig(), .unreadable(error.localizedDescription))
        }
    }
}
