import Foundation
import PinguCore
import Testing

@Suite struct ConfigReloaderTests {
    let dir: TemporaryDirectory
    let url: URL
    let log = LogCollector()

    init() throws {
        dir = try TemporaryDirectory()
        url = dir.url.appendingPathComponent("config.json")
    }

    func write(_ json: String) throws {
        try Data(json.utf8).write(to: url)
    }

    func reloader(current: PinguConfig = PinguConfig()) -> ConfigReloader {
        ConfigReloader(url: url, platform: .linux, current: current, log: log.append)
    }

    @Test func validFileBecomesTheCurrentConfig() throws {
        let reloader = reloader()
        try write(#"{"overlay":{"mode":"line"},"sound":{"volume":0.8}}"#)
        let applied = try #require(reloader.reload())
        #expect(applied.overlayMode == .line)
        #expect(applied.soundVolume == 0.8)
        #expect(reloader.current == applied)
        #expect(log.lines == ["pingud: reloaded \(url.path)"])
    }

    @Test func invalidFileKeepsThePreviousConfig() throws {
        let previous = PinguConfig(overlayMode: .line, soundVolume: 0.8)
        let reloader = reloader(current: previous)
        try write(#"{"sound":{"volume":"loud"}}"#)
        #expect(reloader.reload() == nil)
        #expect(reloader.current == previous)
        #expect(
            log.lines == [
                #"pingud: \#(url.path): config key "sound.volume" has an invalid value; keeping the previous config"#
            ])
    }

    @Test func missingFileGivesTheDefaults() throws {
        let reloader = reloader(current: PinguConfig(overlayMode: .line))
        #expect(reloader.reload() == PinguConfig())
    }

    @Test func warningsAreLogged() throws {
        let reloader = reloader()
        try write(#"{"overlay":{"mode":"hologram"}}"#)
        #expect(reloader.reload() != nil)
        #expect(
            log.lines == [
                #"pingud: \#(url.path): overlay.mode "hologram" is not available on linux; using stream"#,
                "pingud: reloaded \(url.path)",
            ])
    }

    @Test func forwardChangesWaitForARestart() throws {
        let running = [Forward(target: .command("old"))]
        let reloader = reloader(current: PinguConfig(forwards: running))
        try write(#"{"forward":[{"command":"new"}],"sound":{"volume":0.8}}"#)
        let applied = try #require(reloader.reload())
        #expect(applied.forwards == running, "the running forwards stay until a restart")
        #expect(applied.soundVolume == 0.8)
        #expect(log.lines.first == "pingud: \(url.path): forward changes take effect after pingud restarts")
    }
}
