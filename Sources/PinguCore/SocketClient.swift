import Foundation

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif

/// Sends one event line to the daemon.
public enum SocketClient {
    /// How long the client waits for the daemon, in milliseconds.
    public static let defaultTimeoutMs: Int32 = 100

    /// Connects to `socket`, writes `line` and a newline, and closes.
    /// Returns false when the daemon is not running or does not answer in
    /// time. It never throws, because callers must never fail on a missing
    /// daemon.
    @discardableResult
    public static func send(_ line: Data, to socket: URL, timeoutMs: Int32 = defaultTimeoutMs) -> Bool {
        guard let fd = try? UnixSocket.connect(path: socket.path, timeoutMs: timeoutMs) else {
            return false
        }
        defer { close(fd) }
        var payload = line
        payload.append(UInt8(ascii: "\n"))
        return (try? UnixSocket.writeAll(fd, payload, timeoutMs: timeoutMs)) != nil
    }
}
