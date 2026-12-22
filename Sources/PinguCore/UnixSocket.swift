import Foundation

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif

/// Thin wrappers over the C socket calls that pingu needs, for macOS and Linux.
enum UnixSocket {
    struct Failure: Error, CustomStringConvertible {
        let operation: String
        let code: Int32
        var description: String { "\(operation): \(String(cString: strerror(code)))" }
    }

    #if canImport(Darwin)
        static let streamType = SOCK_STREAM
        static let sendFlags: Int32 = 0
    #else
        static let streamType = Int32(SOCK_STREAM.rawValue)
        static let sendFlags = Int32(MSG_NOSIGNAL)
    #endif

    /// Creates a stream socket that never raises SIGPIPE.
    static func makeSocket() throws -> Int32 {
        let fd = socket(AF_UNIX, streamType, 0)
        guard fd >= 0 else { throw Failure(operation: "socket", code: errno) }
        #if canImport(Darwin)
            var on: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        #endif
        return fd
    }

    /// Calls `body` with a `sockaddr` for `path`. Throws when the path does
    /// not fit in `sun_path` (104 bytes on macOS, 108 on Linux).
    static func withAddress<R>(
        _ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) throws -> R
    ) throws -> R {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard bytes.count < capacity else { throw Failure(operation: "socket path too long", code: ENAMETOOLONG) }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        #if canImport(Darwin)
            address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        #endif
        return try withUnsafePointer(to: &address) { pointer in
            try pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                try body($0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }

    /// Connects to the socket at `path`, waiting at most `timeoutMs`.
    /// Returns the connected descriptor, which the caller must close.
    static func connect(path: String, timeoutMs: Int32) throws -> Int32 {
        let fd = try makeSocket()
        do {
            let flags = fcntl(fd, F_GETFL)
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
            let result = try withAddress(path) { address, length in
                systemConnect(fd, address, length)
            }
            if result != 0 {
                guard errno == EINPROGRESS || errno == EAGAIN else { throw Failure(operation: "connect", code: errno) }
                guard waitFor(fd, events: Int16(POLLOUT), timeoutMs: timeoutMs) else {
                    throw Failure(operation: "connect", code: ETIMEDOUT)
                }
                var error: Int32 = 0
                var length = socklen_t(MemoryLayout<Int32>.size)
                getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &length)
                guard error == 0 else { throw Failure(operation: "connect", code: error) }
            }
            _ = fcntl(fd, F_SETFL, flags)
            return fd
        } catch {
            close(fd)
            throw error
        }
    }

    /// Writes all of `data`, giving up after `timeoutMs` without progress.
    static func writeAll(_ fd: Int32, _ data: Data, timeoutMs: Int32) throws {
        setTimeout(fd, option: SO_SNDTIMEO, milliseconds: timeoutMs)
        try data.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let written = send(fd, raw.baseAddress! + offset, raw.count - offset, sendFlags)
                if written < 0 {
                    if errno == EINTR { continue }
                    throw Failure(operation: "send", code: errno)
                }
                offset += written
            }
        }
    }

    /// Reads up to the first newline or end of stream. Reads at most
    /// `limit + 1` bytes, so the caller can tell an oversized line apart.
    /// The newline is not included.
    static func readLine(_ fd: Int32, limit: Int, timeoutMs: Int32) -> Data {
        setTimeout(fd, option: SO_RCVTIMEO, milliseconds: timeoutMs)
        var line = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while line.count <= limit {
            let wanted = min(buffer.count, limit + 1 - line.count)
            let count = buffer.withUnsafeMutableBytes { recv(fd, $0.baseAddress, wanted, 0) }
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { break }
            if let newline = buffer[0..<count].firstIndex(of: UInt8(ascii: "\n")) {
                line.append(contentsOf: buffer[0..<newline])
                break
            }
            line.append(contentsOf: buffer[0..<count])
        }
        return line
    }

    /// Waits until `fd` is ready for `events`. Returns false on timeout.
    static func waitFor(_ fd: Int32, events: Int16, timeoutMs: Int32) -> Bool {
        var descriptor = pollfd(fd: fd, events: events, revents: 0)
        while true {
            let result = poll(&descriptor, 1, timeoutMs)
            if result < 0, errno == EINTR { continue }
            return result > 0
        }
    }

    static func setTimeout(_ fd: Int32, option: Int32, milliseconds: Int32) {
        var time = timeval(tv_sec: Int(milliseconds / 1000), tv_usec: .init((milliseconds % 1000) * 1000))
        setsockopt(fd, SOL_SOCKET, option, &time, socklen_t(MemoryLayout<timeval>.size))
    }

    /// Reports whether a process is accepting connections on `path`.
    static func isAnswering(path: String) -> Bool {
        guard let fd = try? connect(path: path, timeoutMs: 100) else { return false }
        close(fd)
        return true
    }

    private static func systemConnect(_ fd: Int32, _ address: UnsafePointer<sockaddr>, _ length: socklen_t) -> Int32 {
        #if canImport(Darwin)
            Darwin.connect(fd, address, length)
        #else
            Glibc.connect(fd, address, length)
        #endif
    }
}
