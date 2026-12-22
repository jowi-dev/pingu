#if canImport(AppKit)
    import AppKit
    import PinguCore

    /// Shows the overlay on every screen, appends events while it is open, and
    /// closes it `OverlayStack.dismissDelay` seconds after the last event.
    @MainActor
    public final class OverlayController {
        private let mode: PinguConfig.OverlayMode
        private let theme: OverlayTheme
        private let header: String
        private var stack = OverlayStack()
        private var panels: [OverlayPanel] = []
        private var dismissTimer: Timer?

        /// - Parameters:
        ///   - mode: stream or one-line.
        ///   - theme: the colors and effects to draw with.
        ///   - eventLog: the event log, named in the stream panel's header.
        public init(mode: PinguConfig.OverlayMode, theme: OverlayTheme, eventLog: URL) {
            self.mode = mode
            self.theme = theme
            header = "$ tail -f " + (eventLog.path as NSString).abbreviatingWithTildeInPath
        }

        public func show(_ event: Event) {
            if stack.events.isEmpty {
                makePanels()
            }
            stack.append(event, now: Date())
            for panel in panels {
                panel.update(stack: stack)
                panel.orderFrontRegardless()
            }
            scheduleDismiss()
        }

        public func dismiss() {
            dismissTimer?.invalidate()
            dismissTimer = nil
            for panel in panels {
                panel.orderOut(nil)
            }
            panels = []
            stack.clear()
        }

        /// Builds one panel per connected screen. It runs each time the overlay
        /// opens, so screens plugged in while it was closed are included.
        private func makePanels() {
            panels = NSScreen.screens.map { screen in
                OverlayPanel(screen: screen, mode: mode, theme: theme, header: header) { [weak self] event in
                    TerminalFocuser.focus(event.session)
                    // The click is still being handled by one of the panels, so
                    // they are released on the next turn of the run loop.
                    DispatchQueue.main.async { self?.dismiss() }
                }
            }
        }

        private func scheduleDismiss() {
            dismissTimer?.invalidate()
            guard let dismissDate = stack.dismissDate else { return }
            let timer = Timer(fire: dismissDate, interval: 0, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.dismiss() }
            }
            RunLoop.main.add(timer, forMode: .common)
            dismissTimer = timer
        }
    }

    /// A borderless panel above normal windows on one screen. It joins every
    /// Space and never becomes the key window, so typing in the frontmost app
    /// is never interrupted.
    @MainActor
    final class OverlayPanel: NSPanel {
        private let overlayScreen: NSScreen
        private let mode: PinguConfig.OverlayMode
        private let content: OverlayView

        init(
            screen: NSScreen, mode: PinguConfig.OverlayMode, theme: OverlayTheme, header: String,
            onClick: @escaping @MainActor (Event) -> Void
        ) {
            overlayScreen = screen
            self.mode = mode
            content = OverlayView(mode: mode, theme: theme, header: header, onClick: onClick)
            super.init(
                contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            level = .statusBar
            collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            isOpaque = false
            backgroundColor = .clear
            hasShadow = true
            hidesOnDeactivate = false
            isReleasedWhenClosed = false
            becomesKeyOnlyIfNeeded = true
            contentView = content
        }

        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }

        func update(stack: OverlayStack) {
            content.stack = stack
            setFrame(frame(for: content.preferredHeight), display: true)
            content.needsDisplay = true
        }

        /// Stream mode sits centered near the top of the screen. One-line mode
        /// spans the bottom edge of the area above the Dock.
        private func frame(for height: CGFloat) -> NSRect {
            let area = overlayScreen.visibleFrame
            switch mode {
            case .stream:
                let width = min(OverlayView.streamWidth, area.width - 2 * OverlayView.margin)
                return NSRect(
                    x: area.midX - width / 2, y: area.maxY - OverlayView.margin - height, width: width, height: height)
            case .line:
                return NSRect(x: area.minX, y: area.minY, width: area.width, height: height)
            }
        }
    }
#endif
