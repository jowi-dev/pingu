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
        #"{"overlay":{"mode":1}}"#,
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

@Suite struct PlatformSectionTests {
    let json = #"""
        {"overlay":{"mode":"line","theme":"amber-crt"},
         "sound":{"volume":0.5,"names":{"error":"Funk","job_done":"Glass"}},
         "linux":{"overlay":{"mode":"stream"},"sound":{"names":{"error":"dialog-error"}}},
         "macos":{"repeat_window_seconds":9}}
        """#

    @Test func linuxSectionWinsOnLinuxAndMergesNestedObjects() throws {
        let config = try PinguConfig.parse(Data(json.utf8), platform: .linux)
        #expect(config.overlayMode == .stream)
        #expect(config.overlayTheme == .amberCRT, "keys the section leaves out keep the top-level value")
        #expect(config.soundVolume == 0.5)
        #expect(config.soundNames == [.error: "dialog-error", .jobDone: "Glass"])
        #expect(config.repeatWindowSeconds == 3, "the macos section is ignored on Linux")
    }

    @Test func macosSectionWinsOnMacOS() throws {
        let config = try PinguConfig.parse(Data(json.utf8), platform: .macos)
        #expect(config.overlayMode == .line, "the linux section is ignored on macOS")
        #expect(config.soundNames == [.error: "Funk", .jobDone: "Glass"])
        #expect(config.repeatWindowSeconds == 9)
    }

    @Test func listsInASectionReplaceTheTopLevelList() throws {
        let json = #"""
            {"forward":[{"command":"a"},{"command":"b"}],"linux":{"forward":[{"command":"c"}]}}
            """#
        let config = try PinguConfig.parse(Data(json.utf8), platform: .linux)
        #expect(config.forwards == [Forward(target: .command("c"))])
    }

    @Test func sectionThatIsNotAnObjectIsInvalid() {
        #expect(throws: PinguConfig.LoadError.invalidValue(key: "linux")) {
            try PinguConfig.parse(Data(#"{"linux":true}"#.utf8), platform: .linux)
        }
    }

    @Test func invalidValueInsideTheSectionIsInvalid() {
        #expect(throws: PinguConfig.LoadError.invalidValue(key: "sound.volume")) {
            try PinguConfig.parse(Data(#"{"linux":{"sound":{"volume":3}}}"#.utf8), platform: .linux)
        }
    }

    @Test func currentPlatformMatchesTheBuild() {
        #if os(macOS)
            #expect(Platform.current == .macos)
        #else
            #expect(Platform.current == .linux)
        #endif
    }
}

@Suite struct OverlayModeFallbackTests {
    @Test(arguments: Platform.allCases)
    func unknownModeWarnsOnceAndUsesStream(_ platform: Platform) throws {
        let json = #"""
            {"overlay":{"mode":"hologram","theme":"amber-crt"},"sound":{"volume":0.5},
             "events":{"error":false},"forward":[{"command":"x"}]}
            """#
        let config = try PinguConfig.parse(Data(json.utf8), platform: platform)
        #expect(config.overlayMode == .stream)
        #expect(!config.desktopNotifications)
        #expect(config.warnings == [#"overlay.mode "hologram" is not available on \#(platform.rawValue); using stream"#])
        #expect(config.overlayTheme == .amberCRT)
        #expect(config.soundVolume == 0.5)
        #expect(!config.isEnabled(.error))
        #expect(config.forwards.count == 1)
    }

    @Test func notifyModeSendsDesktopNotificationsOnLinux() throws {
        let config = try PinguConfig.parse(Data(#"{"overlay":{"mode":"notify"}}"#.utf8), platform: .linux)
        #expect(config.desktopNotifications)
        #expect(config.warnings.isEmpty)
    }

    @Test func notifyModeFallsBackToStreamOnMacOS() throws {
        let config = try PinguConfig.parse(Data(#"{"overlay":{"mode":"notify"}}"#.utf8), platform: .macos)
        #expect(!config.desktopNotifications)
        #expect(config.overlayMode == .stream)
        #expect(config.warnings == [#"overlay.mode "notify" is not available on macos; using stream"#])
    }

    @Test func drawnModesWorkOnBothPlatforms() throws {
        for platform in Platform.allCases {
            let config = try PinguConfig.parse(Data(#"{"overlay":{"mode":"line"}}"#.utf8), platform: platform)
            #expect(config.overlayMode == .line)
            #expect(!config.desktopNotifications)
        }
    }
}
