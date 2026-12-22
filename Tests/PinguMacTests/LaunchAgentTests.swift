import Foundation
import PinguCore
import PinguMac
import Testing

/// Records what the commands print and which launchctl calls they make.
final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var _stdout = ""
    private var _stderr = ""
    private var _calls: [[String]] = []
    var launchctlStatus: @Sendable ([String]) -> Int32 = { _ in 0 }

    var stdout: String { lock.withLock { _stdout } }
    var stderr: String { lock.withLock { _stderr } }
    var calls: [[String]] { lock.withLock { _calls } }

    func io(environment: [String: String]) -> PinguCLI.IO {
        PinguCLI.IO(
            environment: environment,
            readStdin: { Data() },
            stdout: { text in self.lock.withLock { self._stdout += text } },
            stderr: { text in self.lock.withLock { self._stderr += text } },
            tty: { nil },
            send: { _, _ in })
    }

    func launchctl(_ arguments: [String]) -> Int32 {
        lock.withLock { _calls.append(arguments) }
        return launchctlStatus(arguments)
    }
}

@Suite struct LaunchAgentTests {
    func plist(_ agent: LaunchAgent) throws -> [String: Any] {
        let object = try PropertyListSerialization.propertyList(from: agent.plistData(), format: nil)
        return try #require(object as? [String: Any])
    }

    @Test func plistRunsDaemonAtLoginAndRestartsItAfterACrash() throws {
        let agent = LaunchAgent(daemonPath: "/opt/pingu/bin/pingud", logPath: "/tmp/pingud.log", environment: [:])
        let fields = try plist(agent)
        #expect(fields["Label"] as? String == LaunchAgent.label)
        #expect(fields["ProgramArguments"] as? [String] == ["/opt/pingu/bin/pingud"])
        #expect(fields["RunAtLoad"] as? Bool == true)
        let keepAlive = try #require(fields["KeepAlive"] as? [String: Any])
        #expect(keepAlive["SuccessfulExit"] as? Bool == false, "a clean exit stays down; a crash restarts")
        #expect(fields["LimitLoadToSessionType"] as? String == "Aqua")
        #expect(fields["ProcessType"] as? String == "Interactive")
        #expect(fields["StandardErrorPath"] as? String == "/tmp/pingud.log")
        #expect(fields["EnvironmentVariables"] == nil)
    }

    @Test func plistPassesPathVariablesThrough() throws {
        let agent = LaunchAgent(
            daemonPath: "/p", logPath: "/l",
            environment: LaunchAgent.passedEnvironment([
                "XDG_STATE_HOME": "/s", "XDG_CONFIG_HOME": "/c", "PINGU_SOCKET": "/s/p.sock", "SECRET": "x",
            ]))
        let fields = try plist(agent)
        #expect(
            fields["EnvironmentVariables"] as? [String: String]
                == ["XDG_STATE_HOME": "/s", "XDG_CONFIG_HOME": "/c", "PINGU_SOCKET": "/s/p.sock"])
    }

    @Test func plistLivesInTheUsersLaunchAgents() {
        let url = LaunchAgent.plistURL(environment: ["HOME": "/Users/me"])
        #expect(url.path == "/Users/me/Library/LaunchAgents/\(LaunchAgent.label).plist")
    }

    @Test func daemonPathIsBesidePinguWithoutResolvingSymlinks() throws {
        let dir = try TemporaryDirectory()
        let bin = dir.url.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        for name in ["pingu", "pingud"] {
            FileManager.default.createFile(
                atPath: bin.appendingPathComponent(name).path, contents: Data(), attributes: [.posixPermissions: 0o755])
        }

        #expect(LaunchAgent.daemonPath(executable: bin.path + "/pingu", environment: [:]) == bin.path + "/pingud")
        #expect(
            LaunchAgent.daemonPath(executable: "pingu", environment: ["PATH": "/nope:" + bin.path])
                == bin.path + "/pingud", "a bare name is looked up on PATH")
        #expect(LaunchAgent.daemonPath(executable: "/nope/pingu", environment: [:]) == nil)
    }

    @Test func installWritesPlistAndBootstrapsIt() throws {
        let home = try TemporaryDirectory()
        let recorder = Recorder()
        let environment = ["HOME": home.url.path]
        let status = LaunchAgentCommand.run(
            ["install"], io: recorder.io(environment: environment), daemonPath: "/opt/pingud", userID: 501,
            launchctl: recorder.launchctl)

        #expect(status == 0)
        let plistURL = LaunchAgent.plistURL(environment: environment)
        let written = try PropertyListSerialization.propertyList(from: Data(contentsOf: plistURL), format: nil)
        #expect((written as? [String: Any])?["ProgramArguments"] as? [String] == ["/opt/pingud"])
        #expect(
            recorder.calls == [
                ["bootout", "gui/501/\(LaunchAgent.label)"],
                ["bootstrap", "gui/501", plistURL.path],
            ])
        #expect(recorder.stdout.contains(plistURL.path))
        let stateDirectory = PinguPaths.stateDirectory(environment: environment)
        #expect(FileManager.default.fileExists(atPath: stateDirectory.path), "launchd needs the log directory")
    }

    @Test func installReportsABootstrapFailure() throws {
        let home = try TemporaryDirectory()
        let recorder = Recorder()
        recorder.launchctlStatus = { $0.first == "bootstrap" ? 5 : 0 }
        let status = LaunchAgentCommand.run(
            ["install"], io: recorder.io(environment: ["HOME": home.url.path]), daemonPath: "/opt/pingud",
            userID: 501, launchctl: recorder.launchctl)
        #expect(status == 1)
        #expect(recorder.stderr.contains("launchctl bootstrap"))
    }

    @Test func installFailsWithoutTheDaemon() throws {
        let home = try TemporaryDirectory()
        let recorder = Recorder()
        let status = LaunchAgentCommand.run(
            ["install"], io: recorder.io(environment: ["HOME": home.url.path]), daemonPath: nil, userID: 501,
            launchctl: recorder.launchctl)
        #expect(status == 1)
        #expect(recorder.stderr.contains("pingud"))
        #expect(recorder.calls.isEmpty)
    }

    @Test func uninstallBootsOutAndRemovesThePlist() throws {
        let home = try TemporaryDirectory()
        let recorder = Recorder()
        let environment = ["HOME": home.url.path]
        _ = LaunchAgentCommand.run(
            ["install"], io: recorder.io(environment: environment), daemonPath: "/opt/pingud", userID: 501,
            launchctl: recorder.launchctl)
        let status = LaunchAgentCommand.run(
            ["uninstall"], io: recorder.io(environment: environment), daemonPath: nil, userID: 501,
            launchctl: recorder.launchctl)

        #expect(status == 0)
        #expect(recorder.calls.last == ["bootout", "gui/501/\(LaunchAgent.label)"])
        #expect(!FileManager.default.fileExists(atPath: LaunchAgent.plistURL(environment: environment).path))
    }

    @Test func uninstallWithNothingInstalledSucceeds() throws {
        let home = try TemporaryDirectory()
        let recorder = Recorder()
        recorder.launchctlStatus = { _ in 3 }
        let status = LaunchAgentCommand.run(
            ["uninstall"], io: recorder.io(environment: ["HOME": home.url.path]), daemonPath: nil, userID: 501,
            launchctl: recorder.launchctl)
        #expect(status == 0)
    }

    @Test func otherCommandsAreLeftToPinguCLI() {
        let recorder = Recorder()
        for arguments in [["send", "-"], ["hook", "claude"], []] {
            let status = LaunchAgentCommand.run(
                arguments, io: recorder.io(environment: [:]), daemonPath: nil, userID: 501,
                launchctl: recorder.launchctl)
            #expect(status == nil, "\(arguments)")
        }
        #expect(recorder.calls.isEmpty)
    }

    @Test func extraArgumentsAreAUsageError() {
        let recorder = Recorder()
        let status = LaunchAgentCommand.run(
            ["install", "extra"], io: recorder.io(environment: [:]), daemonPath: "/opt/pingud", userID: 501,
            launchctl: recorder.launchctl)
        #expect(status == PinguCLI.usageExitCode)
        #expect(recorder.stderr.contains("usage"))
        #expect(recorder.calls.isEmpty)
    }
}
