import Foundation
import PinguCore
import Testing

@Suite struct EventTests {
    @Test func decodesMinimalEvent() throws {
        let line = #"{"source":"claude","event":"task_complete","title":"Task complete"}"#
        let event = try Event.decode(line: Data(line.utf8))
        #expect(event == Event(source: "claude", event: .taskComplete, title: "Task complete"))
    }

    @Test func decodesAllFieldsWithSnakeCaseKeys() throws {
        let line = """
            {"source":"tskmstr","event":"error","title":"Build failed","body":"make","project":"pingu",\
            "detail":"boom","time":"2026-12-21T10:00:00Z",\
            "session":{"terminal_bundle_id":"com.mitchellh.ghostty","tty":"/dev/ttys003","cwd":"/src/pingu"}}
            """
        let event = try Event.decode(line: Data(line.utf8))
        #expect(event.body == "make")
        #expect(event.project == "pingu")
        #expect(event.detail == "boom")
        #expect(event.time == "2026-12-21T10:00:00Z")
        #expect(
            event.session
                == SessionInfo(terminalBundleID: "com.mitchellh.ghostty", tty: "/dev/ttys003", cwd: "/src/pingu"))
    }

    @Test func rejectsUnknownKind() {
        let line = #"{"source":"claude","event":"exploded","title":"x"}"#
        #expect(throws: (any Error).self) { try Event.decode(line: Data(line.utf8)) }
    }

    @Test func rejectsMissingRequiredField() {
        let line = #"{"source":"claude","event":"task_complete"}"#
        #expect(throws: (any Error).self) { try Event.decode(line: Data(line.utf8)) }
    }

    @Test func encodesToOneLineThatRoundTrips() throws {
        let event = Event(
            source: "cli", event: .jobDone, title: "Done", body: "two\nlines",
            session: SessionInfo(terminalBundleID: "com.apple.Terminal"))
        let line = try event.encodedLine()
        #expect(!line.contains(UInt8(ascii: "\n")))
        let text = String(decoding: line, as: UTF8.self)
        #expect(text.contains(#""terminal_bundle_id":"com.apple.Terminal""#))
        #expect(!text.contains("time"), "nil fields are omitted")
        #expect(try Event.decode(line: line) == event)
    }

    @Test func capDetailKeepsLastTwentyLines() {
        let text = (1...30).map { "line \($0)" }.joined(separator: "\n") + "\n"
        let lines = Event.capDetail(text).split(separator: "\n")
        #expect(lines.count == 20)
        #expect(lines.first == "line 11")
        #expect(lines.last == "line 30")
    }

    @Test func capDetailKeepsLastFourKilobytes() {
        let text = String(repeating: "a", count: 3000) + String(repeating: "b", count: 3000)
        let capped = Event.capDetail(text)
        #expect(capped.utf8.count == 4096)
        #expect(capped.hasSuffix("b"))
    }

    @Test func capDetailNeverSplitsACharacter() {
        let text = String(repeating: "é", count: 3000)  // two bytes each
        let capped = Event.capDetail(text)
        #expect(capped.utf8.count <= 4096)
        #expect(capped.allSatisfy { $0 == "é" })
    }

    @Test func capDetailLeavesShortTextAlone() {
        #expect(Event.capDetail("short\noutput") == "short\noutput")
    }
}
