import Foundation

/// Receives each event the router delivers.
///
/// The daemon gives every handler its own queue of events, so a slow or
/// failing handler never delays the other handlers or the socket. A handler
/// sees events in the order the daemon delivered them.
public protocol OutputHandler: Sendable {
    func handle(_ event: Event) async

    /// Starts using `config` for the events that follow. The daemon calls it
    /// when it reloads the config file, through the handler's queue, so the
    /// handler finishes the events queued before the reload first. The
    /// default does nothing, for handlers that read no settings.
    func apply(_ config: PinguConfig) async
}

extension OutputHandler {
    public func apply(_ config: PinguConfig) async {}
}

/// Appends each delivered event to `events.log` as one line of JSON.
///
/// When the file reaches `rotationBytes` (5 MB by default), the handler
/// renames it to `events.log.1`, replacing any older one, and starts a new
/// file. The overlay's stream view and the inbox read this file.
public actor EventLogHandler: OutputHandler {
    public static let defaultRotationBytes = 5 * 1024 * 1024

    public nonisolated let url: URL
    private let rotationBytes: Int
    private let log: @Sendable (String) -> Void

    /// - Parameters:
    ///   - url: the log file.
    ///   - rotationBytes: the size at which the file is rotated.
    ///   - log: where write failures are reported, stderr by default.
    public init(
        url: URL,
        rotationBytes: Int = defaultRotationBytes,
        log: @escaping @Sendable (String) -> Void = StandardError.write
    ) {
        self.url = url
        self.rotationBytes = rotationBytes
        self.log = log
    }

    /// The rotated file that holds the previous 5 MB of events.
    public nonisolated var rotatedURL: URL {
        url.deletingLastPathComponent().appendingPathComponent(url.lastPathComponent + ".1")
    }

    public func handle(_ event: Event) async {
        do {
            var line = try event.encodedLine()
            line.append(UInt8(ascii: "\n"))
            try rotateIfNeeded()
            try append(line)
        } catch {
            log("pingud: cannot write \(url.path): \(error)")
        }
    }

    private func rotateIfNeeded() throws {
        let manager = FileManager.default
        guard
            let attributes = try? manager.attributesOfItem(atPath: url.path),
            let size = attributes[.size] as? NSNumber,
            size.intValue >= rotationBytes
        else {
            return
        }
        if manager.fileExists(atPath: rotatedURL.path) {
            try manager.removeItem(at: rotatedURL)
        }
        try manager.moveItem(at: url, to: rotatedURL)
    }

    private func append(_ line: Data) throws {
        let manager = FileManager.default
        if !manager.fileExists(atPath: url.path) {
            guard manager.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                throw CocoaError(.fileWriteUnknown)
            }
        }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: line)
    }
}

/// Writes diagnostic lines to stderr.
public enum StandardError {
    @Sendable public static func write(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }
}
