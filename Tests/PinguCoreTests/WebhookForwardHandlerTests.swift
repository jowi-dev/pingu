import Foundation
import PinguCore
import Testing

@Suite struct WebhookForwardHandlerTests {
    let event = Event(source: "tskmstr", event: .jobDone, title: "secret title", time: "2026-12-22T00:00:00Z")

    @Test func postsEventJSON() async throws {
        let server = try TestHTTPServer()
        let logs = LogCollector()
        let handler = WebhookForwardHandler(url: server.url, log: logs.append)

        await handler.handle(event)

        let request = try #require(server.requests.first)
        #expect(server.requests.count == 1)
        #expect(request.method == "POST")
        #expect(request.path == "/hook")
        #expect(request.headers["content-type"] == "application/json")
        #expect(request.body == (try event.encodedLine()))
        #expect(logs.lines.isEmpty)
    }

    @Test func logsStatusOutside2xx() async throws {
        let server = try TestHTTPServer(status: 500)
        let logs = LogCollector()
        let handler = WebhookForwardHandler(url: server.url, log: logs.append)

        await handler.handle(event)

        #expect(logs.lines == ["pingud: forward webhook \(server.url.absoluteString) failed: HTTP status 500"])
        #expect(!logs.lines.joined().contains("secret"))
    }

    @Test func logsSlowReplyAsTimeout() async throws {
        let server = try TestHTTPServer(delay: 3)
        let logs = LogCollector()
        let handler = WebhookForwardHandler(url: server.url, timeout: .milliseconds(300), log: logs.append)

        let started = ContinuousClock.now
        await handler.handle(event)

        #expect(ContinuousClock.now - started < .seconds(2))
        #expect(logs.lines == ["pingud: forward webhook \(server.url.absoluteString) failed: timed out after 0.3 seconds"])
    }
}
