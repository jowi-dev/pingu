import Foundation
import PinguCore
import Testing

@Suite struct EventLogHandlerTests {
    func lines(_ url: URL) throws -> [String] {
        try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map(String.init)
    }

    @Test func appendsOneJSONLinePerEvent() async throws {
        let dir = try TemporaryDirectory()
        let handler = EventLogHandler(url: dir.url.appendingPathComponent("events.log"))
        await handler.handle(Event(source: "a", event: .jobDone, title: "one", time: "2026-12-21T00:00:00Z"))
        await handler.handle(Event(source: "a", event: .error, title: "two\nlines"))

        let written = try lines(handler.url)
        #expect(written.count == 2)
        #expect(try Event.decode(line: Data(written[0].utf8)).time == "2026-12-21T00:00:00Z")
        #expect(try Event.decode(line: Data(written[1].utf8)).title == "two\nlines")
    }

    @Test func createsLogReadableOnlyByOwner() async throws {
        let dir = try TemporaryDirectory()
        let handler = EventLogHandler(url: dir.url.appendingPathComponent("events.log"))
        await handler.handle(Event(source: "a", event: .jobDone, title: "x"))
        let attributes = try FileManager.default.attributesOfItem(atPath: handler.url.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    }

    @Test func rotatesWhenFileReachesLimit() async throws {
        let dir = try TemporaryDirectory()
        let handler = EventLogHandler(url: dir.url.appendingPathComponent("events.log"), rotationBytes: 200)
        try Data("stale rotated file\n".utf8).write(to: handler.rotatedURL)

        for n in 1...4 {
            await handler.handle(Event(source: "s", event: .jobDone, title: "event \(n) padded to be long"))
        }

        let current = try lines(handler.url)
        let rotated = try lines(handler.rotatedURL)
        #expect(!rotated.contains("stale rotated file"), "the older rotated file is replaced")
        #expect(rotated.count + current.count == 4)
        #expect(!current.isEmpty)
        #expect(try Event.decode(line: Data(current.last!.utf8)).title == "event 4 padded to be long")
    }
}
