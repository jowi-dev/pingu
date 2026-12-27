import Foundation
import PinguCore
import PinguOverlay

/// Builds the `notify-send` command line for an event.
///
/// The desktop's notification server (Plasma, GNOME Shell, mako, dunst, and
/// others) draws the notification. The summary is the event's tag, project,
/// and title, as in "WAIT pingu: Permission needed". The body is the event's
/// body and source.
public enum LinuxNotification {
    /// How long the notification stays up, in milliseconds. It matches the
    /// macOS overlay's four seconds. Some notification servers ignore it.
    public static let expireMilliseconds = 4000

    /// The arguments to pass to `notify-send`, without the program name.
    public static func arguments(for event: Event) -> [String] {
        let urgency =
            switch event.event {
            case .sessionStart, .sessionEnd: "low"
            default: "normal"
            }
        let project = event.project.map { " \($0):" } ?? ""
        let summary = "\(event.event.tag)\(project) \(event.title)"
        let body = [event.body, event.source].compactMap { $0 }.joined(separator: " · ")
        // "--" ends the options, so a title that starts with "-" is still the summary.
        return [
            "--app-name=pingu", "--urgency=\(urgency)", "--expire-time=\(expireMilliseconds)",
            "--", summary, body,
        ]
    }
}

/// Picks and finds the sound file an event plays on Linux.
public enum LinuxSound {
    /// Names from the freedesktop sound theme. Session start and end are
    /// silent by default because they need no attention.
    public static let defaults: [EventKind: String] = [
        .taskComplete: "complete",
        .needsInput: "message-new-instant",
        .error: "dialog-error",
        .jobDone: "bell",
        .contextLimit: "dialog-warning",
    ]

    static let extensions = ["oga", "ogg", "wav"]

    /// The file for a sound name, or nil when there is none.
    ///
    /// An absolute path is used as it is. Any other name is looked up in the
    /// freedesktop theme, at `sounds/freedesktop/stereo/<name>.oga` (or
    /// `.ogg`, or `.wav`) under each directory of `XDG_DATA_DIRS`, in order.
    /// `XDG_DATA_DIRS` defaults to `/usr/local/share:/usr/share`.
    public static func file(
        named name: String,
        environment: [String: String],
        fileExists: (String) -> Bool = FileManager.default.fileExists(atPath:)
    ) -> String? {
        if name.hasPrefix("/") {
            return fileExists(name) ? name : nil
        }
        let dataDirs = environment["XDG_DATA_DIRS"].flatMap { $0.isEmpty ? nil : $0 } ?? "/usr/local/share:/usr/share"
        for directory in dataDirs.split(separator: ":") {
            for ext in extensions {
                let candidate = "\(directory)/sounds/freedesktop/stereo/\(name).\(ext)"
                if fileExists(candidate) { return candidate }
            }
        }
        return nil
    }
}

/// The on-screen overlay as the Linux handler uses it. `LinuxOverlay` in
/// PinguLinuxOverlay draws it with GTK. Both methods may be called from any
/// thread.
public protocol LinuxOverlayDisplay: Sendable {
    /// Shows `event` in the overlay.
    func show(_ event: Event)
    /// Draws later events with `mode` and `theme`.
    func apply(mode: PinguConfig.OverlayMode, theme: OverlayTheme)
}

/// The Linux output handler: shows each event in the overlay, or in a desktop
/// notification with `notify-send` when the config's mode is `notify` or
/// there is no overlay, and plays a sound with PipeWire's `pw-play`.
///
/// Wayland does not let other programs ask which window has focus, so the
/// handler asks tmux instead. When the event came from a tmux pane that a
/// focused tmux client is showing, the handler shows nothing and plays
/// nothing. Events from outside tmux are always shown. Clicking an event
/// does not focus the terminal.
public actor LinuxAlertHandler: OutputHandler {
    private var config: PinguConfig
    private let environment: [String: String]
    private let fileExists: @Sendable (String) -> Bool
    private let run: @Sendable ([String]) -> Void
    private let overlay: (any LinuxOverlayDisplay)?
    private let log: @Sendable (String) -> Void
    private let isFocused: @Sendable (Event) -> Bool

    /// - Parameters:
    ///   - config: the daemon's settings, which pick notify mode, the
    ///     overlay style, the sounds, and the volume.
    ///   - environment: the daemon's environment, which gives `XDG_DATA_DIRS`.
    ///   - fileExists: checks for sound files, injectable for tests.
    ///   - run: starts a command, given as program name and arguments, and
    ///     does not wait for it. By default it runs the program from `PATH`.
    ///   - log: where a missing sound is reported, stderr by default.
    ///   - overlay: the on-screen overlay, or nil when the compositor has no
    ///     layer-shell. Without one, every event goes to desktop
    ///     notifications.
    ///   - isFocused: returns true when the event's terminal already has
    ///     focus. By default it asks tmux, through `TmuxFocus`.
    public init(
        config: PinguConfig,
        environment: [String: String],
        fileExists: @escaping @Sendable (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        run: @escaping @Sendable ([String]) -> Void = LinuxAlertHandler.runDetached,
        log: @escaping @Sendable (String) -> Void = StandardError.write,
        overlay: (any LinuxOverlayDisplay)? = nil,
        isFocused: @escaping @Sendable (Event) -> Bool = { TmuxFocus.isFocused(session: $0.session) }
    ) {
        self.config = config
        self.environment = environment
        self.fileExists = fileExists
        self.run = run
        self.log = log
        self.overlay = overlay
        self.isFocused = isFocused
    }

    public func handle(_ event: Event) async {
        if isFocused(event) { return }
        if let overlay, !config.desktopNotifications {
            overlay.show(event)
        } else {
            run(["notify-send"] + LinuxNotification.arguments(for: event))
        }
        guard let name = config.soundName(for: event.event, defaults: LinuxSound.defaults) else { return }
        guard let file = LinuxSound.file(named: name, environment: environment, fileExists: fileExists) else {
            log("pingud: no sound file for \(name)")
            return
        }
        run(["pw-play", "--volume", String(config.soundVolume), file])
    }

    /// Uses `config` for later events and passes its overlay mode and theme
    /// to the overlay.
    public func apply(_ config: PinguConfig) async {
        self.config = config
        overlay?.apply(mode: config.overlayMode, theme: .named(config.overlayTheme))
    }

    /// Runs a program found on `PATH` through `/usr/bin/env`, on a background
    /// thread that waits for it to exit. A program that is missing or fails
    /// writes its own error to the daemon's stderr.
    @Sendable public static func runDetached(_ command: [String]) {
        DispatchQueue.global().async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = command
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            do {
                try process.run()
                process.waitUntilExit()
            } catch {
                StandardError.write("pingud: cannot run \(command.first ?? ""): \(error)")
            }
        }
    }
}
