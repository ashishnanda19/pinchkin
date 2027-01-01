import Core
import Foundation
import Observation

/// What is left of the plans for coding agents. Asks only while someone looks, and not more often than every few minutes.
@MainActor
@Observable
public final class LimitStore {
    struct Entry: Equatable {
        /// The last ones that could be read. They stay when a later try fails.
        var limits: [Limit] = []
        var asked: Date?
        var problem: LimitProblem?
        var isAsking = false
    }

    private(set) var entries: [CodingAgent: Entry] = [:]
    /// Those whose program is on this Mac.
    private(set) var agents: [CodingAgent] = []
    /// Counts presses of the button, so that its arrow can turn.
    private(set) var turns = 0
    var isAsking: Bool { entries.values.contains(where: \.isAsking) }

    @ObservationIgnored private let source: any LimitSource
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var watching: Task<Void, Never>?
    static let pause: TimeInterval = 300, shortest: TimeInterval = 10

    init(source: any LimitSource, now: @escaping () -> Date = { .now }) { (self.source, self.now) = (source, now) }
    public convenience init() { self.init(source: ProgramLimits()) }

    func setInView(_ inView: Bool) {
        guard inView != (watching != nil) else { return }
        watching?.cancel()
        watching = nil
        guard inView else { return }
        watching = Task { [weak self] in
            while !Task.isCancelled {
                self?.look(olderThan: Self.pause)
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    public func refresh() {
        turns += 1
        look(olderThan: Self.shortest)
    }

    private func look(olderThan age: TimeInterval) {
        let found = CodingAgent.allCases.filter(source.isInstalled)
        if found != agents { agents = found }
        for agent in found {
            let entry = entries[agent] ?? Entry()
            guard !entry.isAsking, entry.asked.map({ now().timeIntervalSince($0) >= age }) ?? true else { continue }
            ask(agent)
        }
    }

    /// Goes on when the panel closes, so that the answer is there the next time.
    private func ask(_ agent: CodingAgent) {
        entries[agent, default: Entry()].isAsking = true
        entries[agent]?.asked = now()
        Task { [source, weak self] in
            var entry = Entry()
            do { entry.limits = try await source.limits(of: agent) } catch { entry.problem = error as? LimitProblem ?? .unreadable }
            guard let self else { return }
            if entry.problem != nil { entry.limits = entries[agent]?.limits ?? [] }
            entry.asked = entries[agent]?.asked
            entries[agent] = entry
        }
    }
}
