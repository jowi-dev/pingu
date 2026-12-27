import CGtk
import CGtkLayerShell
import Foundation
import PinguCore
import PinguLinux
import PinguOverlay

/// The Linux overlay: the same log-tail panel or one-line bar as on macOS,
/// drawn with GTK 4 and gtk4-layer-shell.
///
/// gtk4-layer-shell puts each panel on the compositor's overlay layer, above
/// normal windows, and asks for no keyboard input, so the overlay never takes
/// focus. KDE Plasma, Sway, Hyprland, and other wlroots compositors support
/// it. GNOME does not, so `start` returns nil there and pingud falls back to
/// desktop notifications.
///
/// GTK runs on a thread of its own. `show` and `apply` may be called from any
/// thread; they hand their work to the GTK thread with `g_idle_add`.
/// Everything else in this class runs only on the GTK thread.
public final class LinuxOverlay: LinuxOverlayDisplay, @unchecked Sendable {
    static let streamWidth = 760.0
    static let margin = 12.0
    static let padding = 10.0
    static let barHeight = 24.0
    static let fontSize = 12.0

    private var mode: PinguConfig.OverlayMode
    private var theme: OverlayTheme
    private let header: String
    private var stack = OverlayStack()
    private var panels: [(window: UnsafeMutablePointer<GtkWindow>, area: UnsafeMutablePointer<GtkDrawingArea>)] = []
    private var dismissSource: guint = 0
    private var font: OpaquePointer?
    private var lineHeight = 18.0

    private init(mode: PinguConfig.OverlayMode, theme: OverlayTheme, eventLog: URL, home: String?) {
        self.mode = mode
        self.theme = theme
        var path = eventLog.path
        if let home, path.hasPrefix(home + "/") {
            path = "~" + path.dropFirst(home.count)
        }
        header = "$ tail -f " + path
    }

    /// Starts GTK on a new thread and returns the overlay, or nil when there
    /// is no display or the compositor does not support layer-shell.
    public static func start(
        mode: PinguConfig.OverlayMode, theme: OverlayTheme, eventLog: URL, environment: [String: String]
    ) -> LinuxOverlay? {
        let overlay = LinuxOverlay(mode: mode, theme: theme, eventLog: eventLog, home: environment["HOME"])
        let started = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var ok = false
        let thread = Thread {
            ok = gtk_init_check() != 0 && gtk_layer_is_supported() != 0
            if ok { overlay.setUp() }
            started.signal()
            guard ok else { return }
            g_main_loop_run(g_main_loop_new(nil, 0))
        }
        thread.name = "pingu-gtk"
        thread.start()
        started.wait()
        return ok ? overlay : nil
    }

    /// Shows `event` in the overlay. Safe to call from any thread.
    public func show(_ event: Event) {
        let message = Unmanaged.passRetained(Message(overlay: self, event: event)).toOpaque()
        g_idle_add(
            { pointer in
                let message = Unmanaged<Message>.fromOpaque(pointer!).takeRetainedValue()
                message.overlay.display(message.event)
                return 0  // G_SOURCE_REMOVE: run once.
            }, message)
    }

    /// Draws later events with `mode` and `theme`. An open overlay closes
    /// first, because its panels were built for the old mode. Safe to call
    /// from any thread.
    public func apply(mode: PinguConfig.OverlayMode, theme: OverlayTheme) {
        let style = Unmanaged.passRetained(Style(overlay: self, mode: mode, theme: theme)).toOpaque()
        g_idle_add(
            { pointer in
                let style = Unmanaged<Style>.fromOpaque(pointer!).takeRetainedValue()
                style.overlay.dismiss()
                style.overlay.mode = style.mode
                style.overlay.theme = style.theme
                return 0  // G_SOURCE_REMOVE: run once.
            }, style)
    }

    private final class Style {
        let overlay: LinuxOverlay
        let mode: PinguConfig.OverlayMode
        let theme: OverlayTheme
        init(overlay: LinuxOverlay, mode: PinguConfig.OverlayMode, theme: OverlayTheme) {
            self.overlay = overlay
            self.mode = mode
            self.theme = theme
        }
    }

    private final class Message {
        let overlay: LinuxOverlay
        let event: Event
        init(overlay: LinuxOverlay, event: Event) {
            self.overlay = overlay
            self.event = event
        }
    }

    // MARK: GTK thread

    /// Loads the font, measures its line height, and makes panel windows
    /// transparent, so only the drawn panel shows.
    private func setUp() {
        font = pango_font_description_from_string("JetBrains Mono,monospace")
        pango_font_description_set_absolute_size(font, Self.fontSize * Double(PANGO_SCALE))
        let surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, 1, 1)
        let cr = cairo_create(surface)
        let layout = pango_cairo_create_layout(cr)
        pango_layout_set_font_description(layout, font)
        pango_layout_set_text(layout, "Mg", -1)
        var height: Int32 = 0
        pango_layout_get_pixel_size(layout, nil, &height)
        lineHeight = Double(height) + 3
        unref(layout)
        cairo_destroy(cr)
        cairo_surface_destroy(surface)

        let css = gtk_css_provider_new()
        gtk_css_provider_load_from_string(css, "window.pingu { background: transparent; }")
        gtk_style_context_add_provider_for_display(
            gdk_display_get_default(), OpaquePointer(css), guint(GTK_STYLE_PROVIDER_PRIORITY_APPLICATION))
    }

    private func display(_ event: Event) {
        if stack.events.isEmpty {
            makePanels()
        }
        stack.append(event, now: Date())
        let height = Int32(preferredHeight.rounded(.up))
        for panel in panels {
            gtk_drawing_area_set_content_height(panel.area, height)
            gtk_widget_queue_draw(cast(panel.area))
            gtk_window_present(panel.window)
        }
        scheduleDismiss()
    }

    private func dismiss() {
        if dismissSource != 0 {
            g_source_remove(dismissSource)
            dismissSource = 0
        }
        for panel in panels {
            gtk_window_destroy(panel.window)
        }
        panels = []
        stack.clear()
    }

    private func scheduleDismiss() {
        if dismissSource != 0 {
            g_source_remove(dismissSource)
        }
        let delay = max(0, stack.dismissDate?.timeIntervalSinceNow ?? OverlayStack.dismissDelay)
        dismissSource = g_timeout_add(
            guint(delay * 1000),
            { pointer in
                let overlay = Unmanaged<LinuxOverlay>.fromOpaque(pointer!).takeUnretainedValue()
                overlay.dismissSource = 0
                overlay.dismiss()
                return 0  // G_SOURCE_REMOVE
            }, Unmanaged.passUnretained(self).toOpaque())
    }

    private var preferredHeight: Double {
        switch mode {
        case .stream: 2 * Self.padding + lineHeight * Double(1 + stack.events.count)
        case .line: Self.barHeight
        }
    }

    /// Makes one panel per monitor.
    private func makePanels() {
        let monitors = gdk_display_get_monitors(gdk_display_get_default())
        for index in 0..<g_list_model_get_n_items(monitors) {
            let monitor = OpaquePointer(g_list_model_get_item(monitors, index)!)
            var geometry = GdkRectangle()
            gdk_monitor_get_geometry(monitor, &geometry)

            let window: UnsafeMutablePointer<GtkWindow> = cast(gtk_window_new())
            gtk_widget_add_css_class(cast(window), "pingu")
            gtk_layer_init_for_window(window)
            gtk_layer_set_namespace(window, "pingu")
            gtk_layer_set_layer(window, GTK_LAYER_SHELL_LAYER_OVERLAY)
            gtk_layer_set_keyboard_mode(window, GTK_LAYER_SHELL_KEYBOARD_MODE_NONE)
            gtk_layer_set_monitor(window, monitor)

            let area: UnsafeMutablePointer<GtkDrawingArea> = cast(gtk_drawing_area_new())
            switch mode {
            case .stream:
                gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_TOP, 1)
                gtk_layer_set_margin(window, GTK_LAYER_SHELL_EDGE_TOP, Int32(Self.margin))
                let width = min(Self.streamWidth, Double(geometry.width) - 2 * Self.margin)
                gtk_drawing_area_set_content_width(area, Int32(width))
            case .line:
                gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_LEFT, 1)
                gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_RIGHT, 1)
                gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_BOTTOM, 1)
            }
            gtk_drawing_area_set_draw_func(
                area,
                { _, cr, width, height, pointer in
                    let overlay = Unmanaged<LinuxOverlay>.fromOpaque(pointer!).takeUnretainedValue()
                    overlay.draw(cr!, width: Double(width), height: Double(height))
                }, Unmanaged.passUnretained(self).toOpaque(), nil)

            // A click dismisses the overlay. Linux cannot focus the terminal.
            let click = gtk_gesture_click_new()
            let pressed: @convention(c) (OpaquePointer?, Int32, Double, Double, gpointer?) -> Void = {
                _, _, _, _, pointer in
                let overlay = Unmanaged<LinuxOverlay>.fromOpaque(pointer!).takeUnretainedValue()
                overlay.dismiss()
            }
            g_signal_connect_data(
                UnsafeMutableRawPointer(click), "pressed", unsafeBitCast(pressed, to: GCallback.self),
                Unmanaged.passUnretained(self).toOpaque(), nil, GConnectFlags(rawValue: 0))
            gtk_widget_add_controller(cast(area), click)

            gtk_window_set_child(window, cast(area))
            panels.append((window, area))
            unref(monitor)
        }
    }

    // MARK: Drawing

    private func draw(_ cr: OpaquePointer, width: Double, height: Double) {
        switch mode {
        case .stream:
            roundedRect(cr, width: width, height: height, radius: 8)
            drawPanel(cr, width: width, height: height)
            let textWidth = width - 2 * Self.padding
            var y = Self.padding
            drawMarkup(cr, OverlayMarkup.header(header, theme: theme), x: Self.padding, y: y, width: textWidth)
            let count = stack.events.count
            for (index, event) in stack.events.enumerated() {
                y += lineHeight
                let line = OverlayLine(event, theme: theme)
                let opacity = OverlayLine.opacity(age: count - 1 - index)
                drawMarkup(
                    cr, OverlayMarkup.streamRow(line, theme: theme, opacity: opacity),
                    x: Self.padding, y: y, width: textWidth)
            }
        case .line:
            cairo_rectangle(cr, 0, 0, width, height)
            drawPanel(cr, width: width, height: height)
            guard let latest = stack.latest else { return }
            let bar = OverlayMarkup.bar(OverlayLine(latest, theme: theme), theme: theme)
            let y = (height - lineHeight) / 2 + 1.5
            let tagWidth = drawMarkup(cr, bar.tag, x: Self.padding, y: y, width: width)
            var trailing = 0.0
            if stack.moreCount > 0 {
                let more = OverlayMarkup.more(stack.moreCount, theme: theme)
                trailing = measure(cr, more) + Self.padding
                drawMarkup(cr, more, x: width - trailing, y: y, width: trailing)
            }
            let x = Self.padding + tagWidth + Self.padding
            drawMarkup(cr, bar.rest, x: x, y: y, width: width - x - trailing - Self.padding)
        }
    }

    /// Fills the current path with the theme's background, adds scan lines
    /// and dark edges inside it when the theme asks, then strokes the border.
    private func drawPanel(_ cr: OpaquePointer, width: Double, height: Double) {
        let path = cairo_copy_path(cr)
        setColor(cr, theme.background, alpha: theme.backgroundOpacity)
        cairo_fill_preserve(cr)
        cairo_save(cr)
        cairo_clip(cr)
        if theme.scanLines {
            cairo_set_source_rgba(cr, 0, 0, 0, 0.28)
            var y = 0.0
            while y < height {
                cairo_rectangle(cr, 0, y, width, 1)
                y += 3
            }
            cairo_fill(cr)
        }
        if theme.darkEdges {
            let side = min(48, width / 6)
            let cap = min(18, height / 3)
            shade(cr, x0: 0, y0: 0, x1: side, y1: 0, rect: (0, 0, side, height))
            shade(cr, x0: width, y0: 0, x1: width - side, y1: 0, rect: (width - side, 0, side, height))
            shade(cr, x0: 0, y0: 0, x1: 0, y1: cap, rect: (0, 0, width, cap))
            shade(cr, x0: 0, y0: height, x1: 0, y1: height - cap, rect: (0, height - cap, width, cap))
        }
        cairo_restore(cr)
        if let border = theme.border {
            cairo_new_path(cr)
            cairo_append_path(cr, path)
            setColor(cr, border, alpha: 0.55)
            cairo_set_line_width(cr, 1)
            cairo_stroke(cr)
        }
        cairo_path_destroy(path)
        cairo_new_path(cr)
    }

    /// A gradient from half-transparent black at (x0, y0) to clear at (x1, y1).
    private func shade(
        _ cr: OpaquePointer, x0: Double, y0: Double, x1: Double, y1: Double,
        rect: (Double, Double, Double, Double)
    ) {
        let gradient = cairo_pattern_create_linear(x0, y0, x1, y1)
        cairo_pattern_add_color_stop_rgba(gradient, 0, 0, 0, 0, 0.5)
        cairo_pattern_add_color_stop_rgba(gradient, 1, 0, 0, 0, 0)
        cairo_set_source(cr, gradient)
        cairo_rectangle(cr, rect.0, rect.1, rect.2, rect.3)
        cairo_fill(cr)
        cairo_pattern_destroy(gradient)
    }

    /// Draws one line of markup at (x, y), cut off with "…" at `width`, and
    /// returns the width it used. With a glowing theme, it first draws soft
    /// copies around the text.
    @discardableResult
    private func drawMarkup(_ cr: OpaquePointer, _ markup: String, x: Double, y: Double, width: Double) -> Double {
        let layout = makeLayout(cr, markup)
        defer { unref(layout) }
        pango_layout_set_width(layout, Int32(max(0, width) * Double(PANGO_SCALE)))
        pango_layout_set_ellipsize(layout, PANGO_ELLIPSIZE_END)
        if theme.glow {
            cairo_push_group(cr)
            for (dx, dy) in [(-1.5, 0.0), (1.5, 0.0), (0.0, -1.5), (0.0, 1.5)] {
                cairo_move_to(cr, x + dx, y + dy)
                pango_cairo_show_layout(cr, layout)
            }
            cairo_pop_group_to_source(cr)
            cairo_paint_with_alpha(cr, 0.25)
        }
        cairo_move_to(cr, x, y)
        pango_cairo_show_layout(cr, layout)
        var used: Int32 = 0
        pango_layout_get_pixel_size(layout, &used, nil)
        return Double(used)
    }

    private func measure(_ cr: OpaquePointer, _ markup: String) -> Double {
        let layout = makeLayout(cr, markup)
        defer { unref(layout) }
        var width: Int32 = 0
        pango_layout_get_pixel_size(layout, &width, nil)
        return Double(width)
    }

    private func makeLayout(_ cr: OpaquePointer, _ markup: String) -> OpaquePointer? {
        let layout = pango_cairo_create_layout(cr)
        pango_layout_set_font_description(layout, font)
        pango_layout_set_single_paragraph_mode(layout, 1)
        pango_layout_set_markup(layout, markup, -1)
        return layout
    }

    private func roundedRect(_ cr: OpaquePointer, width: Double, height: Double, radius: Double) {
        cairo_new_sub_path(cr)
        cairo_arc(cr, width - radius, radius, radius, -Double.pi / 2, 0)
        cairo_arc(cr, width - radius, height - radius, radius, 0, Double.pi / 2)
        cairo_arc(cr, radius, height - radius, radius, Double.pi / 2, Double.pi)
        cairo_arc(cr, radius, radius, radius, Double.pi, 3 * Double.pi / 2)
        cairo_close_path(cr)
    }

    private func setColor(_ cr: OpaquePointer, _ color: RGB, alpha: Double) {
        cairo_set_source_rgba(
            cr, Double(color.red) / 255, Double(color.green) / 255, Double(color.blue) / 255, alpha)
    }
}

/// Converts between GTK's pointer types, which Swift imports as unrelated types.
private func cast<T>(_ pointer: UnsafeMutableRawPointer?) -> UnsafeMutablePointer<T> {
    pointer!.assumingMemoryBound(to: T.self)
}

private func cast<T, U>(_ pointer: UnsafeMutablePointer<U>?) -> UnsafeMutablePointer<T> {
    cast(UnsafeMutableRawPointer(pointer))
}

private func cast<T>(_ pointer: OpaquePointer?) -> UnsafeMutablePointer<T> {
    cast(UnsafeMutableRawPointer(pointer))
}

/// Releases a GObject that Swift imports as an opaque pointer.
private func unref(_ object: OpaquePointer?) {
    g_object_unref(UnsafeMutableRawPointer(object))
}
