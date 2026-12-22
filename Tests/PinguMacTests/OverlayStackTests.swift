import Foundation
import PinguCore
import PinguMac
import Testing

@Suite struct OverlayStackTests {
    let start = Date(timeIntervalSince1970: 1_000_000)

    func event(_ title: String) -> Event {
        Event(source: "s", event: .taskComplete, title: title)
    }

    @Test func emptyStackIsNotShowing() {
        let stack = OverlayStack()
        #expect(stack.events.isEmpty)
        #expect(stack.dismissDate == nil)
        #expect(stack.latest == nil)
    }

    @Test func dismissesFourSecondsAfterTheLastEvent() {
        var stack = OverlayStack()
        stack.append(event("a"), now: start)
        #expect(stack.dismissDate == start.addingTimeInterval(4))
        stack.append(event("b"), now: start.addingTimeInterval(3))
        #expect(stack.dismissDate == start.addingTimeInterval(7), "a new event restarts the timer")
        #expect(!stack.isExpired(now: start.addingTimeInterval(6.9)))
        #expect(stack.isExpired(now: start.addingTimeInterval(7)))
    }

    @Test func appendsInArrivalOrderWithNewestLast() {
        var stack = OverlayStack()
        stack.append(event("a"), now: start)
        stack.append(event("b"), now: start)
        #expect(stack.events.map(\.title) == ["a", "b"])
        #expect(stack.latest?.title == "b")
    }

    @Test func keepsOnlyTheNewestLinesButCountsEveryEvent() {
        var stack = OverlayStack(maxLines: 3)
        for title in ["a", "b", "c", "d", "e"] {
            stack.append(event(title), now: start)
        }
        #expect(stack.events.map(\.title) == ["c", "d", "e"])
        #expect(stack.moreCount == 4, "every event since the overlay opened, except the latest")
    }

    @Test func moreCountIsZeroForOneEvent() {
        var stack = OverlayStack()
        stack.append(event("a"), now: start)
        #expect(stack.moreCount == 0)
    }

    @Test func clearStartsOver() {
        var stack = OverlayStack()
        stack.append(event("a"), now: start)
        stack.append(event("b"), now: start)
        stack.clear()
        #expect(stack.events.isEmpty)
        #expect(stack.moreCount == 0)
        #expect(stack.dismissDate == nil)
    }
}
