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

    /// The sound name for `kind`, or nil when the kind plays nothing. See
    /// `PinguConfig.soundName(for:defaults:)`.
    public static func name(for kind: EventKind, config: PinguConfig) -> String? {
        config.soundName(for: kind, defaults: defaults)
    }
}
