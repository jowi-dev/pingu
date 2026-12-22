import Foundation
import PinguCore

#if os(macOS)
    import PinguMac
#endif

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif

// A daemon that closes the socket early must not kill the sender.
signal(SIGPIPE, SIG_IGN)

let arguments = Array(CommandLine.arguments.dropFirst())
let io = PinguCLI.IO.process

#if os(macOS)
    // `pingu install` and `pingu uninstall` manage the launchd agent.
    let launchctl: ([String]) -> Int32 = { launchctlArguments in
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = launchctlArguments
        // bootout of an agent that is not loaded prints an error that only means "nothing to do".
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        } catch {
            return 1
        }
    }
    let daemonPath = LaunchAgent.daemonPath(executable: CommandLine.arguments[0], environment: io.environment)
    if let status = LaunchAgentCommand.run(
        arguments, io: io, daemonPath: daemonPath, userID: getuid(), launchctl: launchctl)
    {
        exit(status)
    }
#endif

exit(PinguCLI.run(arguments, io: io))
