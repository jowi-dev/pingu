import Foundation
import PinguCore

/// The launchd agent that runs `pingud` in the user's login session.
public struct LaunchAgent: Sendable {
    public static let label = "dev.jowi.pingud"
    /// Variables copied from the installing shell, so the daemon uses the
    /// same socket, state, and config paths as the CLI.
    public static let passedVariables = ["XDG_STATE_HOME", "XDG_CONFIG_HOME", PinguPaths.socketVariable]

    public var daemonPath: String
    /// Where launchd writes the daemon's stderr.
    public var logPath: String
    public var environment: [String: String]

    public init(daemonPath: String, logPath: String, environment: [String: String]) {
        self.daemonPath = daemonPath
        self.logPath = logPath
        self.environment = environment
    }

    /// `~/Library/LaunchAgents/dev.jowi.pingud.plist`.
    public static func plistURL(environment: [String: String]) -> URL {
        let home = environment["HOME"] ?? NSHomeDirectory()
        return URL(fileURLWithPath: home)
            .appendingPathComponent("Library/LaunchAgents")
            .appendingPathComponent(label + ".plist")
    }

    /// The `passedVariables` that are set in `environment`.
    public static func passedEnvironment(_ environment: [String: String]) -> [String: String] {
        environment.filter { passedVariables.contains($0.key) && !$0.value.isEmpty }
    }

    /// Finds `pingud` in the directory that holds the running `pingu`.
    ///
    /// `executable` is the path the process was started with. A bare name is
    /// looked up on `PATH`. Symlinks are kept, so a Nix profile path such as
    /// `~/.nix-profile/bin/pingud` keeps working after an upgrade. Returns nil
    /// when no `pingud` is there.
    public static func daemonPath(executable: String, environment: [String: String]) -> String? {
        let manager = FileManager.default
        let directories: [String]
        if executable.contains("/") {
            let absolute =
                executable.hasPrefix("/")
                ? executable : manager.currentDirectoryPath + "/" + executable
            directories = [(absolute as NSString).deletingLastPathComponent]
        } else {
            let path = environment["PATH"] ?? ""
            directories = path.split(separator: ":").map(String.init).filter {
                manager.isExecutableFile(atPath: $0 + "/" + executable)
            }
        }
        for directory in directories {
            let candidate = (directory as NSString).appendingPathComponent("pingud")
            if manager.fileExists(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    /// The agent's property list in XML form.
    ///
    /// `KeepAlive` restarts the daemon when it crashes or exits with an
    /// error, but not after a clean exit such as `launchctl bootout`.
    /// `ProcessType` Interactive keeps the overlay responsive, and the Aqua
    /// session type limits the agent to a graphical login.
    public func plistData() throws -> Data {
        var fields: [String: Any] = [
            "Label": Self.label,
            "ProgramArguments": [daemonPath],
            "RunAtLoad": true,
            "KeepAlive": ["SuccessfulExit": false],
            "ProcessType": "Interactive",
            "LimitLoadToSessionType": "Aqua",
            "StandardErrorPath": logPath,
        ]
        if !environment.isEmpty {
            fields["EnvironmentVariables"] = environment
        }
        return try PropertyListSerialization.data(fromPropertyList: fields, format: .xml, options: 0)
    }
}

/// `pingu install` and `pingu uninstall`.
///
/// `install` writes the LaunchAgent plist and loads it, which starts the
/// daemon now and at every login. `uninstall` stops the daemon and removes
/// the plist. Both talk to launchd through `launchctl`.
public enum LaunchAgentCommand {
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
    ///   - userID: the user whose GUI session loads the agent.
    ///   - launchctl: runs `launchctl` with the given arguments and returns its exit status.
    public static func run(
        _ arguments: [String],
        io: PinguCLI.IO,
        daemonPath: String?,
        userID: UInt32,
        launchctl: ([String]) -> Int32
    ) -> Int32? {
        guard let command = arguments.first, command == "install" || command == "uninstall" else {
            return nil
        }
        guard arguments.count == 1 else {
            io.stderr(usage)
            return PinguCLI.usageExitCode
        }
        let domain = "gui/\(userID)"
        let plistURL = LaunchAgent.plistURL(environment: io.environment)
        // Unloading first lets install replace a running agent. A failure only
        // means nothing was loaded, so its status is ignored.
        func bootout() { _ = launchctl(["bootout", "\(domain)/\(LaunchAgent.label)"]) }

        guard command == "install" else {
            bootout()
            return uninstall(io: io, plistURL: plistURL)
        }
        guard let daemonPath else {
            // Checked before launchctl runs, so a failed install never stops a running agent.
            io.stderr("pingu: cannot find pingud next to pingu\n")
            return 1
        }
        bootout()
        return install(io: io, daemonPath: daemonPath, plistURL: plistURL, domain: domain, launchctl: launchctl)
    }

    private static func uninstall(io: PinguCLI.IO, plistURL: URL) -> Int32 {
        guard FileManager.default.fileExists(atPath: plistURL.path) else {
            io.stdout("pingu: no LaunchAgent at \(plistURL.path)\n")
            return 0
        }
        do {
            try FileManager.default.removeItem(at: plistURL)
        } catch {
            io.stderr("pingu: cannot remove \(plistURL.path): \(error.localizedDescription)\n")
            return 1
        }
        io.stdout("pingu: stopped pingud and removed \(plistURL.path)\n")
        return 0
    }

    private static func install(
        io: PinguCLI.IO, daemonPath: String, plistURL: URL, domain: String, launchctl: ([String]) -> Int32
    ) -> Int32 {
        let stateDirectory = PinguPaths.socket(environment: io.environment).deletingLastPathComponent()
        let agent = LaunchAgent(
            daemonPath: daemonPath,
            logPath: stateDirectory.appendingPathComponent("pingud.log").path,
            environment: LaunchAgent.passedEnvironment(io.environment))
        do {
            let manager = FileManager.default
            // launchd does not create the log's directory, and pingud's socket lives there too.
            try manager.createDirectory(
                at: stateDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try manager.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try agent.plistData().write(to: plistURL, options: .atomic)
        } catch {
            io.stderr("pingu: cannot write \(plistURL.path): \(error.localizedDescription)\n")
            return 1
        }
        let status = launchctl(["bootstrap", domain, plistURL.path])
        guard status == 0 else {
            io.stderr("pingu: launchctl bootstrap \(domain) \(plistURL.path) exited \(status)\n")
            return 1
        }
        io.stdout("pingu: installed \(plistURL.path); pingud runs now and at login\n")
        return 0
    }
}
