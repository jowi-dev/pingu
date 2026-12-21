import Foundation

/// Where pingu keeps its socket, event log, and config.
public enum PinguPaths {
    /// Overrides the socket path, so tests never touch the real daemon.
    public static let socketVariable = "PINGU_SOCKET"

    /// The state directory: `$XDG_STATE_HOME/pingu`, default `~/.local/state/pingu`.
    public static func stateDirectory(environment: [String: String]) -> URL {
        xdgDirectory("XDG_STATE_HOME", fallback: ".local/state", environment: environment)
            .appendingPathComponent("pingu")
    }

    /// The socket: `$PINGU_SOCKET` when set, else `pingud.sock` in the state directory.
    public static func socket(environment: [String: String]) -> URL {
        if let override = environment[socketVariable], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        return stateDirectory(environment: environment).appendingPathComponent("pingud.sock")
    }

    /// The event log: `events.log` next to the socket.
    public static func eventLog(socket: URL) -> URL {
        socket.deletingLastPathComponent().appendingPathComponent("events.log")
    }

    /// The config file: `$XDG_CONFIG_HOME/pingu/config.json`, default `~/.config/pingu/config.json`.
    public static func config(environment: [String: String]) -> URL {
        xdgDirectory("XDG_CONFIG_HOME", fallback: ".config", environment: environment)
            .appendingPathComponent("pingu")
            .appendingPathComponent("config.json")
    }

    /// The XDG spec says a relative or empty value is ignored.
    private static func xdgDirectory(_ variable: String, fallback: String, environment: [String: String]) -> URL {
        if let value = environment[variable], value.hasPrefix("/") {
            return URL(fileURLWithPath: value)
        }
        let home = environment["HOME"] ?? NSHomeDirectory()
        return URL(fileURLWithPath: home).appendingPathComponent(fallback)
    }
}
