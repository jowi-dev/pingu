import Foundation

/// A fresh directory under /tmp that is removed when the value is released.
///
/// It lives directly under /tmp with a short name because macOS limits Unix
/// socket paths to 104 bytes.
final class TemporaryDirectory {
    let url: URL

    init() throws {
        let name = "pg-" + String(UUID().uuidString.prefix(8))
        url = URL(fileURLWithPath: "/tmp").appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }
}

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif

/// A small HTTP/1.1 server on 127.0.0.1 for webhook tests.
///
/// It listens on a free port, records each request's method, headers, and
/// body, and answers every request with `status` after waiting `delay`
/// seconds. It handles one request per connection and stops when released.
final class TestHTTPServer: Sendable {
    struct Request: Sendable {
        var method: String
        var path: String
        /// Header names are lowercased.
        var headers: [String: String]
        var body: Data
    }

    // The accept thread holds `listener`, not the server, so releasing the
    // server runs `deinit`, which stops the thread.
    private let listener: Listener

    var port: UInt16 { listener.port }
    var url: URL { URL(string: "http://127.0.0.1:\(port)/hook")! }
    var requests: [Request] { listener.requests }

    init(status: Int = 200, delay: TimeInterval = 0) throws {
        listener = try Listener(status: status, delay: delay)
        let listener = self.listener
        Thread { listener.acceptLoop() }.start()
    }

    deinit {
        listener.stop()
    }
}

private final class Listener: @unchecked Sendable {
    typealias Request = TestHTTPServer.Request

    let port: UInt16

    private let fd: Int32
    private let status: Int
    private let delay: TimeInterval
    private let lock = NSLock()
    private var recorded: [Request] = []
    private var stopped = false

    var requests: [Request] { lock.withLock { recorded } }

    init(status: Int = 200, delay: TimeInterval = 0) throws {
        self.status = status
        self.delay = delay
        #if canImport(Darwin)
            let fd = socket(AF_INET, SOCK_STREAM, 0)
        #else
            let fd = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #endif
        self.fd = fd
        guard fd >= 0 else { throw POSIXError(.EIO) }

        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = 0
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
                bind(fd, address, length) == 0 && getsockname(fd, address, &length) == 0
            }
        }
        guard bound, listen(fd, 16) == 0 else {
            closeDescriptor(fd)
            throw POSIXError(.EADDRINUSE)
        }
        port = UInt16(bigEndian: address.sin_port)
    }

    func stop() {
        lock.withLock { stopped = true }
    }

    private var isStopped: Bool { lock.withLock { stopped } }

    /// Polls so the loop notices `stopped` without a blocking `accept`.
    func acceptLoop() {
        defer { closeDescriptor(fd) }
        while !isStopped {
            var poller = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            guard poll(&poller, 1, 50) > 0 else { continue }
            let client = accept(fd, nil, nil)
            guard client >= 0 else { continue }
            #if canImport(Darwin)
                var on: Int32 = 1
                setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            #endif
            Thread { [self] in serve(client) }.start()
        }
    }

    private func serve(_ client: Int32) {
        defer { closeDescriptor(client) }
        guard let request = readRequest(client) else { return }
        lock.withLock { recorded.append(request) }
        if delay > 0 { Thread.sleep(forTimeInterval: delay) }
        let response = Data("HTTP/1.1 \(status) Test\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8)
        #if canImport(Darwin)
            let flags: Int32 = 0
        #else
            let flags = Int32(MSG_NOSIGNAL)
        #endif
        _ = response.withUnsafeBytes { send(client, $0.baseAddress, $0.count, flags) }
    }

    private func readRequest(_ client: Int32) -> Request? {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        let separator = Data("\r\n\r\n".utf8)
        var headerEnd: Range<Data.Index>?
        var bodyLength = 0
        var head: [String] = []
        while true {
            if headerEnd == nil, let found = buffer.range(of: separator) {
                headerEnd = found
                head = String(decoding: buffer[..<found.lowerBound], as: UTF8.self)
                    .components(separatedBy: "\r\n")
                for line in head.dropFirst() {
                    let parts = line.split(separator: ":", maxSplits: 1)
                    if parts.count == 2, parts[0].lowercased() == "content-length" {
                        bodyLength = Int(parts[1].trimmingCharacters(in: .whitespaces)) ?? 0
                    }
                }
            }
            if let headerEnd, buffer.count - headerEnd.upperBound >= bodyLength { break }
            let count = recv(client, &chunk, chunk.count, 0)
            guard count > 0 else { return nil }
            buffer.append(contentsOf: chunk[0..<count])
        }
        guard let headerEnd, let requestLine = head.first else { return nil }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in head.dropFirst() {
            let pair = line.split(separator: ":", maxSplits: 1)
            if pair.count == 2 {
                headers[pair[0].lowercased()] = pair[1].trimmingCharacters(in: .whitespaces)
            }
        }
        let body = buffer[headerEnd.upperBound..<(headerEnd.upperBound + bodyLength)]
        return Request(method: String(parts[0]), path: String(parts[1]), headers: headers, body: Data(body))
    }
}

/// Calls the C `close`, which `Thread` and `FileHandle` names would shadow.
private func closeDescriptor(_ fd: Int32) {
    #if canImport(Darwin)
        _ = Darwin.close(fd)
    #elseif canImport(Glibc)
        _ = Glibc.close(fd)
    #endif
}
