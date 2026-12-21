import Foundation

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif

/// Finds the terminal a process runs under, for click-to-focus.
public enum Terminal {
    /// Returns the tty path of the first of stdin, stdout, or stderr that is
    /// a terminal, else the controlling terminal, else nil. Claude Code pipes
    /// a hook's stdin and stdout, so stderr or the controlling terminal is
    /// usually the one found.
    @Sendable public static func currentTTY() -> String? {
        for fd: Int32 in 0...2 where isatty(fd) == 1 {
            if let name = ttyname(fd) {
                return String(cString: name)
            }
        }
        let fd = open("/dev/tty", O_RDONLY | O_NOCTTY)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        guard let name = ttyname(fd) else { return nil }
        return String(cString: name)
    }
}
