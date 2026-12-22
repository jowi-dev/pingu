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
