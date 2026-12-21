import Foundation
import PinguCore

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif

// pingud: the pingu daemon. It reads the config once, then listens on the
// socket until SIGINT or SIGTERM. Platform output handlers (the macOS
// overlay, sounds) are added to `handlers` here.

signal(SIGPIPE, SIG_IGN)

let environment = ProcessInfo.processInfo.environment
let socket = PinguPaths.socket(environment: environment)

let configURL = PinguPaths.config(environment: environment)
let (config, configError) = PinguConfig.load(from: configURL)
if let configError {
    StandardError.write("pingud: \(configURL.path): \(configError); using defaults")
}

let handlers: [any OutputHandler] = [
    EventLogHandler(url: PinguPaths.eventLog(socket: socket))
]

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

dispatchMain()
