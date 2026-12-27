import Foundation
import PinguCore
import Testing

/// Captures what the CLI writes and sends.
final class FakeProcess: @unchecked Sendable {
    private let lock = NSLock()
    private var out = ""
    private var err = ""
    private var sentLines: [(Data, URL)] = []
    let stdin: Data
    let environment: [String: String]

    init(stdin: String = "", environment: [String: String] = ["HOME": "/home/me", "PINGU_SOCKET": "/tmp/t.sock"]) {
        self.stdin = Data(stdin.utf8)
        self.environment = environment
    }

    var stdout: String { lock.withLock { out } }
    var stderr: String { lock.withLock { err } }
    var sent: [(line: Data, socket: URL)] { lock.withLock { sentLines.map { ($0.0, $0.1) } } }

    var io: PinguCLI.IO {
        PinguCLI.IO(
            environment: environment,
            readStdin: { self.stdin },
            stdout: { text in self.lock.withLock { self.out += text } },
            stderr: { text in self.lock.withLock { self.err += text } },
            tty: { "/dev/ttys009" },
            send: { line, socket in self.lock.withLock { self.sentLines.append((line, socket)) } })
    }

    func run(_ arguments: String...) -> Int32 {
        PinguCLI.run(arguments, io: io)
    }

    func sentEvent() throws -> Event {
        let only = try #require(sent.count == 1 ? sent[0] : nil)
        return try Event.decode(line: only.line)
    }
}

@Suite struct CLISendTests {
    @Test func buildsEventFromFlags() throws {
        let process = FakeProcess()
        let status = process.run(
            "send", "--event", "job_done", "--title", "Built", "--body", "ok", "--project", "pingu", "--source",
            "tskmstr")
        #expect(status == 0)
        #expect(process.stdout.isEmpty && process.stderr.isEmpty)
        #expect(
            try process.sentEvent()
                == Event(source: "tskmstr", event: .jobDone, title: "Built", body: "ok", project: "pingu"))
        #expect(process.sent[0].socket.path == "/tmp/t.sock")
    }

    @Test func sourceDefaultsToCLIAndEqualsFormWorks() throws {
        let process = FakeProcess()
        #expect(process.run("send", "--event=error", "--title=Oops") == 0)
        #expect(try process.sentEvent() == Event(source: "cli", event: .error, title: "Oops"))
    }

    @Test func setsSessionCwdAndTmuxPane() throws {
        let process = FakeProcess()
        #expect(
            process.run(
                "send", "--event", "session_end", "--title", "Merged: gh-6", "--cwd", "/x", "--tmux-pane", "%3",
                "--source", "tskmstr") == 0)
        #expect(
            try process.sentEvent()
                == Event(
                    source: "tskmstr", event: .sessionEnd, title: "Merged: gh-6",
                    session: SessionInfo(cwd: "/x", tmuxPane: "%3")))
    }

    @Test func leavesSessionOutWithoutSessionFlags() throws {
        let process = FakeProcess()
        #expect(process.run("send", "--event", "job_done", "--title", "t") == 0)
        #expect(try process.sentEvent().session == nil)
    }

    @Test func forwardsFirstStdinLine() throws {
        let line = #"{"source":"x","event":"job_done","title":"t"}"#
        let process = FakeProcess(stdin: line + "\nsecond line\n")
        #expect(process.run("send", "-") == 0)
        #expect(process.sent.map { String(decoding: $0.line, as: UTF8.self) } == [line])
    }

    @Test func emptyStdinSendsNothing() {
        let process = FakeProcess(stdin: "")
        #expect(process.run("send", "-") == 0)
        #expect(process.sent.isEmpty)
    }

    @Test(arguments: [
        [],
        ["bogus"],
        ["send"],
        ["send", "--title", "no kind"],
        ["send", "--event", "job_done"],
        ["send", "--event", "made_up", "--title", "t"],
        ["send", "--event", "job_done", "--title"],
        ["send", "--event", "job_done", "--title", "t", "--colour", "red"],
        ["send", "--event", "job_done", "--title", "t", "stray"],
        ["hook"],
        ["hook", "cursor"],
    ])
    func usageErrorsPrintUsageToStderrAndExitTwo(_ arguments: [String]) {
        let process = FakeProcess()
        #expect(PinguCLI.run(arguments, io: process.io) == 2)
        #expect(process.stderr.hasPrefix("usage: pingu"))
        #expect(process.stdout.isEmpty)
        #expect(process.sent.isEmpty)
    }
}

@Suite struct CLIHookTests {
    @Test func sendsMappedEventWithTTY() throws {
        let process = FakeProcess(stdin: #"{"hook_event_name":"Stop","cwd":"/src/pingu"}"#)
        #expect(process.run("hook", "claude") == 0)
        let event = try process.sentEvent()
        #expect(event.event == .taskComplete)
        #expect(event.session?.tty == "/dev/ttys009")
        #expect(process.stdout.isEmpty)
    }

    @Test(arguments: [
        "",
        "{",
        "not json at all",
        #"{"hook_event_name":"UserPromptSubmit","prompt":"secret"}"#,
        #"{"hook_event_name":"PermissionRequest","tool_name":"Bash"}"#,
    ])
    func neverWritesStdoutAndAlwaysExitsZero(_ input: String) {
        let process = FakeProcess(stdin: input)
        #expect(process.run("hook", "claude") == 0)
        #expect(process.stdout.isEmpty)
        #expect(process.stderr.isEmpty)
    }

    @Test func neverSendsPromptText() {
        let process = FakeProcess(stdin: #"{"hook_event_name":"UserPromptSubmit","prompt":"secret plans"}"#)
        _ = process.run("hook", "claude")
        #expect(process.sent.isEmpty)
    }
}
