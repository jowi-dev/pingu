import Foundation
import PinguCore
import PinguMac
import Testing

@Suite struct SoundChoiceTests {
    @Test func defaultsGiveAttentionKindsASoundAndSessionsNone() {
        let config = PinguConfig()
        #expect(SoundChoice.name(for: .taskComplete, config: config) == "Glass")
        #expect(SoundChoice.name(for: .needsInput, config: config) == "Ping")
        #expect(SoundChoice.name(for: .error, config: config) == "Basso")
        #expect(SoundChoice.name(for: .jobDone, config: config) == "Hero")
        #expect(SoundChoice.name(for: .contextLimit, config: config) == "Pop")
        #expect(SoundChoice.name(for: .sessionStart, config: config) == nil)
        #expect(SoundChoice.name(for: .sessionEnd, config: config) == nil)
    }

    @Test func configReplacesOrSilencesAKind() {
        let config = PinguConfig(soundNames: [.error: "Funk", .taskComplete: "", .sessionStart: "Tink"])
        #expect(SoundChoice.name(for: .error, config: config) == "Funk")
        #expect(SoundChoice.name(for: .taskComplete, config: config) == nil)
        #expect(SoundChoice.name(for: .sessionStart, config: config) == "Tink")
        #expect(SoundChoice.name(for: .jobDone, config: config) == "Hero")
    }

    @Test func disabledSoundsPlayNothing() {
        let config = PinguConfig(soundEnabled: false, soundNames: [.error: "Funk"])
        for kind in EventKind.allCases {
            #expect(SoundChoice.name(for: kind, config: config) == nil)
        }
    }
}
