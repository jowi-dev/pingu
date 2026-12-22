import Foundation
import PinguCore
import PinguLinux
import PinguOverlay
import Testing

@Suite struct OverlayMarkupTests {
    let utc = TimeZone(identifier: "UTC")!

    func line(_ kind: EventKind, theme: OverlayTheme, body: String? = nil) -> OverlayLine {
        OverlayLine(
            Event(
                source: "claude", event: kind, title: "Done", body: body, project: "pingu",
                time: "2026-12-22T12:34:56Z"),
            theme: theme, timeZone: utc)
    }

    @Test func streamRowColorsEachColumnAndEscapesText() {
        let theme = OverlayTheme.named(.standard)
        let markup = OverlayMarkup.streamRow(line(.taskComplete, theme: theme, body: "a <b> & c"), theme: theme, opacity: 1)
        #expect(
            markup
                == "<span foreground=\"#8c8c8c\" alpha=\"100%\">12:34:56  </span>"
                + "<span foreground=\"#3ecf8e\" alpha=\"100%\" weight=\"bold\">OK</span>    "
                + "<span foreground=\"#ebebeb\" alpha=\"100%\">pingu          </span>"
                + "<span foreground=\"#8c8c8c\" alpha=\"100%\">claude   </span>"
                + "<span foreground=\"#ebebeb\" alpha=\"100%\">Done: a &lt;b&gt; &amp; c</span>")
    }

    @Test func invertedTagIsBackgroundTextOnATagColoredBlock() {
        let theme = OverlayTheme.named(.amberCRT)
        let markup = OverlayMarkup.streamRow(line(.error, theme: theme), theme: theme, opacity: 0.7)
        // The block covers only the label; the padding after it is plain.
        #expect(markup.contains(
            "<span foreground=\"#0e0a04\" background=\"#ffb000\" bgalpha=\"70%\" weight=\"bold\"> FAIL </span>  <span"))
        #expect(markup.hasPrefix("<span foreground=\"#e69e00\" alpha=\"70%\">12:34:56  </span>"))
    }

    @Test func plainAmberTagIsBracketed() {
        let theme = OverlayTheme.named(.amberCRT)
        let markup = OverlayMarkup.streamRow(line(.taskComplete, theme: theme), theme: theme, opacity: 1)
        #expect(markup.contains("weight=\"bold\">[OK]</span>    <span"))
    }

    @Test func barHasTagRestAndMoreCount() {
        let theme = OverlayTheme.named(.standard)
        let bar = OverlayMarkup.bar(line(.needsInput, theme: theme), theme: theme)
        #expect(bar.tag == "<span foreground=\"#000000\" background=\"#f5b74f\" weight=\"bold\"> WAIT </span>")
        #expect(
            bar.rest
                == "<span foreground=\"#ebebeb\">pingu  </span>"
                + "<span foreground=\"#8c8c8c\">claude  </span>"
                + "<span foreground=\"#ebebeb\">Done</span>")
        #expect(OverlayMarkup.more(3, theme: theme) == "<span foreground=\"#8c8c8c\">+3 more</span>")
    }

    @Test func headerIsSecondaryText() {
        #expect(
            OverlayMarkup.header("$ tail -f ~/x & y", theme: .named(.standard))
                == "<span foreground=\"#8c8c8c\">$ tail -f ~/x &amp; y</span>")
    }
}
