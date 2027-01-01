import Core
import Observation

/// All tools, and which of them is open. It is kept when the panel closes.
@MainActor
@Observable
public final class ToolBox {
    /// nil shows the bench.
    public private(set) var open: Tool?
    /// The one that was open before, so the bench comes back from its place.
    private(set) var last = Tool.system
    public let system: SystemStore
    public let copies: CopyStore
    public let calls: CallStore
    public let prompter: PrompterStore
    public let chats: [Assistant: ChatStore]
    let weather: WeatherStore
    let markets: MarketStore
    let converter: ConvertStore
    let apps: LauncherStore
    public let agents: AgentStore
    public let notices: NoticeStore
    let limits: LimitStore
    let sound: SoundStore
    public let voice: Dictation
    /// Called when the panel may need another height.
    @ObservationIgnored public var onSize: (() -> Void)?
    /// A conversation was asked for and takes the keyboard. Not when the panel opens again by pointing at it.
    private(set) var wantsKeys = false
    @ObservationIgnored let settings: AppSettings
    @ObservationIgnored private var isInView = false

    public init(settings: AppSettings, system: SystemStore, copies: CopyStore, calls: CallStore, prompter: PrompterStore, chats: [ChatStore], weather: WeatherStore, markets: MarketStore, converter: ConvertStore, apps: LauncherStore, agents: AgentStore, notices: NoticeStore, limits: LimitStore, sound: SoundStore, voice: Dictation) {
        (self.settings, self.system, self.copies, self.calls, self.prompter) = (settings, system, copies, calls, prompter)
        (self.weather, self.markets, self.converter, self.apps, self.agents, self.notices) = (weather, markets, converter, apps, agents, notices)
        (self.limits, self.sound, self.voice) = (limits, sound, voice)
        self.chats = Dictionary(uniqueKeysWithValues: chats.map { ($0.assistant, $0) })
    }

    public func start() {
        if settings.keepsCopies { copies.setOn(true) }
        agents.start()
        notices.start()
        follow()
    }

    public func stop() {
        setInView(false)
        calls.stop()
        converter.stop()
        agents.stop()
        notices.stop()
        SoundStore.letGoNow()
    }

    /// True while the tools tab of an open panel shows.
    public func setInView(_ inView: Bool) {
        isInView = inView
        if !inView {
            prompter.pause()
            wantsKeys = false
        }
        follow()
    }

    func follow() {
        system.setInView(isInView && (open == nil || open == .system))
        calls.setInView(isInView && (open == nil || open == .calls))
        weather.setInView(isInView && (open == nil || open == .weather))
        markets.setInView(list: isInView && open == .markets, bench: isInView && open == nil)
        apps.setInView(isInView && open == .apps)
        agents.setInView(isInView && (open == nil || open == .agents), page: open == .agents)
        limits.setInView(isInView && (open == nil || open == .limits))
        sound.setInView(isInView && (open == nil || open == .sound))
        // The microphone is never open for something that nobody sees.
        if let target = voice.target, !isInView || open != target { voice.cancel() }
        for (assistant, chat) in chats { chat.setInView(isInView && open?.assistant == assistant) }
    }

    public func perform(_ command: ToolCommand) {
        switch command {
        case .show(let tool):
            if tool != .prompter { prompter.pause() }
            wantsKeys = tool?.assistant != nil
            if let open { last = open } else if let tool { last = tool }
            open = tool
            follow()
            onSize?()
        case .weather(let command): weather.perform(command)
        case .market(let command): markets.perform(command)
        case .convert(let command): converter.perform(command)
        case .apps(let command): apps.perform(command)
        case .agent(let command): agents.perform(command)
        case .notice(let command): notices.perform(command)
        case .refreshLimits: limits.refresh()
        case .sound(let command): sound.perform(command)
        case .openActivityMonitor: system.openActivityMonitor()
        case .copies(.keep(let isOn)):
            settings.keepsCopies = isOn
            copies.setOn(isOn)
        case .copies(let command): copies.perform(command)
        case .calls(let command): calls.perform(command)
        case .prompter(let command): prompter.perform(command)
        case .dictate(let tool): dictate(into: tool)
        case .endDictation: voice.finish()
        case .openMicrophoneSettings: voice.openSettings()
        case .chat(.ask(let assistant)):
            voice.cancel()
            chats[assistant]?.send(copy: copies.items.first?.text)
        case .chat(.stop(let assistant)): chats[assistant]?.stop()
        case .chat(.restart(let assistant)): chats[assistant]?.restart()
        case .chat(.copy(let assistant, let id)): if let text = chats[assistant]?.messages.first(where: { $0.id == id })?.text { copies.put(text) }
        case .chat(.help(let assistant)): chats[assistant]?.help()
        }
    }

    private func dictate(into tool: Tool) {
        guard voice.target != tool else { return voice.finish() }
        if let chat = tool.assistant.flatMap({ chats[$0] }) {
            voice.start(tool, read: { chat.draft }, write: { chat.draft = $0 })
        } else if tool == .prompter { voice.start(tool, read: { [prompter] in prompter.draft }, write: { [prompter] in prompter.draft = $0 }) }
    }
}
