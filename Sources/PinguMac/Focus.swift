import Foundation
import PinguCore

/// Bundle ids of terminal apps that pingu treats specially.
public enum TerminalApp {
    public static let iTerm2BundleID = "com.googlecode.iterm2"
}

/// Decides whether an event's terminal already has the user's attention.
///
/// When it does, the daemon shows no overlay and plays no sound for the
/// event, because the user is already looking at it.
public enum Focus {
    /// Returns true when the app the event came from is frontmost.
    ///
    /// For iTerm2, when both the event's tty and the current tab's tty are
    /// known, the current tab must also hold the event's session. When either
    /// tty is unknown, the frontmost app alone decides.
    ///
    /// - Parameters:
    ///   - session: where the event came from.
    ///   - frontmostBundleID: the bundle id of the frontmost app.
    ///   - frontmostTTY: the tty of iTerm2's current session, when it was read.
    public static func isSourceFrontmost(
        session: SessionInfo?, frontmostBundleID: String?, frontmostTTY: String?
    ) -> Bool {
        guard let bundleID = session?.terminalBundleID, bundleID == frontmostBundleID else {
            return false
        }
        if bundleID == TerminalApp.iTerm2BundleID, let tty = session?.tty, let frontmostTTY {
            return tty == frontmostTTY
        }
        return true
    }

    /// Returns true when the decision depends on iTerm2's current tab, so
    /// the caller should read its tty first. Reading it runs AppleScript, so
    /// the caller skips it when the answer would not change the decision.
    public static func needsFrontmostTTY(session: SessionInfo?, frontmostBundleID: String?) -> Bool {
        session?.terminalBundleID == TerminalApp.iTerm2BundleID
            && frontmostBundleID == TerminalApp.iTerm2BundleID
            && session?.tty != nil
    }
}

/// AppleScript sources that read and select iTerm2 sessions.
///
/// Running them triggers macOS's one-time Automation prompt for iTerm2.
/// They never need Accessibility permission.
public enum ITermScript {
    /// Returns the tty of the session in iTerm2's current tab.
    public static let currentTTY = """
        tell application id "\(TerminalApp.iTerm2BundleID)"
            return tty of current session of current window
        end tell
        """

    /// Brings iTerm2 to the front with the window, tab, and session whose
    /// tty is `tty` selected. The tty comes from an event, so it is quoted
    /// as an AppleScript string literal and can never end the literal early.
    public static func select(tty: String) -> String {
        """
        tell application id "\(TerminalApp.iTerm2BundleID)"
            repeat with w in windows
                repeat with t in tabs of w
                    repeat with s in sessions of t
                        if tty of s is \(literal(tty)) then
                            select w
                            select t
                            select s
                            activate
                            return
                        end if
                    end repeat
                end repeat
            end repeat
            activate
        end tell
        """
    }

    /// Quotes `text` as an AppleScript string literal.
    static func literal(_ text: String) -> String {
        let escaped = text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "\"" + escaped + "\""
    }
}
