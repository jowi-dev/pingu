import Foundation
import PinguCore
import PinguMac
import Testing

@Suite struct FocusTests {
    let iterm = TerminalApp.iTerm2BundleID
    let terminal = "com.apple.Terminal"

    @Test func showsWhenEventHasNoTerminal() {
        #expect(!Focus.isSourceFrontmost(session: nil, frontmostBundleID: terminal, frontmostTTY: nil))
        #expect(!Focus.isSourceFrontmost(session: SessionInfo(tty: "/dev/ttys001"), frontmostBundleID: terminal, frontmostTTY: nil))
    }

    @Test func showsWhenAnotherAppIsFrontmost() {
        let session = SessionInfo(terminalBundleID: terminal)
        #expect(!Focus.isSourceFrontmost(session: session, frontmostBundleID: "com.apple.Safari", frontmostTTY: nil))
        #expect(!Focus.isSourceFrontmost(session: session, frontmostBundleID: nil, frontmostTTY: nil))
    }

    @Test func suppressesWhenSourceAppIsFrontmost() {
        let session = SessionInfo(terminalBundleID: terminal, tty: "/dev/ttys001")
        #expect(Focus.isSourceFrontmost(session: session, frontmostBundleID: terminal, frontmostTTY: nil))
    }

    @Test func iTermComparesTheCurrentTabsTTY() {
        let session = SessionInfo(terminalBundleID: iterm, tty: "/dev/ttys003")
        #expect(Focus.isSourceFrontmost(session: session, frontmostBundleID: iterm, frontmostTTY: "/dev/ttys003"))
        #expect(!Focus.isSourceFrontmost(session: session, frontmostBundleID: iterm, frontmostTTY: "/dev/ttys004"))
    }

    @Test func iTermFallsBackToTheAppWhenTheTabCannotBeRead() {
        let withTTY = SessionInfo(terminalBundleID: iterm, tty: "/dev/ttys003")
        #expect(Focus.isSourceFrontmost(session: withTTY, frontmostBundleID: iterm, frontmostTTY: nil))
        let withoutTTY = SessionInfo(terminalBundleID: iterm)
        #expect(Focus.isSourceFrontmost(session: withoutTTY, frontmostBundleID: iterm, frontmostTTY: "/dev/ttys004"))
    }

    @Test func onlyITermNeedsTheTabTTY() {
        #expect(Focus.needsFrontmostTTY(session: SessionInfo(terminalBundleID: iterm, tty: "/dev/ttys003"), frontmostBundleID: iterm))
        #expect(!Focus.needsFrontmostTTY(session: SessionInfo(terminalBundleID: iterm), frontmostBundleID: iterm))
        #expect(!Focus.needsFrontmostTTY(session: SessionInfo(terminalBundleID: terminal, tty: "/dev/ttys003"), frontmostBundleID: terminal))
        #expect(!Focus.needsFrontmostTTY(session: SessionInfo(terminalBundleID: iterm, tty: "/dev/ttys003"), frontmostBundleID: terminal))
    }

    @Test func currentTTYScriptAsksITermForTheCurrentSession() {
        let script = ITermScript.currentTTY
        #expect(script.contains(#"tell application id "com.googlecode.iterm2""#))
        #expect(script.contains("tty of current session of current window"))
    }

    @Test func selectScriptFindsTheSessionByTTY() {
        let script = ITermScript.select(tty: "/dev/ttys003")
        #expect(script.contains(#"if tty of s is "/dev/ttys003" then"#))
        #expect(script.contains("select t"))
        #expect(script.contains("select s"))
        #expect(script.contains("activate"))
    }

    @Test func selectScriptEscapesQuotesAndBackslashes() {
        let script = ITermScript.select(tty: #"/dev/x" then do shell script "rm\"#)
        #expect(script.contains(#""/dev/x\" then do shell script \"rm\\""#))
        #expect(!script.contains(#"x" then do shell"#))
    }
}
