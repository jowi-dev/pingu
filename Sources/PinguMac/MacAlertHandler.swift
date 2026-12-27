#if canImport(AppKit)
    import AppKit
    import PinguCore

    /// The macOS output handler: shows the overlay and plays a sound for each
    /// event, unless the event's terminal is already frontmost.
    @MainActor
    public final class MacAlertHandler: OutputHandler {
        private let eventLog: URL
        private var config: PinguConfig
        private var overlay: OverlayController
        private var sounds: SoundPlayer

        /// - Parameters:
        ///   - config: the daemon's settings, which pick the overlay mode, theme, and sounds.
        ///   - eventLog: the event log, named in the stream panel's header.
        public init(config: PinguConfig, eventLog: URL) {
            self.eventLog = eventLog
            self.config = config
            overlay = OverlayController(
                mode: config.overlayMode, theme: .named(config.overlayTheme), eventLog: eventLog)
            sounds = SoundPlayer(config: config)
        }

        /// Uses `config` for later events. A new overlay mode or theme closes
        /// the open overlay and builds a new one.
        public func apply(_ config: PinguConfig) async {
            if config.overlayMode != self.config.overlayMode || config.overlayTheme != self.config.overlayTheme {
                overlay.dismiss()
                overlay = OverlayController(
                    mode: config.overlayMode, theme: .named(config.overlayTheme), eventLog: eventLog)
            }
            sounds = SoundPlayer(config: config)
            self.config = config
        }

        public func handle(_ event: Event) async {
            let frontmost = TerminalFocuser.frontmostBundleID()
            let frontmostTTY =
                Focus.needsFrontmostTTY(session: event.session, frontmostBundleID: frontmost)
                ? TerminalFocuser.iTermCurrentTTY() : nil
            if Focus.isSourceFrontmost(session: event.session, frontmostBundleID: frontmost, frontmostTTY: frontmostTTY) {
                return
            }
            overlay.show(event)
            sounds.play(for: event.event)
        }
    }

    /// Runs the daemon's AppKit event loop as a background app with no Dock
    /// icon and no menu bar. It never returns.
    @MainActor
    public enum MacApp {
        public static func run() -> Never {
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            app.run()
            exit(0)
        }
    }
#endif
