import Foundation
import PinguCore
import PinguMac
import Testing

@Suite struct OverlayThemeTests {
    static let allThemes = PinguConfig.OverlayTheme.allCases

    @Test(arguments: allThemes)
    func everyThemeColorsEveryTag(_ name: PinguConfig.OverlayTheme) {
        let theme = OverlayTheme.named(name)
        for kind in EventKind.allCases {
            #expect(theme.tagColors[kind] != nil, "\(name) has no color for \(kind)")
        }
    }

    @Test func standardThemeKeepsTheDesignColors() {
        let theme = OverlayTheme.named(.standard)
        #expect(theme.tagColors[.taskComplete] == RGB(hex: 0x3ecf8e))
        #expect(theme.tagColors[.needsInput] == RGB(hex: 0xf5b74f))
        #expect(theme.tagColors[.error] == RGB(hex: 0xff6b6b))
        #expect(theme.tagColors[.jobDone] == RGB(hex: 0x7fb2ff))
        #expect(!theme.glow && !theme.scanLines && !theme.darkEdges)
        #expect(theme.border == nil)
    }

    @Test func amberThemeIsAmberOnNearBlack() {
        let theme = OverlayTheme.named(.amberCRT)
        let amber = RGB(hex: 0xffb000)
        #expect(theme.background == RGB(hex: 0x0e0a04))
        #expect(theme.primaryText == amber)
        #expect(theme.border == amber)
        #expect(EventKind.allCases.allSatisfy { theme.tagColors[$0] == amber })
        #expect(theme.glow && theme.scanLines && theme.darkEdges)
    }

    @Test func tagColorFollowsTheTheme() {
        #expect(OverlayTag(.error).color == RGB(hex: 0xff6b6b))
        #expect(OverlayTag(.error, theme: .named(.amberCRT)).color == RGB(hex: 0xffb000))
    }

    @Test func lineCarriesItsKindAndThemedTag() {
        let event = Event(source: "s", event: .error, title: "t")
        let line = OverlayLine(event, theme: .named(.amberCRT))
        #expect(line.kind == .error)
        #expect(line.tag == OverlayTag(text: "FAIL", color: RGB(hex: 0xffb000)))
        #expect(OverlayLine(event).tag.color == RGB(hex: 0xff6b6b), "the default theme is standard")
    }

    // MARK: Tag shape

    @Test func standardThemeInvertsTagsOnlyInOneLineMode() {
        let theme = OverlayTheme.named(.standard)
        for kind in EventKind.allCases {
            #expect(!theme.isInverted(kind, mode: .stream))
            #expect(theme.isInverted(kind, mode: .line))
        }
        #expect(theme.tagLabel("WAIT", kind: .needsInput, mode: .stream) == "WAIT")
        #expect(theme.tagLabel("OK", kind: .taskComplete, mode: .line) == " OK ")
        #expect(theme.tagColumnWidth(mode: .stream) == 4)
    }

    @Test(arguments: [PinguConfig.OverlayMode.stream, .line])
    func amberThemeMarksSeverityByShape(mode: PinguConfig.OverlayMode) {
        let theme = OverlayTheme.named(.amberCRT)
        #expect(theme.isInverted(.needsInput, mode: mode))
        #expect(theme.isInverted(.error, mode: mode))
        #expect(theme.isInverted(.contextLimit, mode: mode))
        #expect(!theme.isInverted(.taskComplete, mode: mode))
        #expect(!theme.isInverted(.jobDone, mode: mode))
        #expect(!theme.isInverted(.sessionStart, mode: mode))
        #expect(theme.tagLabel("FAIL", kind: .error, mode: mode) == " FAIL ")
        #expect(theme.tagLabel("OK", kind: .taskComplete, mode: mode) == "[OK]")
        #expect(theme.tagLabel("DONE", kind: .jobDone, mode: mode) == "[DONE]")
    }

    @Test func amberStreamTagColumnFitsTheWidestLabel() {
        #expect(OverlayTheme.named(.amberCRT).tagColumnWidth(mode: .stream) == 6)
    }

    // MARK: Contrast

    @Test func contrastMatchesKnownValues() {
        let black = RGB(hex: 0x000000)
        let white = RGB(hex: 0xffffff)
        #expect(abs(white.contrast(with: black) - 21) < 0.01)
        #expect(abs(black.contrast(with: black) - 1) < 0.01)
        #expect(abs(RGB(hex: 0x767676).contrast(with: white) - 4.54) < 0.01)
    }

    @Test func blendingMixesTowardTheBackground() {
        let mixed = RGB(hex: 0xffffff).blended(over: RGB(hex: 0x000000), opacity: 0.5)
        #expect(mixed == RGB(hex: 0x808080))
    }

    @Test func amberDimmedLinesKeepReadableContrast() {
        let theme = OverlayTheme.named(.amberCRT)
        let colors = [theme.primaryText, theme.secondaryText] + EventKind.allCases.compactMap { theme.tagColors[$0] }
        for color in colors {
            let dimmed = color.blended(over: theme.background, opacity: OverlayLine.minimumOpacity)
            #expect(dimmed.contrast(with: theme.background) >= 4.5, "\(color) dims below 4.5:1")
        }
    }

    @Test func amberInvertedTagTextIsReadable() {
        let theme = OverlayTheme.named(.amberCRT)
        for kind in EventKind.allCases where theme.isInverted(kind, mode: .stream) {
            let block = theme.tagColors[kind]!.blended(over: theme.background, opacity: OverlayLine.minimumOpacity)
            #expect(theme.background.contrast(with: block) >= 4.5)
        }
    }
}
