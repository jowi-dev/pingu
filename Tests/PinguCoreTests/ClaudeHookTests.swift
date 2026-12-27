import Foundation
import PinguCore
import Testing

/// Builds a hook payload with the common fields plus `extra` JSON members.
private func payload(_ hook: String, _ extra: String = "") -> String {
    let tail = extra.isEmpty ? "" : ",\(extra)"
    return #"{"hook_event_name":"\#(hook)","session_id":"abc","cwd":"/Users/me/src/pingu"\#(tail)}"#
}

/// Encodes `text` as a JSON string literal, quotes included.
private func jsonString(_ text: String) -> String {
    String(decoding: try! JSONEncoder().encode(text), as: UTF8.self)
}

private func map(_ json: String, tty: String? = "/dev/ttys004") -> Event? {
    ClaudeHook.map(
        payload: Data(json.utf8),
        environment: ["__CFBundleIdentifier": "com.mitchellh.ghostty"],
        tty: tty)
}

struct HookCase: CustomTestStringConvertible, Sendable {
    let name: String
    let json: String
    let kind: EventKind
    let title: String
    let body: String?
    var testDescription: String { name }
}

private let longCommand = String(repeating: "x", count: 200) + "\nsecond line"

private let handledCases: [HookCase] = [
    HookCase(name: "Stop", json: payload("Stop"), kind: .taskComplete, title: "Task complete", body: nil),
    HookCase(
        name: "Notification", json: payload("Notification", #""message":"Claude needs your input""#),
        kind: .needsInput, title: "Needs input", body: "Claude needs your input"),
    HookCase(
        name: "PermissionRequest", json: payload("PermissionRequest", #""tool_name":"Bash""#),
        kind: .needsInput, title: "Permission needed", body: "Bash"),
    HookCase(
        name: "PostToolUseFailure Bash",
        json: payload(
            "PostToolUseFailure", #""tool_name":"Bash","tool_input":{"command":"make test\nmore"},"error":"exit 2""#),
        kind: .error, title: "Command failed", body: "make test"),
    HookCase(
        name: "PostToolUseFailure long command",
        json: payload(
            "PostToolUseFailure",
            #""tool_name":"Bash","tool_input":{"command":\#(jsonString(longCommand))},"error":"e""#),
        kind: .error, title: "Command failed", body: String(repeating: "x", count: 120)),
    HookCase(
        name: "PreCompact auto", json: payload("PreCompact", #""trigger":"auto""#),
        kind: .contextLimit, title: "Context limit", body: nil),
    HookCase(
        name: "SessionStart", json: payload("SessionStart", #""source":"resume""#),
        kind: .sessionStart, title: "Session started", body: "resume"),
    HookCase(
        name: "SessionEnd", json: payload("SessionEnd", #""reason":"logout""#),
        kind: .sessionEnd, title: "Session ended", body: "logout"),
]

private let ignoredPayloads: [String] = [
    payload("UserPromptSubmit", #""prompt":"secret plans""#),
    payload("PreToolUse", #""tool_name":"Bash""#),
    payload("PostToolUseFailure", #""tool_name":"Edit","error":"no match""#),
    payload("PreCompact", #""trigger":"manual""#),
    #"{"cwd":"/tmp"}"#,
    "this is not json",
    "[1,2,3]",
    "",
]

@Suite struct ClaudeHookTests {
    @Test(arguments: handledCases)
    func mapsHandledHookEvent(_ c: HookCase) throws {
        let event = try #require(map(c.json))
        #expect(event.source == "claude")
        #expect(event.event == c.kind)
        #expect(event.title == c.title)
        #expect(event.body == c.body)
        #expect(event.project == "pingu")
        #expect(event.time == nil, "the daemon sets time")
    }

    @Test(arguments: ignoredPayloads)
    func ignoresUnhandledAndFilteredEvents(_ json: String) {
        #expect(map(json) == nil)
    }

    @Test func bashFailureCarriesCappedErrorTail() throws {
        let output = (1...40).map { "out \($0)" }.joined(separator: "\n")
        let json = payload(
            "PostToolUseFailure",
            #""tool_name":"Bash","tool_input":{"command":"make"},"error":\#(jsonString(output))"#)
        let detail = try #require(map(json)?.detail)
        #expect(detail.split(separator: "\n").count == 20)
        #expect(detail.hasSuffix("out 40"))
    }

    @Test func sessionInfoComesFromPayloadEnvironmentAndTTY() throws {
        let event = try #require(map(payload("Stop")))
        #expect(
            event.session
                == SessionInfo(
                    terminalBundleID: "com.mitchellh.ghostty", tty: "/dev/ttys004", cwd: "/Users/me/src/pingu"))
    }

    @Test func tmuxSocketAndPaneComeFromEnvironment() throws {
        let event = try #require(
            ClaudeHook.map(
                payload: Data(payload("Stop").utf8),
                environment: ["TMUX": "/run/user/1000/tmux-1000/default,3472392,20", "TMUX_PANE": "%81"],
                tty: nil))
        #expect(event.session?.tmuxSocket == "/run/user/1000/tmux-1000/default")
        #expect(event.session?.tmuxPane == "%81")
    }

    @Test func missingFieldsAreOmitted() throws {
        let event = try #require(
            ClaudeHook.map(payload: Data(#"{"hook_event_name":"Stop"}"#.utf8), environment: [:], tty: nil))
        #expect(event.project == nil)
        #expect(event.session == nil)
    }
}
