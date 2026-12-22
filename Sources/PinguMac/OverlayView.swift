#if canImport(AppKit)
    import AppKit
    import PinguCore

    /// Draws the overlay's lines and turns a click into the clicked event.
    ///
    /// Stream mode draws a header and one row per event, oldest first, each
    /// dimmed by `OverlayLine.opacity(age:)`. One-line mode draws only the
    /// latest event with an inverted tag and a "+N more" count.
    @MainActor
    final class OverlayView: NSView {
        static let streamWidth: CGFloat = 760
        static let margin: CGFloat = 12
        static let padding: CGFloat = 10
        static let barHeight: CGFloat = 24
        static let fontSize: CGFloat = 12

        static let background = NSColor(white: 0, alpha: 0.92)
        static let primaryText = NSColor(white: 0.92, alpha: 1)
        static let secondaryText = NSColor(white: 0.55, alpha: 1)

        /// JetBrains Mono when it is installed, else the system monospace font.
        static let font =
            NSFont(name: "JetBrainsMono-Regular", size: fontSize)
            ?? NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        static let boldFont =
            NSFont(name: "JetBrainsMono-Bold", size: fontSize)
            ?? NSFont.monospacedSystemFont(ofSize: fontSize, weight: .bold)
        static let lineHeight = ceil(font.ascender - font.descender + font.leading) + 3

        var stack = OverlayStack()
        private let mode: PinguConfig.OverlayMode
        private let header: String
        private let onClick: @MainActor (Event) -> Void

        init(mode: PinguConfig.OverlayMode, header: String, onClick: @escaping @MainActor (Event) -> Void) {
            self.mode = mode
            self.header = header
            self.onClick = onClick
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used") }

        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        var preferredHeight: CGFloat {
            switch mode {
            case .stream:
                return 2 * Self.padding + Self.lineHeight * CGFloat(1 + stack.events.count)
            case .line:
                return Self.barHeight
            }
        }

        override func draw(_ dirtyRect: NSRect) {
            switch mode {
            case .stream: drawStream()
            case .line: drawBar()
            }
        }

        override func mouseDown(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            switch mode {
            case .stream:
                let row = Int(floor((point.y - Self.padding) / Self.lineHeight)) - 1
                if stack.events.indices.contains(row) {
                    onClick(stack.events[row])
                }
            case .line:
                if let latest = stack.latest {
                    onClick(latest)
                }
            }
        }

        // MARK: Stream mode

        private func drawStream() {
            let panel = NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8)
            Self.background.setFill()
            panel.fill()

            let width = bounds.width - 2 * Self.padding
            var y = Self.padding
            draw(text(header, color: Self.secondaryText), at: y, x: Self.padding, width: width)
            let count = stack.events.count
            for (index, event) in stack.events.enumerated() {
                y += Self.lineHeight
                let opacity = OverlayLine.opacity(age: count - 1 - index)
                draw(streamRow(OverlayLine(event), opacity: opacity), at: y, x: Self.padding, width: width)
            }
        }

        private func streamRow(_ line: OverlayLine, opacity: Double) -> NSAttributedString {
            let alpha = CGFloat(opacity)
            let row = NSMutableAttributedString()
            row.append(text(line.time + "  ", color: Self.secondaryText.withAlphaComponent(alpha)))
            row.append(
                text(
                    OverlayLine.fit(line.tag.text, width: OverlayLine.tagWidth) + "  ",
                    color: Self.color(line.tag.color).withAlphaComponent(alpha), font: Self.boldFont))
            row.append(
                text(
                    OverlayLine.fit(line.project, width: OverlayLine.projectWidth) + " ",
                    color: Self.primaryText.withAlphaComponent(alpha)))
            row.append(
                text(
                    OverlayLine.fit(line.source, width: OverlayLine.sourceWidth) + " ",
                    color: Self.secondaryText.withAlphaComponent(alpha)))
            row.append(text(line.message, color: Self.primaryText.withAlphaComponent(alpha)))
            return row
        }

        // MARK: One-line mode

        private func drawBar() {
            Self.background.setFill()
            bounds.fill()
            guard let latest = stack.latest else { return }
            let line = OverlayLine(latest)
            let tagColor = Self.color(line.tag.color)
            let textY = (bounds.height - Self.lineHeight) / 2 + 1.5

            // The inverted tag: black text on the tag's color.
            let tag = text(" " + line.tag.text + " ", color: .black, font: Self.boldFont)
            let tagWidth = ceil(tag.size().width)
            tagColor.setFill()
            NSRect(x: Self.padding, y: 4, width: tagWidth, height: bounds.height - 8).fill()
            draw(tag, at: textY, x: Self.padding, width: tagWidth)

            var trailingWidth: CGFloat = 0
            if stack.moreCount > 0 {
                let more = text("+\(stack.moreCount) more", color: Self.secondaryText)
                trailingWidth = ceil(more.size().width) + Self.padding
                draw(more, at: textY, x: bounds.width - trailingWidth, width: trailingWidth - Self.padding)
            }

            let rest = NSMutableAttributedString()
            rest.append(text(line.project + "  ", color: Self.primaryText))
            rest.append(text(line.source + "  ", color: Self.secondaryText))
            rest.append(text(line.message, color: Self.primaryText))
            let x = Self.padding + tagWidth + Self.padding
            draw(rest, at: textY, x: x, width: bounds.width - x - trailingWidth - Self.padding)
        }

        // MARK: Text helpers

        private func text(_ string: String, color: NSColor, font: NSFont = OverlayView.font) -> NSAttributedString {
            NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color])
        }

        /// Draws one row of text, cut with an ellipsis when it is wider than `width`.
        private func draw(_ string: NSAttributedString, at y: CGFloat, x: CGFloat, width: CGFloat) {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail
            let row = NSMutableAttributedString(attributedString: string)
            row.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: row.length))
            row.draw(
                with: NSRect(x: x, y: y, width: max(0, width), height: Self.lineHeight),
                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }

        private static func color(_ rgb: RGB) -> NSColor {
            NSColor(
                srgbRed: CGFloat(rgb.red) / 255, green: CGFloat(rgb.green) / 255, blue: CGFloat(rgb.blue) / 255,
                alpha: 1)
        }
    }
#endif
