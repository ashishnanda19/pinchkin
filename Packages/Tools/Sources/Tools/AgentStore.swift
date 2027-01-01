import AppKit
import Core
import Observation

/// What the coding agents are waiting for, and which of them are connected.
@MainActor
@Observable
public final class AgentStore {
    /// The oldest first.
    private(set) var requests: [AgentRequest] = []
    private(set) var states: [CodingAgent: AgentLink.State] = [:]
    /// What Codex says about its entry. Only it knows.
    private(set) var trust = CodexTrust.unknown
    private(set) var isAskingCodex = false
    /// Why connecting failed.
    private(set) var problem: (agent: CodingAgent, text: String)?
    /// Answers given since the app was opened.
    private(set) var allowed = 0
    private(set) var denied = 0
    /// Called with true for every new request, and with false when none is left.
    @ObservationIgnored public var onWaiting: ((Bool) -> Void)?

    public var waiting: Int { requests.count }

    @ObservationIgnored private let link: AgentLink
    @ObservationIgnored private let server: AgentServer
    @ObservationIgnored private var listening: Task<Void, Never>?
    @ObservationIgnored private let askCodex: @Sendable () async -> CodexTrust
    @ObservationIgnored private let openCodex: @MainActor () -> Void
    @ObservationIgnored private var watching: Task<Void, Never>?
    @ObservationIgnored private var expiring: [UUID: Task<Void, Never>] = [:]
    /// After this time the agent asks in its own window. It is shorter than the agent's own patience.
    static let patience = Duration.seconds(120)
    /// A panel that opens under the pointer must not catch a click that was meant for something else.
    static let caution = Duration.milliseconds(700)

    public convenience init() {
        self.init(link: AgentLink(home: .homeDirectory, program: Bundle.main.executableURL ?? URL(filePath: CommandLine.arguments[0])), server: AgentServer())
    }

    init(link: AgentLink, server: AgentServer, askCodex: @escaping @Sendable () async -> CodexTrust = CodexTrust.ask, openCodex: @escaping @MainActor () -> Void = CodexTrust.openWindow) {
        (self.link, self.server, self.askCodex, self.openCodex) = (link, server, askCodex, openCodex)
    }

    /// Really connected: the agent is going to ask here.
    func isConnected(_ agent: CodingAgent) -> Bool { states[agent] == .on && (agent != .codex || trust == .given) }

    func start() {
        guard listening == nil else { return }
        look()
        server.start()
        listening = Task { [weak self, events = server.events] in
            for await event in events {
                switch event {
                case .asked(let request): self?.take(request)
                case .gone(let id): self?.drop(id)
                }
            }
        }
    }

    func stop() {
        listening?.cancel()
        listening = nil
        server.stop()
    }

    /// `page` is the tool itself, and not only its tile on the bench.
    func setInView(_ inView: Bool, page: Bool) {
        if inView { look() }
        watching?.cancel()
        isAskingCodex = false
        guard inView, states[.codex] == .on, page || trust != .given else { return }
        watching = Task { [weak self] in await self?.follow(whileOpen: page) }
    }

    /// Asks Codex once, and on the page again each time its settings change, until it trusts the entry.
    private func follow(whileOpen: Bool) async {
        var seen: Date?, isFirst = true
        while !Task.isCancelled, states[.codex] == .on {
            let changed = link.codexSettingsChanged()
            if isFirst || changed != seen {
                (seen, isFirst) = (changed, false)
                isAskingCodex = trust == .unknown
                let answer = await askCodex()
                guard !Task.isCancelled else { return }
                isAskingCodex = false
                if trust != answer { trust = answer }
            }
            guard whileOpen, trust != .given else { return }
            try? await Task.sleep(for: Self.glance)
        }
    }

    static let glance = Duration.seconds(1)

    private func look() { for agent in CodingAgent.allCases where states[agent] != link.state(agent) { states[agent] = link.state(agent) } }

    func take(_ request: AgentRequest) {
        requests.append(request)
        expiring[request.id] = Task { [weak self] in
            do { try await Task.sleep(for: Self.patience) } catch { return }
            self?.answer(request.id, .askThere)
        }
        onWaiting?(true)
    }

    private func drop(_ id: UUID) {
        expiring.removeValue(forKey: id)?.cancel()
        guard requests.contains(where: { $0.id == id }) else { return }
        requests.removeAll { $0.id == id }
        if requests.isEmpty { onWaiting?(false) }
    }

    private func answer(_ id: UUID, _ answer: AgentAnswer) {
        guard requests.contains(where: { $0.id == id }) else { return }
        server.answer(id, answer)
        if answer == .allow { allowed += 1 } else if answer == .deny { denied += 1 }
        drop(id)
    }

    func perform(_ command: AgentCommand) {
        switch command {
        case .answer(let id, let answer): self.answer(id, answer)
        case .connect(let agent): set(agent, on: true)
        case .disconnect(let agent): set(agent, on: false)
        case .openCodex: openCodex()
        }
    }

    private func set(_ agent: CodingAgent, on isOn: Bool) {
        do {
            try link.set(agent, on: isOn)
            problem = nil
        } catch {
            problem = (agent, error as? AgentLink.Failure == .unreadable ? "Its settings file cannot be read. Nothing was changed." : "Its settings file cannot be written.")
            Log.tools.error("the settings of \(agent.rawValue, privacy: .public) could not be changed")
        }
        look()
        // A new entry needs new trust.
        if agent == .codex {
            trust = .unknown
            setInView(true, page: true)
        }
    }
}
