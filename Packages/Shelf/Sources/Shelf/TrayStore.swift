import Core
import Foundation
import Observation

/// Which items of the shelf the tray on the desktop carries. They stay on the shelf too.
@MainActor
@Observable
public final class TrayStore {
    private(set) var ids: [UUID] = []
    private(set) var isExpanded = false
    /// Goes up when something lands, so that the pile can answer.
    private(set) var landings = 0
    @ObservationIgnored let shelf: ShelfStore

    public init(shelf: ShelfStore) { self.shelf = shelf }

    /// Those that are still there, in the order in which they came.
    var items: [ShelfItem] { ids.compactMap { id in shelf.items.first { $0.id == id } } }
    public var isEmpty: Bool { items.isEmpty }

    func perform(_ command: TrayCommand) {
        switch command {
        case .show(let new): add(new)
        case .remove(let id):
            ids.removeAll { $0 == id }
            if items.count < 2 { isExpanded = false }
        case .expand(let isOn): isExpanded = isOn && items.count > 1
        case .close: (ids, isExpanded) = ([], false)
        }
    }

    func add(_ new: [UUID]) {
        let fresh = new.filter { id in !ids.contains(id) && shelf.items.contains { $0.id == id } }
        guard !fresh.isEmpty else { return }
        ids = fresh + ids
        landings += 1
    }
}
