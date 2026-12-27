import Foundation

/// Decides whether the tmux pane an event came from is in front of the user.
///
/// tmux marks a client "focused" while its terminal window has keyboard
/// focus. It knows this only when the `focus-events` option is on and the
/// terminal reports focus changes. A pane counts as focused when a focused
/// client is showing it as the active pane of its current window.
public enum TmuxFocus {
    /// The command that lists each client's flags and the pane it shows.
    public static func arguments(socket: String) -> [String] {
        ["tmux", "-S", socket, "list-clients", "-F", "#{client_flags} #{pane_id}"]
    }

    /// Returns true when a line of `list-clients` output has the "focused"
    /// flag and names `pane`.
    public static func isPaneFocused(_ pane: String, listClientsOutput: String) -> Bool {
        listClientsOutput.split(separator: "\n").contains { line in
            let fields = line.split(separator: " ")
            guard fields.count == 2, fields[1] == pane else { return false }
            return fields[0].split(separator: ",").contains("focused")
        }
    }

    /// Returns true when the event's tmux pane is focused. It returns false
    /// when the event carries no tmux socket or pane, or when tmux fails.
    ///
    /// - Parameters:
    ///   - session: where the event came from.
    ///   - capture: runs a command and returns its stdout, or nil on failure.
    public static func isFocused(
        session: SessionInfo?, capture: ([String]) -> String? = TmuxFocus.capture
    ) -> Bool {
        guard let socket = session?.tmuxSocket, let pane = session?.tmuxPane,
            let output = capture(arguments(socket: socket))
        else {
            return false
        }
        return isPaneFocused(pane, listClientsOutput: output)
    }

    /// Runs a program found on `PATH` and returns its stdout, or nil when it
    /// cannot start or exits nonzero.
    public static func capture(_ command: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = command
        let stdout = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}
