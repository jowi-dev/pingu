import Foundation
import PinguCore
import Testing

@Suite struct ConfigTests {
    @Test func defaultsEnableEverythingWithThreeSecondWindow() {
        let config = PinguConfig()
        #expect(EventKind.allCases.allSatisfy(config.isEnabled))
        #expect(config.repeatWindowSeconds == 3)
        #expect(config.overlayMode == .stream)
        #expect(config.overlayTheme == .standard)
        #expect(config.soundEnabled)
        #expect(config.soundVolume == PinguConfig.defaultSoundVolume)
        #expect(config.soundNames.isEmpty)
    }

    @Test func parsesOverlayAndSound() throws {
        let json = #"""
            {"overlay":{"mode":"line","theme":"amber-crt"},
             "sound":{"enabled":false,"volume":0.5,"names":{"error":"Funk","task_complete":"","made_up":"x"}}}
            """#
        let config = try PinguConfig.parse(Data(json.utf8))
        #expect(config.overlayMode == .line)
        #expect(config.overlayTheme == .amberCRT)
        #expect(!config.soundEnabled)
        #expect(config.soundVolume == 0.5)
        #expect(config.soundNames == [.error: "Funk", .taskComplete: ""], "an unknown kind is ignored")
    }

    @Test func parsesEventTogglesAndWindow() throws {
        let json = #"{"events":{"session_start":false,"error":true},"repeat_window_seconds":5}"#
        let config = try PinguConfig.parse(Data(json.utf8))
        #expect(!config.isEnabled(.sessionStart))
        #expect(config.isEnabled(.error))
        #expect(config.isEnabled(.taskComplete), "kinds not listed are on")
        #expect(config.repeatWindowSeconds == 5)
    }

    @Test func ignoresUnknownKeysAndKinds() throws {
        let json = #"{"overlay":{"glow":true},"sound":{"pitch":2},"events":{"made_up":false},"forward":[]}"#
        #expect(try PinguConfig.parse(Data(json.utf8)) == PinguConfig())
    }

    @Test(arguments: [
        "not json",
        "[]",
        #"{"events":[]}"#,
        #"{"events":{"error":"no"}}"#,
        #"{"repeat_window_seconds":"3"}"#,
        #"{"repeat_window_seconds":-1}"#,
        #"{"overlay":"line"}"#,
        #"{"overlay":{"mode":"bar"}}"#,
        #"{"overlay":{"theme":"crt"}}"#,
        #"{"overlay":{"theme":1}}"#,
        #"{"sound":{"enabled":"yes"}}"#,
        #"{"sound":{"volume":1.5}}"#,
        #"{"sound":{"volume":-0.1}}"#,
        #"{"sound":{"names":{"error":3}}}"#,
    ])
    func rejectsInvalidConfig(_ json: String) {
        #expect(throws: PinguConfig.LoadError.self) { try PinguConfig.parse(Data(json.utf8)) }
    }

    @Test func missingFileGivesDefaultsWithoutError() {
        let url = URL(fileURLWithPath: "/nonexistent/pingu/config.json")
        let (config, error) = PinguConfig.load(from: url)
        #expect(config == PinguConfig())
        #expect(error == nil)
    }

    @Test func invalidFileGivesDefaultsAndError() throws {
        let dir = try TemporaryDirectory()
        let url = dir.url.appendingPathComponent("config.json")
        try Data(#"{"events":{"error":false},"repeat_window_seconds":"x"}"#.utf8).write(to: url)
        let (config, error) = PinguConfig.load(from: url)
        #expect(config == PinguConfig())
        #expect(error == .invalidValue(key: "repeat_window_seconds"))
    }
}
