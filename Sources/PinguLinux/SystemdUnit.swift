import Foundation
import PinguCore

/// The systemd user unit that runs `pingud` in the user's graphical session.
public struct SystemdUnit: Sendable {
    public static let name = "pingud.service"
    /// Variables copied from the installing shell, so the daemon uses the
    /// same socket, state, and config paths as the CLI.
    public static let passedVariables = ["XDG_STATE_HOME", "XDG_CONFIG_HOME", PinguPaths.socketVariable]

    public var daemonPath: String
    public var environment: [String: String]

    public init(daemonPath: String, environment: [String: String]) {
        self.daemonPath = daemonPath
        self.environment = environment
    }

    /// `$XDG_CONFIG_HOME/systemd/user/pingud.service`, default `~/.config/systemd/user/pingud.service`.
    public static func unitURL(environment: [String: String]) -> URL {
        let configHome: URL
        if let value = environment["XDG_CONFIG_HOME"], value.hasPrefix("/") {
            configHome = URL(fileURLWithPath: value)
        } else {
            configHome = URL(fileURLWithPath: environment["HOME"] ?? NSHomeDirectory()).appendingPathComponent(".config")
        }
        return configHome.appendingPathComponent("systemd/user").appendingPathComponent(name)
    }

    /// The `passedVariables` that are set in `environment`.
    public static func passedEnvironment(_ environment: [String: String]) -> [String: String] {
        environment.filter { passedVariables.contains($0.key) && !$0.value.isEmpty }
    }

    /// The unit file's text.
    ///
    /// The unit is part of `graphical-session.target`, so it starts after
    /// login, once the desktop's notification server can be reached, and
    /// stops at logout. `Restart=on-failure` restarts the daemon when it
    /// crashes or exits with an error, but not after `systemctl stop`. The
    /// daemon's stderr goes to the journal: `journalctl --user -u pingud`.
    public var text: String {
        var service = "ExecStart=\(Self.quoted(daemonPath, always: false))\nRestart=on-failure\n"
        for key in environment.keys.sorted() {
            service += "Environment=\(Self.quoted("\(key)=\(environment[key]!)", always: true))\n"
        }
        return """
            [Unit]
            Description=pingu notification daemon
            PartOf=graphical-session.target
            After=graphical-session.target

            [Service]
            \(service)
            [Install]
            WantedBy=graphical-session.target

            """
    }

    /// Escapes a value for a unit file. `%` starts a systemd specifier and
    /// `$` a variable, so both are doubled. The value is put in double quotes
    /// when `always` is set or when it holds a space or a quote.
    private static func quoted(_ value: String, always: Bool) -> String {
        var escaped = value.replacingOccurrences(of: "%", with: "%%")
        escaped = escaped.replacingOccurrences(of: "$", with: "$$")
        guard always || escaped.contains(where: { " \t\"\\'".contains($0) }) else { return escaped }
        escaped = escaped.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }
}

/// `pingu install` and `pingu uninstall` on Linux.
///
/// `install` writes the systemd user unit, enables it, and restarts it,
/// which starts the daemon now and at every graphical login. `uninstall`
/// stops and disables the daemon and removes the unit. Both talk to the
/// user's service manager through `systemctl --user`.
public enum SystemdUnitCommand {
    public static let usage = """
        usage: pingu install
               pingu uninstall

        """

    /// Runs `install` or `uninstall`. Returns nil for any other command, so
    /// the caller can hand it to `PinguCLI`.
    ///
    /// - Parameters:
    ///   - arguments: the command line without the program name.
    ///   - daemonPath: the `pingud` to install, or nil when none was found.
    ///   - systemctl: runs `systemctl` with the given arguments and returns its exit status.
    public static func run(
        _ arguments: [String],
        io: PinguCLI.IO,
        daemonPath: String?,
        systemctl: ([String]) -> Int32
    ) -> Int32? {
        guard let command = arguments.first, command == "install" || command == "uninstall" else {
            return nil
        }
        guard arguments.count == 1 else {
            io.stderr(usage)
            return PinguCLI.usageExitCode
        }
        let unitURL = SystemdUnit.unitURL(environment: io.environment)
        guard command == "install" else {
            return uninstall(io: io, unitURL: unitURL, systemctl: systemctl)
        }
        guard let daemonPath else {
            io.stderr("pingu: cannot find pingud next to pingu\n")
            return 1
        }
        return install(io: io, daemonPath: daemonPath, unitURL: unitURL, systemctl: systemctl)
    }

    private static func uninstall(io: PinguCLI.IO, unitURL: URL, systemctl: ([String]) -> Int32) -> Int32 {
        guard FileManager.default.fileExists(atPath: unitURL.path) else {
            io.stdout("pingu: no systemd unit at \(unitURL.path)\n")
            return 0
        }
        // A failure only means the unit was not running, so its status is ignored.
        _ = systemctl(["--user", "disable", "--now", SystemdUnit.name])
        do {
            try FileManager.default.removeItem(at: unitURL)
        } catch {
            io.stderr("pingu: cannot remove \(unitURL.path): \(error.localizedDescription)\n")
            return 1
        }
        _ = systemctl(["--user", "daemon-reload"])
        io.stdout("pingu: stopped pingud and removed \(unitURL.path)\n")
        return 0
    }

    private static func install(
        io: PinguCLI.IO, daemonPath: String, unitURL: URL, systemctl: ([String]) -> Int32
    ) -> Int32 {
        let unit = SystemdUnit(daemonPath: daemonPath, environment: SystemdUnit.passedEnvironment(io.environment))
        do {
            try FileManager.default.createDirectory(
                at: unitURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(unit.text.utf8).write(to: unitURL, options: .atomic)
        } catch {
            io.stderr("pingu: cannot write \(unitURL.path): \(error.localizedDescription)\n")
            return 1
        }
        // restart, not start, so a second install replaces a running daemon.
        for step in [["daemon-reload"], ["enable", SystemdUnit.name], ["restart", SystemdUnit.name]] {
            let status = systemctl(["--user"] + step)
            guard status == 0 else {
                io.stderr("pingu: systemctl --user \(step.joined(separator: " ")) exited \(status)\n")
                return 1
            }
        }
        io.stdout("pingu: installed \(unitURL.path); pingud runs now and at login\n")
        return 0
    }
}
