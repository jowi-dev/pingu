#if canImport(AppKit)
    import AppKit
    import PinguCore

    /// Reads which app is frontmost and brings an event's terminal to the front.
    ///
    /// Nothing here needs Accessibility permission. Reading or selecting an
    /// iTerm2 tab runs AppleScript, which triggers macOS's one-time Automation
    /// prompt for iTerm2.
    @MainActor
    public enum TerminalFocuser {
        public static func frontmostBundleID() -> String? {
            NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        }

        /// The tty of iTerm2's current session, or nil when it cannot be read.
        public static func iTermCurrentTTY() -> String? {
            guard isRunning(TerminalApp.iTerm2BundleID) else { return nil }
            return run(ITermScript.currentTTY)
        }

        /// Brings the terminal named in `session` to the front. For iTerm2 with
        /// a known tty, also selects the window, tab, and session with that tty.
        public static func focus(_ session: SessionInfo?) {
            guard let bundleID = session?.terminalBundleID else { return }
            if bundleID == TerminalApp.iTerm2BundleID, let tty = session?.tty, isRunning(bundleID) {
                _ = run(ITermScript.select(tty: tty))
                return
            }
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        }

        private static func isRunning(_ bundleID: String) -> Bool {
            !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
        }

        /// Runs an AppleScript and returns its string result. Failures, such as
        /// a denied Automation prompt, give nil and are logged without the script.
        private static func run(_ source: String) -> String? {
            var error: NSDictionary?
            let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
            if let error {
                let code = error[NSAppleScript.errorNumber] ?? "unknown"
                StandardError.write("pingud: AppleScript failed with error \(code)")
                return nil
            }
            return result?.stringValue
        }
    }
#endif
