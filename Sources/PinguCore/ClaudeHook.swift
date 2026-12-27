import Foundation

/// Maps a Claude Code hook payload to a pingu event.
///
/// Claude Code runs `pingu hook claude` for each hook and passes a JSON
/// payload on stdin. The payload names the hook in `hook_event_name` and
/// carries `cwd`. Only the hooks listed in `map` produce an event.
///
/// The mapping never reads prompt text. `UserPromptSubmit` is deliberately
/// not mapped, so a prompt can never reach the socket or the event log.
public enum ClaudeHook {
    /// The `source` of every event this mapping produces.
    public static let source = "claude"
    /// The most characters of a failed command's first line kept as the body.
    public static let maxCommandLength = 120

    /// Returns the event for a hook payload, or nil when the hook is not
    /// mapped or the payload does not parse.
    ///
    /// - Parameters:
    ///   - payload: the hook's stdin.
    ///   - environment: the hook's environment. `__CFBundleIdentifier` names
    ///     the terminal app on macOS. `TMUX` and `TMUX_PANE` name the tmux
    ///     socket and pane when Claude Code runs in tmux.
    ///   - tty: the terminal device the hook runs under, when one was found.
    public static func map(payload: Data, environment: [String: String], tty: String?) -> Event? {
        guard
            let object = try? JSONSerialization.jsonObject(with: payload),
            let fields = object as? [String: Any],
            let hook = fields["hook_event_name"] as? String
        else {
            return nil
        }

        guard var event = baseEvent(hook: hook, fields: fields) else {
            return nil
        }

        let cwd = fields["cwd"] as? String
        if let cwd, !cwd.isEmpty {
            let last = URL(fileURLWithPath: cwd).lastPathComponent
            if !last.isEmpty, last != "/" {
                event.project = last
            }
        }

        // tmux sets TMUX to "<socket path>,<server pid>,<session id>".
        let tmuxSocket = environment["TMUX"]?.split(separator: ",").first.map(String.init)
        let session = SessionInfo(
            terminalBundleID: environment["__CFBundleIdentifier"],
            tty: tty,
            cwd: cwd,
            tmuxSocket: tmuxSocket,
            tmuxPane: environment["TMUX_PANE"])
        if session != SessionInfo() {
            event.session = session
        }
        return event
    }

    /// Builds the kind, title, body, and detail for one hook, or nil when the
    /// hook is ignored.
    private static func baseEvent(hook: String, fields: [String: Any]) -> Event? {
        func make(_ kind: EventKind, _ title: String, body: String? = nil) -> Event {
            Event(source: source, event: kind, title: title, body: body)
        }

        switch hook {
        case "Stop":
            return make(.taskComplete, "Task complete")
        case "Notification":
            return make(.needsInput, "Needs input", body: fields["message"] as? String)
        case "PermissionRequest":
            return make(.needsInput, "Permission needed", body: fields["tool_name"] as? String)
        case "PostToolUseFailure":
            guard fields["tool_name"] as? String == "Bash" else { return nil }
            let input = fields["tool_input"] as? [String: Any]
            let command = (input?["command"] as? String).map(firstLine)
            var event = make(.error, "Command failed", body: command)
            if let error = fields["error"] as? String, !error.isEmpty {
                event.detail = Event.capDetail(error)
            }
            return event
        case "PreCompact":
            // A manual compaction is ignored because the user asked for it.
            guard fields["trigger"] as? String == "auto" else { return nil }
            return make(.contextLimit, "Context limit")
        case "SessionStart":
            return make(.sessionStart, "Session started", body: fields["source"] as? String)
        case "SessionEnd":
            return make(.sessionEnd, "Session ended", body: fields["reason"] as? String)
        default:
            return nil
        }
    }

    /// Returns the first line of a command, cut to `maxCommandLength` characters.
    private static func firstLine(_ command: String) -> String {
        let line = command.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
        return String(line.prefix(maxCommandLength))
    }
}
