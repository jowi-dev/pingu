import Foundation
import PinguCore
import PinguLinux
import Testing

/// Records what the commands print and which systemctl calls they make.
final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var _stdout = ""
    private var _stderr = ""
    private var _calls: [[String]] = []
    var systemctlStatus: @Sendable ([String]) -> Int32 = { _ in 0 }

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

    func systemctl(_ arguments: [String]) -> Int32 {
        lock.withLock { _calls.append(arguments) }
        return systemctlStatus(arguments)
    }
}

/// A fresh directory that is removed when the value is released.
final class TemporaryDirectory {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("pg-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }
}

@Suite struct SystemdUnitTests {
    @Test func unitRunsDaemonInGraphicalSessionAndRestartsItAfterACrash() {
        let unit = SystemdUnit(daemonPath: "/home/me/.nix-profile/bin/pingud", environment: [:])
        #expect(
            unit.text == """
                [Unit]
                Description=pingu notification daemon
                PartOf=graphical-session.target
                After=graphical-session.target

                [Service]
                ExecStart=/home/me/.nix-profile/bin/pingud
                Restart=on-failure

                [Install]
                WantedBy=graphical-session.target

                """)
    }

    @Test func unitPassesEnvironmentSortedAndEscaped() {
        let unit = SystemdUnit(
            daemonPath: "/opt/my apps/pingud",
            environment: ["XDG_STATE_HOME": "/s/100%\"x\"", "PINGU_SOCKET": "/tmp/p.sock"])
        #expect(unit.text.contains("ExecStart=\"/opt/my apps/pingud\"\n"))
        #expect(
            unit.text.contains(
                "Environment=\"PINGU_SOCKET=/tmp/p.sock\"\nEnvironment=\"XDG_STATE_HOME=/s/100%%\\\"x\\\"\"\n"))
    }

    @Test func unitFileLivesInXDGConfigHome() {
        #expect(
            SystemdUnit.unitURL(environment: ["HOME": "/home/me"]).path
                == "/home/me/.config/systemd/user/pingud.service")
        #expect(
            SystemdUnit.unitURL(environment: ["HOME": "/home/me", "XDG_CONFIG_HOME": "/cfg"]).path
                == "/cfg/systemd/user/pingud.service")
    }

    @Test func passesOnlyPinguVariables() {
        let passed = SystemdUnit.passedEnvironment([
            "XDG_STATE_HOME": "/s", "XDG_CONFIG_HOME": "", "PINGU_SOCKET": "/p", "PATH": "/bin",
        ])
        #expect(passed == ["XDG_STATE_HOME": "/s", "PINGU_SOCKET": "/p"])
    }
}

@Suite struct SystemdUnitCommandTests {
    let systemd = ["--user", "daemon-reload"]

    @Test func installWritesUnitAndStartsIt() throws {
        let home = try TemporaryDirectory()
        let recorder = Recorder()
        let status = SystemdUnitCommand.run(
            ["install"], io: recorder.io(environment: ["HOME": home.url.path]),
            daemonPath: "/bin/pingud", systemctl: recorder.systemctl)
        #expect(status == 0)
        let unitURL = SystemdUnit.unitURL(environment: ["HOME": home.url.path])
        let text = try String(contentsOf: unitURL, encoding: .utf8)
        #expect(text == SystemdUnit(daemonPath: "/bin/pingud", environment: [:]).text)
        #expect(
            recorder.calls == [
                ["--user", "daemon-reload"],
                ["--user", "enable", "pingud.service"],
                ["--user", "restart", "pingud.service"],
            ])
        #expect(recorder.stdout.contains("installed \(unitURL.path)"))
    }

    @Test func installWithoutDaemonFailsBeforeSystemctl() throws {
        let home = try TemporaryDirectory()
        let recorder = Recorder()
        let status = SystemdUnitCommand.run(
            ["install"], io: recorder.io(environment: ["HOME": home.url.path]),
            daemonPath: nil, systemctl: recorder.systemctl)
        #expect(status == 1)
        #expect(recorder.calls.isEmpty)
        #expect(recorder.stderr.contains("cannot find pingud"))
    }

    @Test func installReportsSystemctlFailure() throws {
        let home = try TemporaryDirectory()
        let recorder = Recorder()
        recorder.systemctlStatus = { $0.contains("restart") ? 5 : 0 }
        let status = SystemdUnitCommand.run(
            ["install"], io: recorder.io(environment: ["HOME": home.url.path]),
            daemonPath: "/bin/pingud", systemctl: recorder.systemctl)
        #expect(status == 1)
        #expect(recorder.stderr.contains("systemctl --user restart pingud.service exited 5"))
    }

    @Test func uninstallStopsDaemonAndRemovesUnit() throws {
        let home = try TemporaryDirectory()
        let recorder = Recorder()
        let io = recorder.io(environment: ["HOME": home.url.path])
        _ = SystemdUnitCommand.run(["install"], io: io, daemonPath: "/bin/pingud", systemctl: recorder.systemctl)
        let before = recorder.calls.count

        let status = SystemdUnitCommand.run(["uninstall"], io: io, daemonPath: nil, systemctl: recorder.systemctl)

        #expect(status == 0)
        let unitURL = SystemdUnit.unitURL(environment: ["HOME": home.url.path])
        #expect(!FileManager.default.fileExists(atPath: unitURL.path))
        #expect(
            Array(recorder.calls.dropFirst(before)) == [
                ["--user", "disable", "--now", "pingud.service"],
                ["--user", "daemon-reload"],
            ])
    }

    @Test func uninstallSucceedsWhenNothingIsInstalled() throws {
        let home = try TemporaryDirectory()
        let recorder = Recorder()
        let status = SystemdUnitCommand.run(
            ["uninstall"], io: recorder.io(environment: ["HOME": home.url.path]),
            daemonPath: nil, systemctl: recorder.systemctl)
        #expect(status == 0)
        #expect(recorder.stdout.contains("no systemd unit"))
    }

    @Test func otherCommandsPassThroughAndExtraArgumentsAreAUsageError() {
        let recorder = Recorder()
        let io = recorder.io(environment: [:])
        #expect(SystemdUnitCommand.run(["send"], io: io, daemonPath: nil, systemctl: recorder.systemctl) == nil)
        #expect(SystemdUnitCommand.run([], io: io, daemonPath: nil, systemctl: recorder.systemctl) == nil)
        #expect(
            SystemdUnitCommand.run(["install", "now"], io: io, daemonPath: nil, systemctl: recorder.systemctl)
                == PinguCLI.usageExitCode)
    }
}
