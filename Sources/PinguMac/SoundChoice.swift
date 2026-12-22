import Foundation
import PinguCore

/// Picks the system sound an event plays.
public enum SoundChoice {
    /// Short, quiet sounds from `/System/Library/Sounds`. Session start and
    /// end are silent by default because they need no attention.
    public static let defaults: [EventKind: String] = [
        .taskComplete: "Glass",
        .needsInput: "Ping",
        .error: "Basso",
        .jobDone: "Hero",
        .contextLimit: "Pop",
    ]

    /// The sound name for `kind`, or nil when the kind plays nothing.
    /// `sound.names` in the config wins over the defaults, and an empty name
    /// silences the kind. `sound.enabled: false` silences every kind.
    public static func name(for kind: EventKind, config: PinguConfig) -> String? {
        guard config.soundEnabled else { return nil }
        let name = config.soundNames[kind] ?? defaults[kind]
        guard let name, !name.isEmpty else { return nil }
        return name
    }
}
