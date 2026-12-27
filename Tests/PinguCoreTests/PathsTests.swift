import Foundation
import PinguCore
import Testing

@Suite struct PathsTests {
    @Test func defaultsUnderHome() {
        let env = ["HOME": "/Users/me"]
        #expect(PinguPaths.socket(environment: env).path == "/Users/me/.local/state/pingu/pingud.sock")
        #expect(PinguPaths.config(environment: env).path == "/Users/me/.config/pingu/config.json")
    }

    @Test func honorsXDGVariables() {
        let env = ["HOME": "/Users/me", "XDG_STATE_HOME": "/state", "XDG_CONFIG_HOME": "/cfg"]
        #expect(PinguPaths.socket(environment: env).path == "/state/pingu/pingud.sock")
        #expect(PinguPaths.config(environment: env).path == "/cfg/pingu/config.json")
    }

    @Test func ignoresRelativeXDGValue() {
        let env = ["HOME": "/Users/me", "XDG_STATE_HOME": "relative"]
        #expect(PinguPaths.socket(environment: env).path == "/Users/me/.local/state/pingu/pingud.sock")
    }

    @Test func socketVariableOverridesPath() {
        let env = ["HOME": "/Users/me", "PINGU_SOCKET": "/tmp/p.sock"]
        #expect(PinguPaths.socket(environment: env).path == "/tmp/p.sock")
        #expect(PinguPaths.eventLog(socket: PinguPaths.socket(environment: env)).path == "/tmp/events.log")
        #expect(PinguPaths.pidFile(socket: PinguPaths.socket(environment: env)).path == "/tmp/pingud.pid")
    }
}
