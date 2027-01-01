import SwiftUI
import Testing
@testable import DesignSystem

@MainActor @Suite struct PanelPointerTests {
    private final class Box { var place: CGPoint?, told: [CGPoint?] = [] }

    private func area(_ rect: CGRect, _ box: Box) -> PanelPointer.Area {
        let area = PanelPointer.Area()
        (area.origin, area.visible, area.isShown) = (rect.origin, rect, true)
        area.report = { box.told.append($0) }
        return area
    }

    @Test func tellsWhereAndThatItLeft() {
        let box = Box(), pointer = PanelPointer { box.place }, area = area(CGRect(x: 10, y: 20, width: 50, height: 50), box)
        pointer.isOpen = true
        pointer.watch(area)
        pointer.look()
        #expect(box.told.isEmpty, "nothing to say before the pointer comes")
        box.place = CGPoint(x: 15, y: 30)
        pointer.look()
        pointer.look()
        #expect(box.told == [CGPoint(x: 5, y: 10)], "a resting pointer is told once")
        box.place = nil
        pointer.look()
        pointer.look()
        #expect(box.told == [CGPoint(x: 5, y: 10), nil])
    }

    /// A view that appears under a resting pointer, as the tools do after going back.
    @Test func noticesWhatComesUnderTheRestingPointer() {
        let box = Box(), pointer = PanelPointer { CGPoint(x: 5, y: 5) }, area = area(CGRect(x: 100, y: 0, width: 10, height: 10), box)
        pointer.isOpen = true
        pointer.watch(area)
        pointer.look()
        (area.origin, area.visible) = (.zero, CGRect(x: 0, y: 0, width: 10, height: 10))
        pointer.watch(area)
        pointer.look()
        #expect(box.told == [CGPoint(x: 5, y: 5)])
    }

    /// What is lit goes off with the panel, and a part that stays on the screen works again after the next opening.
    @Test func looksOnlyWhileOpen() {
        let box = Box(), pointer = PanelPointer { CGPoint(x: 5, y: 5) }, area = area(CGRect(x: 0, y: 0, width: 10, height: 10), box)
        pointer.watch(area)
        pointer.look()
        #expect(box.told.isEmpty && !pointer.isWatching)
        pointer.isOpen = true
        pointer.look()
        #expect(box.told.count == 1 && pointer.isWatching)
        pointer.isOpen = false
        #expect(box.told.last == .some(nil) && !pointer.isWatching)
        pointer.isOpen = true
        pointer.look()
        #expect(box.told.count == 3)
        pointer.isOpen = false
    }

    @Test func forgetsWhatIsGone() {
        let pointer = PanelPointer { .zero }
        var area: PanelPointer.Area? = self.area(.zero, Box())
        pointer.watch(area!)
        #expect(pointer.count == 1)
        area = nil
        #expect(pointer.count == 0)
    }
}
