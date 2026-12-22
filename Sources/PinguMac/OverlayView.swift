#if canImport(AppKit)
    import AppKit
    import PinguCore

    /// Draws the overlay's lines and turns a click into the clicked event.
    ///
    /// Stream mode draws a header and one row per event, oldest first, each
    /// dimmed by `OverlayLine.opacity(age:)`. One-line mode draws only the
    /// latest event with its tag and a "+N more" count. The theme picks the
    /// colors, which tags are inverted, and the CRT effects.
    @MainActor
    final class OverlayView: NSView {
        static let streamWidth: CGFloat = 760
        static let margin: CGFloat = 12
        static let padding: CGFloat = 10
        static let barHeight: CGFloat = 24
        static let fontSize: CGFloat = 12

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
        private let theme: OverlayTheme
        private let header: String
        private let onClick: @MainActor (Event) -> Void
        private let background: NSColor
        private let primaryText: NSColor
        private let secondaryText: NSColor

        init(
            mode: PinguConfig.OverlayMode, theme: OverlayTheme, header: String,
            onClick: @escaping @MainActor (Event) -> Void
        ) {
            self.mode = mode
            self.theme = theme
            background = Self.color(theme.background).withAlphaComponent(CGFloat(theme.backgroundOpacity))
            primaryText = Self.color(theme.primaryText)
            secondaryText = Self.color(theme.secondaryText)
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
            drawPanel(NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8))

            let width = bounds.width - 2 * Self.padding
            var y = Self.padding
            draw(text(header, color: secondaryText), at: y, x: Self.padding, width: width)
            let count = stack.events.count
            for (index, event) in stack.events.enumerated() {
                y += Self.lineHeight
                let opacity = OverlayLine.opacity(age: count - 1 - index)
                draw(streamRow(OverlayLine(event, theme: theme), opacity: opacity), at: y, x: Self.padding, width: width)
            }
        }

        private func streamRow(_ line: OverlayLine, opacity: Double) -> NSAttributedString {
            let alpha = CGFloat(opacity)
            let row = NSMutableAttributedString()
            row.append(text(line.time + "  ", color: secondaryText.withAlphaComponent(alpha)))
            let tagColor = Self.color(line.tag.color).withAlphaComponent(alpha)
            let label = theme.tagLabel(line.tag.text, kind: line.kind, mode: .stream)
            if theme.isInverted(line.kind, mode: .stream) {
                // The block covers only the label, not the padding after it.
                let block = NSMutableAttributedString(
                    attributedString: text(label, color: Self.color(theme.background), font: Self.boldFont, glow: false))
                block.addAttribute(.backgroundColor, value: tagColor, range: NSRange(location: 0, length: block.length))
                row.append(block)
            } else {
                row.append(text(label, color: tagColor, font: Self.boldFont))
            }
            let tagPadding = theme.tagColumnWidth(mode: .stream) - label.count
            row.append(text(String(repeating: " ", count: max(0, tagPadding) + 2), color: tagColor))
            row.append(
                text(
                    OverlayLine.fit(line.project, width: OverlayLine.projectWidth) + " ",
                    color: primaryText.withAlphaComponent(alpha)))
            row.append(
                text(
                    OverlayLine.fit(line.source, width: OverlayLine.sourceWidth) + " ",
                    color: secondaryText.withAlphaComponent(alpha)))
            row.append(text(line.message, color: primaryText.withAlphaComponent(alpha)))
            return row
        }

        // MARK: One-line mode

        private func drawBar() {
            drawPanel(NSBezierPath(rect: bounds))
            guard let latest = stack.latest else { return }
            let line = OverlayLine(latest, theme: theme)
            let tagColor = Self.color(line.tag.color)
            let textY = (bounds.height - Self.lineHeight) / 2 + 1.5

            let label = theme.tagLabel(line.tag.text, kind: line.kind, mode: .line)
            let tag: NSAttributedString
            if theme.isInverted(line.kind, mode: .line) {
                // The inverted tag: background-colored text on a block of the tag's color.
                tag = text(label, color: Self.color(theme.background), font: Self.boldFont, glow: false)
                tagColor.setFill()
                NSRect(x: Self.padding, y: 4, width: ceil(tag.size().width), height: bounds.height - 8).fill()
            } else {
                tag = text(label, color: tagColor, font: Self.boldFont)
            }
            let tagWidth = ceil(tag.size().width)
            draw(tag, at: textY, x: Self.padding, width: tagWidth)

            var trailingWidth: CGFloat = 0
            if stack.moreCount > 0 {
                let more = text("+\(stack.moreCount) more", color: secondaryText)
                trailingWidth = ceil(more.size().width) + Self.padding
                draw(more, at: textY, x: bounds.width - trailingWidth, width: trailingWidth - Self.padding)
            }

            let rest = NSMutableAttributedString()
            rest.append(text(line.project + "  ", color: primaryText))
            rest.append(text(line.source + "  ", color: secondaryText))
            rest.append(text(line.message, color: primaryText))
            let x = Self.padding + tagWidth + Self.padding
            draw(rest, at: textY, x: x, width: bounds.width - x - trailingWidth - Self.padding)
        }

        // MARK: Panel

        /// Fills `shape` with the theme's background, then draws the theme's
        /// scan lines, dark edges, and border on top. Text is drawn after, so
        /// the effects never cover it.
        private func drawPanel(_ shape: NSBezierPath) {
            background.setFill()
            shape.fill()
            NSGraphicsContext.saveGraphicsState()
            shape.addClip()
            if theme.scanLines {
                NSColor(white: 0, alpha: 0.28).setFill()
                var y: CGFloat = 0
                while y < bounds.height {
                    NSRect(x: 0, y: y, width: bounds.width, height: 1).fill()
                    y += 3
                }
            }
            if theme.darkEdges {
                drawDarkEdges()
            }
            NSGraphicsContext.restoreGraphicsState()
            if let border = theme.border {
                let outline = shape.copy() as! NSBezierPath
                outline.lineWidth = 1
                Self.color(border).withAlphaComponent(0.55).setStroke()
                outline.stroke()
            }
        }

        /// Shades a band along each edge from dark at the edge to clear inside.
        private func drawDarkEdges() {
            guard let shade = NSGradient(starting: NSColor(white: 0, alpha: 0.5), ending: .clear) else { return }
            let side = min(48, bounds.width / 6)
            let cap = min(18, bounds.height / 3)
            // Angles point from the dark edge toward the middle; the view is flipped.
            shade.draw(in: NSRect(x: 0, y: 0, width: side, height: bounds.height), angle: 0)
            shade.draw(in: NSRect(x: bounds.width - side, y: 0, width: side, height: bounds.height), angle: 180)
            shade.draw(in: NSRect(x: 0, y: 0, width: bounds.width, height: cap), angle: 90)
            shade.draw(in: NSRect(x: 0, y: bounds.height - cap, width: bounds.width, height: cap), angle: 270)
        }

        // MARK: Text helpers

        /// Text in `color`. When the theme glows, the text casts a soft
        /// shadow in its own color; `glow: false` turns that off for text on
        /// an inverted block.
        private func text(
            _ string: String, color: NSColor, font: NSFont = OverlayView.font, glow: Bool = true
        ) -> NSAttributedString {
            var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
            if glow && theme.glow {
                let shadow = NSShadow()
                shadow.shadowColor = color.withAlphaComponent(color.alphaComponent * 0.7)
                shadow.shadowBlurRadius = 4
                shadow.shadowOffset = .zero
                attributes[.shadow] = shadow
            }
            return NSAttributedString(string: string, attributes: attributes)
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
