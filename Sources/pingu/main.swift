import Foundation
import PinguCore

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif

// A daemon that closes the socket early must not kill the sender.
signal(SIGPIPE, SIG_IGN)
exit(PinguCLI.run(Array(CommandLine.arguments.dropFirst()), io: .process))
