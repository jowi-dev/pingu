import Foundation
import PinguCore
import PinguLinux
import PinguOverlay
import Testing

@Suite struct NotificationTests {
    @Test func summaryHasTagProjectAndTitle() {
        let event = Event(
            source: "claude", event: .needsInput, title: "Permission needed", body: "Bash", project: "pingu")
        #expect(
            LinuxNotification.arguments(for: event) == [
                "--app-name=pingu", "--urgency=normal", "--expire-time=4000",
                "--", "WAIT pingu: Permission needed", "Bash · claude",
            ])
    }

    @Test func missingProjectAndBodyAreLeftOut() {
        let event = Event(source: "ci", event: .error, title: "-rf failed")
        // "--" keeps a title that starts with a dash from being read as an option.
        #expect(LinuxNotification.arguments(for: event).suffix(3) == ["--", "FAIL -rf failed", "ci"])
    }

    @Test func sessionEventsAreLowUrgency() {
        let event = Event(source: "claude", event: .sessionStart, title: "Session started")
        #expect(LinuxNotification.arguments(for: event).contains("--urgency=low"))
    }
}

@Suite struct LinuxSoundTests {
    @Test func defaultsUseFreedesktopThemeNames() {
        let config = PinguConfig()
        #expect(config.soundName(for: .taskComplete, defaults: LinuxSound.defaults) == "complete")
        #expect(config.soundName(for: .needsInput, defaults: LinuxSound.defaults) == "message-new-instant")
        #expect(config.soundName(for: .error, defaults: LinuxSound.defaults) == "dialog-error")
        #expect(config.soundName(for: .jobDone, defaults: LinuxSound.defaults) == "bell")
        #expect(config.soundName(for: .contextLimit, defaults: LinuxSound.defaults) == "dialog-warning")
        #expect(config.soundName(for: .sessionStart, defaults: LinuxSound.defaults) == nil)
    }

    @Test func findsThemeSoundInFirstDataDirThatHasIt() {
        let present: Set = [
            "/b/sounds/freedesktop/stereo/bell.oga",
            "/c/sounds/freedesktop/stereo/bell.oga",
        ]
        let file = LinuxSound.file(
            named: "bell", environment: ["XDG_DATA_DIRS": "/a:/b:/c"], fileExists: present.contains)
        #expect(file == "/b/sounds/freedesktop/stereo/bell.oga")
    }

    @Test func fallsBackToUsrShareAndOtherExtensions() {
        let present: Set = ["/usr/share/sounds/freedesktop/stereo/pop.wav"]
        #expect(LinuxSound.file(named: "pop", environment: [:], fileExists: present.contains) == present.first)
    }

    @Test func absolutePathIsUsedAsIs() {
        let present: Set = ["/home/me/ding.ogg"]
        #expect(LinuxSound.file(named: "/home/me/ding.ogg", environment: [:], fileExists: present.contains) == "/home/me/ding.ogg")
        #expect(LinuxSound.file(named: "/missing.ogg", environment: [:], fileExists: present.contains) == nil)
    }
}

/// Records the commands the handler runs.
final class CommandLog: @unchecked Sendable {
    private let lock = NSLock()
    private var _commands: [[String]] = []
    var commands: [[String]] { lock.withLock { _commands } }
    func run(_ command: [String]) { lock.withLock { _commands.append(command) } }
}

@Suite struct LinuxAlertHandlerTests {
    let event = Event(source: "claude", event: .taskComplete, title: "Done", project: "pingu")

    @Test func showsNotificationAndPlaysSound() async {
        let log = CommandLog()
        let handler = LinuxAlertHandler(
            config: PinguConfig(soundVolume: 0.5), environment: [:],
            fileExists: { $0 == "/usr/share/sounds/freedesktop/stereo/complete.oga" }, run: log.run)
        await handler.handle(event)
        #expect(log.commands == [
            ["notify-send"] + LinuxNotification.arguments(for: event),
            ["pw-play", "--volume", "0.5", "/usr/share/sounds/freedesktop/stereo/complete.oga"],
        ])
    }

    @Test func overlayReplacesNotificationButSoundStillPlays() async {
        let log = CommandLog()
        let shown = CommandLog()
        let handler = LinuxAlertHandler(
            config: PinguConfig(), environment: [:],
            fileExists: { $0 == "/usr/share/sounds/freedesktop/stereo/complete.oga" }, run: log.run,
            overlay: FakeOverlay(shown: shown))
        await handler.handle(event)
        #expect(shown.commands == [["Done"]])
        #expect(log.commands.map(\.first) == ["pw-play"])
    }

    @Test func focusedSourceShowsNothingAndPlaysNothing() async {
        let log = CommandLog()
        let shown = CommandLog()
        let handler = LinuxAlertHandler(
            config: PinguConfig(), environment: [:], fileExists: { _ in true }, run: log.run,
            overlay: FakeOverlay(shown: shown), isFocused: { _ in true })
        await handler.handle(event)
        #expect(shown.commands.isEmpty)
        #expect(log.commands.isEmpty)
    }

    @Test func silentKindOrMissingFileOnlyNotifies() async {
        let log = CommandLog()
        let handler = LinuxAlertHandler(
            config: PinguConfig(), environment: [:], fileExists: { _ in false }, run: log.run)
        await handler.handle(event)
        await handler.handle(Event(source: "claude", event: .sessionEnd, title: "Bye"))
        #expect(log.commands.map(\.first) == ["notify-send", "notify-send"])
    }

    @Test func notifyModeSendsNotificationsEvenWithAnOverlay() async {
        let log = CommandLog()
        let shown = CommandLog()
        let handler = LinuxAlertHandler(
            config: PinguConfig(desktopNotifications: true), environment: [:], fileExists: { _ in false },
            run: log.run, overlay: FakeOverlay(shown: shown), isFocused: { _ in false })
        await handler.handle(event)
        #expect(shown.commands.isEmpty)
        #expect(log.commands == [["notify-send"] + LinuxNotification.arguments(for: event)])
    }

    @Test func appliedConfigPicksStyleAndSoundForLaterEvents() async {
        let log = CommandLog()
        let shown = CommandLog()
        let overlay = FakeOverlay(shown: shown)
        let handler = LinuxAlertHandler(
            config: PinguConfig(desktopNotifications: true), environment: [:], fileExists: { _ in true },
            run: log.run, overlay: overlay, isFocused: { _ in false })
        await handler.apply(PinguConfig(overlayMode: .line, overlayTheme: .amberCRT, soundVolume: 0.7))
        await handler.handle(event)
        #expect(overlay.applied == [.init(mode: .line, theme: .named(.amberCRT))])
        #expect(shown.commands == [["Done"]], "the overlay replaces notify mode")
        #expect(log.commands.map { $0.prefix(3) } == [["pw-play", "--volume", "0.7"]])
    }
}

/// Records what the handler shows in the overlay and the styles it applies.
final class FakeOverlay: LinuxOverlayDisplay, @unchecked Sendable {
    struct Style: Equatable {
        let mode: PinguConfig.OverlayMode
        let theme: OverlayTheme
    }

    let shown: CommandLog
    private let lock = NSLock()
    private var styles: [Style] = []
    var applied: [Style] { lock.withLock { styles } }

    init(shown: CommandLog) { self.shown = shown }

    func show(_ event: Event) { shown.run([event.title]) }

    func apply(mode: PinguConfig.OverlayMode, theme: OverlayTheme) {
        lock.withLock { styles.append(Style(mode: mode, theme: theme)) }
    }
}
