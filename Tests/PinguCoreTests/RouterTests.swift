import Foundation
import PinguCore
import Testing

@Suite struct RouterTests {
    let t0 = Date(timeIntervalSince1970: 1_000_000)

    func event(
        _ kind: EventKind = .needsInput, source: String = "claude", project: String? = "pingu",
        tty: String? = "/dev/ttys001", cwd: String? = "/src/pingu"
    ) -> Event {
        Event(source: source, event: kind, title: "t", project: project, session: SessionInfo(tty: tty, cwd: cwd))
    }

    @Test func dropsDisabledKinds() {
        let router = RouterBox(config: PinguConfig(disabledKinds: [.sessionStart]))
        #expect(!router.admit(event(.sessionStart), now: t0))
        #expect(router.admit(event(.taskComplete), now: t0))
    }

    @Test func collapsesRepeatsInsideWindow() {
        let router = RouterBox(config: PinguConfig())
        #expect(router.admit(event(), now: t0))
        #expect(!router.admit(event(), now: t0.addingTimeInterval(1)))
        #expect(!router.admit(event(), now: t0.addingTimeInterval(2.9)))
    }

    @Test func deliversSameEventAfterWindow() {
        let router = RouterBox(config: PinguConfig())
        #expect(router.admit(event(), now: t0))
        #expect(router.admit(event(), now: t0.addingTimeInterval(3)))
    }

    @Test func droppedRepeatDoesNotExtendWindow() {
        let router = RouterBox(config: PinguConfig())
        #expect(router.admit(event(), now: t0))
        #expect(!router.admit(event(), now: t0.addingTimeInterval(2)))
        #expect(router.admit(event(), now: t0.addingTimeInterval(3.5)))
    }

    @Test func honorsConfiguredWindow() {
        let router = RouterBox(config: PinguConfig(repeatWindowSeconds: 10))
        #expect(router.admit(event(), now: t0))
        #expect(!router.admit(event(), now: t0.addingTimeInterval(9)))
    }

    @Test func differentKeysAreNotRepeats() {
        let router = RouterBox(config: PinguConfig())
        #expect(router.admit(event(), now: t0))
        #expect(router.admit(event(.taskComplete), now: t0))
        #expect(router.admit(event(source: "tskmstr"), now: t0))
        #expect(router.admit(event(project: "other"), now: t0))
        #expect(router.admit(event(tty: "/dev/ttys002"), now: t0))
    }

    @Test func usesCwdWhenThereIsNoTTY() {
        let router = RouterBox(config: PinguConfig())
        #expect(router.admit(event(tty: nil, cwd: "/a"), now: t0))
        #expect(!router.admit(event(tty: nil, cwd: "/a"), now: t0))
        #expect(router.admit(event(tty: nil, cwd: "/b"), now: t0))
    }

    @Test func titleAndBodyDoNotAffectRepeatKey() {
        let router = RouterBox(config: PinguConfig())
        var first = event()
        first.title = "Needs input"
        var second = event()
        second.title = "Permission needed"
        second.body = "Bash"
        #expect(router.admit(first, now: t0))
        #expect(!router.admit(second, now: t0.addingTimeInterval(0.1)))
    }
}

/// Holds a `Router` in a class so tests can call its mutating `admit` inside
/// `#expect`, which cannot take a mutating call on a local value.
final class RouterBox {
    private var router: Router
    init(config: PinguConfig) { router = Router(config: config) }
    func admit(_ event: Event, now: Date) -> Bool { router.admit(event, now: now) }
}
