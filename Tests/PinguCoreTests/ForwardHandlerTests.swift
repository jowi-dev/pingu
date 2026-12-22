import Foundation
import PinguCore
import Testing

@Suite struct ForwardHandlerTests {
    func event(_ kind: EventKind) -> Event {
        Event(source: "s", event: kind, title: kind.rawValue)
    }

    func titles(_ runner: FakeProcessRunner) throws -> [String] {
        try runner.runs.map { run in
            try Event.decode(line: run.input.dropLast()).title
        }
    }

    @Test func forwardWithEventsReceivesOnlyThoseKinds() async throws {
        let runner = FakeProcessRunner()
        let handler = Forward(target: .command("x"), kinds: [.error, .needsInput])
            .makeHandler(runner: runner, log: { _ in })

        for kind in [EventKind.error, .jobDone, .needsInput, .sessionStart] {
            await handler.handle(event(kind))
        }

        #expect(try titles(runner) == ["error", "needs_input"])
    }

    @Test func forwardWithoutEventsReceivesEveryKind() async throws {
        let runner = FakeProcessRunner()
        let handler = Forward(target: .command("x")).makeHandler(runner: runner, log: { _ in })

        for kind in EventKind.allCases {
            await handler.handle(event(kind))
        }

        #expect(try titles(runner) == EventKind.allCases.map(\.rawValue))
    }

    @Test func webhookForwardPostsToItsURL() async throws {
        let server = try TestHTTPServer()
        let handler = Forward(target: .webhook(server.url), kinds: [.jobDone]).makeHandler(log: { _ in })

        await handler.handle(event(.error))
        await handler.handle(event(.jobDone))

        #expect(server.requests.map(\.body) == [try event(.jobDone).encodedLine()])
    }

    @Test func hungForwardDoesNotDelayOtherHandlers() async throws {
        let recorder = RecordingHandler()
        let hung = Forward(target: .command("hang"))
            .makeHandler(timeout: .seconds(3600), runner: FakeProcessRunner(exit: nil), log: { _ in })
        let pipeline = EventPipeline(
            config: PinguConfig(repeatWindowSeconds: 0), handlers: [hung, recorder], log: { _ in })

        let line = Data(#"{"source":"s","event":"error","title":"t"}"#.utf8)
        for _ in 1...3 {
            await pipeline.receive(line)
        }
        for _ in 0..<100 where await recorder.events.count < 3 {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await recorder.events.count == 3)
    }
}
