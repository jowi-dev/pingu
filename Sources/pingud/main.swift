import Foundation
import PinguCore

#if os(macOS)
    import PinguMac
#elseif os(Linux)
    import PinguLinux
    import PinguLinuxOverlay
#endif

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif

// pingud: the pingu daemon. It reads the config once, then listens on the
// socket until SIGINT or SIGTERM. On macOS it also shows the overlay and
// plays sounds, so it runs AppKit's event loop on the main thread. On Linux
// it shows the same overlay with GTK on a thread of its own, or desktop
// notifications when the compositor lacks layer-shell.

signal(SIGPIPE, SIG_IGN)

let environment = ProcessInfo.processInfo.environment
let socket = PinguPaths.socket(environment: environment)

let configURL = PinguPaths.config(environment: environment)
let (config, configError) = PinguConfig.load(from: configURL)
if let configError {
    StandardError.write("pingud: \(configURL.path): \(configError); using defaults")
}
for warning in config.warnings {
    StandardError.write("pingud: \(configURL.path): \(warning)")
}

let eventLog = PinguPaths.eventLog(socket: socket)
var handlers: [any OutputHandler] = [EventLogHandler(url: eventLog)]
#if os(macOS)
    handlers.append(MacAlertHandler(config: config, eventLog: eventLog))
#elseif os(Linux)
    // The overlay needs a Wayland compositor with layer-shell. Without one,
    // events go to desktop notifications instead.
    let overlay = LinuxOverlay.start(
        mode: config.overlayMode, theme: .named(config.overlayTheme), eventLog: eventLog, environment: environment)
    if overlay == nil {
        StandardError.write("pingud: no display with layer-shell support; using desktop notifications")
    }
    var show: (@Sendable (Event) -> Void)?
    if let overlay {
        show = { overlay.show($0) }
    }
    handlers.append(LinuxAlertHandler(config: config, environment: environment, overlay: show))
#endif
// Each forward gets its own handler, and so its own queue, so a slow forward
// delays only its own later events.
handlers += config.forwards.map { $0.makeHandler() }

let daemon = PinguDaemon(socket: socket, config: config, handlers: handlers)
let task = Task {
    do {
        try await daemon.run()
        exit(0)
    } catch {
        StandardError.write("pingud: \(error)")
        exit(1)
    }
}

// Cancel the daemon task on SIGINT or SIGTERM so it removes its socket.
var signalSources: [any DispatchSourceSignal] = []
for signalNumber in [SIGINT, SIGTERM] {
    signal(signalNumber, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: signalNumber, queue: .main)
    source.setEventHandler { task.cancel() }
    source.resume()
    signalSources.append(source)
}

#if os(macOS)
    MacApp.run()
#else
    dispatchMain()
#endif
