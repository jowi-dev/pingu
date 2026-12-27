import Foundation
import PinguCore
import Testing

/// Records every event it receives.
actor RecordingHandler: OutputHandler {
    private(set) var events: [Event] = []
    func handle(_ event: Event) async { events.append(event) }
}

/// Never finishes handling, like a handler stuck on a slow network call.
struct StuckHandler: OutputHandler {
    func handle(_ event: Event) async {
        try? await Task.sleep(for: .seconds(3600))
    }
}

/// Collects log lines so tests can check what the daemon reports.
final class LogCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []
    var lines: [String] { lock.withLock { stored } }
    func append(_ line: String) { lock.withLock { stored.append(line) } }
}

/// A clock that tests move by hand.
final class ManualClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current = Date(timeIntervalSince1970: 1_800_000_000)
    var now: Date { lock.withLock { current } }
    func advance(_ seconds: TimeInterval) { lock.withLock { current += seconds } }
}

@Suite struct EventPipelineTests {
    let line = Data(#"{"source":"claude","event":"task_complete","title":"Task complete","project":"pingu"}"#.utf8)

    @Test func deliversValidEventWithTimeToEveryHandler() async throws {
        let first = RecordingHandler()
        let second = RecordingHandler()
        let clock = ManualClock()
        let pipeline = EventPipeline(
            config: PinguConfig(), handlers: [first, second], clock: { clock.now }, log: { _ in })

        let outcome = await pipeline.receive(line)
        await pipeline.finish()

        guard case .delivered(let event) = outcome else {
            Issue.record("expected delivery, got \(outcome)")
            return
        }
        #expect(event.time == ISO8601DateFormatter().string(from: clock.now))
        #expect(await first.events == [event])
        #expect(await second.events == [event])
    }

    @Test func keepsSenderTime() async {
        let pipeline = EventPipeline(config: PinguConfig(), handlers: [], log: { _ in })
        let line = Data(#"{"source":"a","event":"job_done","title":"t","time":"2020-01-01T00:00:00Z"}"#.utf8)
        guard case .delivered(let event) = await pipeline.receive(line) else {
            Issue.record("expected delivery")
            return
        }
        #expect(event.time == "2020-01-01T00:00:00Z")
    }

    @Test func capsDetail() async throws {
        let pipeline = EventPipeline(config: PinguConfig(), handlers: [], log: { _ in })
        let detail = (1...50).map(String.init).joined(separator: "\n")
        let event = Event(source: "a", event: .error, title: "t", detail: detail)
        guard case .delivered(let delivered) = await pipeline.receive(try event.encodedLine()) else {
            Issue.record("expected delivery")
            return
        }
        #expect(delivered.detail?.split(separator: "\n").count == 20)
    }

    @Test(arguments: [
        "not json",
        #"{"source":"a","event":"unknown_kind","title":"t"}"#,
        #"{"source":"a","event":"job_done"}"#,
    ])
    func rejectsMalformedLineWithoutLoggingItsContent(_ text: String) async {
        let log = LogCollector()
        let handler = RecordingHandler()
        let pipeline = EventPipeline(config: PinguConfig(), handlers: [handler], log: log.append)

        guard case .rejected = await pipeline.receive(Data(text.utf8)) else {
            Issue.record("expected rejection")
            return
        }
        await pipeline.finish()
        #expect(await handler.events.isEmpty)
        #expect(log.lines.count == 1)
        #expect(!log.lines[0].contains(text))
    }

    @Test func rejectsOversizedLine() async {
        let log = LogCollector()
        let pipeline = EventPipeline(config: PinguConfig(), handlers: [], log: log.append)
        let title = String(repeating: "x", count: EventPipeline.maxLineBytes)
        let big = Data(#"{"source":"a","event":"job_done","title":"\#(title)"}"#.utf8)
        guard case .rejected = await pipeline.receive(big) else {
            Issue.record("expected rejection")
            return
        }
        #expect(log.lines.count == 1)
    }

    @Test func honorsDisabledKinds() async {
        let pipeline = EventPipeline(
            config: PinguConfig(disabledKinds: [.taskComplete]), handlers: [], log: { _ in })
        #expect(await pipeline.receive(line) == .dropped)
    }

    @Test func collapsesRepeatsAndDeliversAfterWindow() async {
        let handler = RecordingHandler()
        let clock = ManualClock()
        let pipeline = EventPipeline(
            config: PinguConfig(), handlers: [handler], clock: { clock.now }, log: { _ in })

        await pipeline.receive(line)
        clock.advance(1)
        #expect(await pipeline.receive(line) == .dropped)
        clock.advance(3)
        await pipeline.receive(line)
        await pipeline.finish()
        #expect(await handler.events.count == 2)
    }

    @Test func replacedClaudeSessionEndReachesNoHandler() async {
        let handler = RecordingHandler()
        let clock = ManualClock()
        let pipeline = EventPipeline(
            config: PinguConfig(), handlers: [handler], clock: { clock.now }, log: { _ in })
        let reason = Data(
            #"{"source":"tskmstr","event":"session_end","title":"Merged: gh-6","session":{"cwd":"/x"}}"#.utf8)
        let generic = Data(
            #"{"source":"claude","event":"session_end","title":"Session ended","body":"other","session":{"cwd":"/x","tmux_pane":"%3"}}"#
                .utf8)

        await pipeline.receive(reason)
        clock.advance(1)
        #expect(await pipeline.receive(generic) == .dropped)
        await pipeline.finish()
        #expect(await handler.events.map(\.title) == ["Merged: gh-6"])
    }

    @Test func stuckHandlerDoesNotBlockOthers() async throws {
        let recorder = RecordingHandler()
        let pipeline = EventPipeline(
            config: PinguConfig(repeatWindowSeconds: 0), handlers: [StuckHandler(), recorder], log: { _ in })

        for _ in 1...3 {
            await pipeline.receive(line)
        }
        for _ in 0..<100 where await recorder.events.count < 3 {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await recorder.events.count == 3)
    }
}

/// Records events and applied configs in the order it receives them.
actor ReloadRecordingHandler: OutputHandler {
    enum Item: Equatable { case event(String), config(Double) }
    private(set) var items: [Item] = []
    func handle(_ event: Event) async { items.append(.event(event.title)) }
    func apply(_ config: PinguConfig) async { items.append(.config(config.soundVolume)) }
}

@Suite struct EventPipelineReloadTests {
    func line(_ title: String, kind: String = "task_complete") -> Data {
        Data(#"{"source":"claude","event":"\#(kind)","title":"\#(title)"}"#.utf8)
    }

    @Test func handlersGetTheNewConfigBetweenEventsInOrder() async {
        let handler = ReloadRecordingHandler()
        let pipeline = EventPipeline(config: PinguConfig(repeatWindowSeconds: 0), handlers: [handler], log: { _ in })
        await pipeline.receive(line("before"))
        await pipeline.apply(PinguConfig(repeatWindowSeconds: 0, soundVolume: 0.9))
        await pipeline.receive(line("after"))
        await pipeline.finish()
        #expect(await handler.items == [.event("before"), .config(0.9), .event("after")])
    }

    @Test func newConfigDecidesWhichKindsAreDelivered() async {
        let pipeline = EventPipeline(config: PinguConfig(), handlers: [], log: { _ in })
        await pipeline.apply(PinguConfig(disabledKinds: [.error]))
        let outcome = await pipeline.receive(line("x", kind: "error"))
        #expect(outcome == .dropped)
    }

    @Test func applyKeepsTheRepeatHistory() async {
        let clock = ManualClock()
        let pipeline = EventPipeline(config: PinguConfig(), handlers: [], clock: { clock.now }, log: { _ in })
        await pipeline.receive(line("x"))
        await pipeline.apply(PinguConfig(repeatWindowSeconds: 10))
        clock.advance(5)
        #expect(await pipeline.receive(line("x")) == .dropped, "the repeat is within the new 10 second window")
    }

    @Test func handlersWithoutApplyIgnoreTheNewConfig() async {
        let handler = RecordingHandler()
        let pipeline = EventPipeline(config: PinguConfig(), handlers: [handler], log: { _ in })
        await pipeline.apply(PinguConfig(soundVolume: 0.9))
        await pipeline.receive(line("x"))
        await pipeline.finish()
        #expect(await handler.events.map(\.title) == ["x"])
    }
}
