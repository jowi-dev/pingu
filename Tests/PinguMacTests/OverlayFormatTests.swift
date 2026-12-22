import Foundation
import PinguCore
import PinguMac
import Testing

@Suite struct OverlayFormatTests {
    let utc = TimeZone(identifier: "UTC")!

    @Test func tagsAndColorsMatchTheDesign() {
        #expect(OverlayTag(.taskComplete) == OverlayTag(text: "OK", color: RGB(hex: 0x3ecf8e)))
        #expect(OverlayTag(.needsInput) == OverlayTag(text: "WAIT", color: RGB(hex: 0xf5b74f)))
        #expect(OverlayTag(.error) == OverlayTag(text: "FAIL", color: RGB(hex: 0xff6b6b)))
        #expect(OverlayTag(.jobDone) == OverlayTag(text: "DONE", color: RGB(hex: 0x7fb2ff)))
        #expect(OverlayTag(.contextLimit).text == "WARN")
        #expect(OverlayTag(.sessionStart).text == "INFO")
        #expect(OverlayTag(.sessionEnd).text == "INFO")
    }

    @Test func hexColorSplitsIntoComponents() {
        let color = RGB(hex: 0x3ecf8e)
        #expect(color.red == 0x3e)
        #expect(color.green == 0xcf)
        #expect(color.blue == 0x8e)
    }

    @Test func columnsFormatTimeTagProjectSourceAndMessage() {
        let event = Event(
            source: "claude", event: .needsInput, title: "Permission needed", body: "Bash", project: "pingu",
            time: "2026-12-22T09:08:26Z")
        let line = OverlayLine(event, timeZone: utc)
        #expect(line.time == "09:08:26")
        #expect(line.tag.text == "WAIT")
        #expect(line.project == "pingu")
        #expect(line.source == "claude")
        #expect(line.message == "Permission needed: Bash")
    }

    @Test func timeAcceptsFractionalSecondsAndOffsets() {
        let fractional = Event(source: "s", event: .error, title: "t", time: "2026-12-22T09:08:26.512Z")
        #expect(OverlayLine(fractional, timeZone: utc).time == "09:08:26")
        let offset = Event(source: "s", event: .error, title: "t", time: "2026-12-22T04:08:26-05:00")
        #expect(OverlayLine(offset, timeZone: utc).time == "09:08:26")
    }

    @Test func unreadableOrMissingTimeShowsPlaceholder() {
        let bad = Event(source: "s", event: .error, title: "t", time: "yesterday")
        #expect(OverlayLine(bad, timeZone: utc).time == "--:--:--")
        let missing = Event(source: "s", event: .error, title: "t")
        #expect(OverlayLine(missing, timeZone: utc).time == "--:--:--")
    }

    @Test func messageIsTitleAloneWithoutBody() {
        let event = Event(source: "s", event: .taskComplete, title: "Task complete", body: "")
        #expect(OverlayLine(event, timeZone: utc).message == "Task complete")
    }

    @Test func missingProjectShowsDash() {
        let event = Event(source: "s", event: .taskComplete, title: "t")
        #expect(OverlayLine(event, timeZone: utc).project == "-")
    }

    @Test func messageJoinsLinesOfBodyIntoOne() {
        let event = Event(source: "s", event: .error, title: "Command failed", body: "a\nb")
        #expect(OverlayLine(event, timeZone: utc).message == "Command failed: a b")
    }

    @Test func fitPadsShortTextAndCutsLongText() {
        #expect(OverlayLine.fit("pingu", width: 8) == "pingu   ")
        #expect(OverlayLine.fit("a-very-long-project", width: 8) == "a-very-…")
        #expect(OverlayLine.fit("exactly8", width: 8) == "exactly8")
    }

    @Test(arguments: [(0, 1.0), (1, 0.9), (2, 0.8), (3, 0.7), (4, 0.7), (20, 0.7)])
    func olderLinesDimToSeventyPercent(age: Int, opacity: Double) {
        #expect(abs(OverlayLine.opacity(age: age) - opacity) < 0.0001)
    }
}
