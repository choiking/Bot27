import AppKit

struct Message: Identifiable, Codable, Equatable {
    enum Role: String, Codable { case user, assistant }

    var id = UUID()
    var role: Role
    var content: String
    var isError: Bool? = nil
    var date = Date()
    var images: [String]? = nil
    var documents: [DocumentAttachment]? = nil
    /// Set when a task or routine sent this message; shown as a small label instead of a bubble.
    var job: String? = nil
    var jobID: UUID? = nil
    var jobIsRoutine: Bool? = nil
    /// Jobs this reply set up or removed, shown as cards under it.
    var jobNotes: [JobNote]? = nil
    /// Connections this reply asked for, shown as cards with a Connect button.
    var connectNotes: [ConnectNote]? = nil
    /// Notes this reply saved to or dropped from the bot's memory, shown as cards under it.
    var memoryNotes: [MemoryNote]? = nil
    /// A small label instead of a bubble, e.g. "Gmail connected".
    var notice: String? = nil
    var mailWatchID: UUID? = nil
    var isCheckIn: Bool { role == .assistant && notice == CheckInProgress.notice }
    var isSourceUpdate: Bool {
        role == .assistant && (notice == MailSettings.notice || notice == CalendarProgress.notice || isCheckIn)
    }
}

struct JobNote: Codable, Equatable {
    enum Change: String, Codable { case created, deleted, undone, failed }
    var jobID: UUID?
    var title: String
    var detail: String
    var isRoutine: Bool
    var change: Change
}

struct Bot: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var instructions: String
    var shape: Int
    var color: Int
    var messages: [Message] = []
    var updatedAt = Date()
    var unread = false
    var provider: String? = nil
    var model: String? = nil
    /// Empty or missing means use the model’s advertised default effort. Kept per provider.
    var gptReasoningEffort: String? = nil
    var claudeReasoningEffort: String? = nil
    var pinned: Bool? = nil
    /// IDs of the provider-specific service connections this bot may use.
    var connections: [String]? = nil
    /// Lets the bot see the screen and use the mouse and keyboard (Claude and GPT).
    var computerUse: Bool? = nil
    /// Lets the bot use the user's Chrome via Claude in Chrome (Claude and GPT).
    var browserUse: Bool? = nil
    var jobs: [BotJob]? = nil
    var proactivitySettings: ProactivitySettings? = nil
    var mailSettings: MailSettings? = nil
    var mailProgress: MailProgress? = nil
    var calendarProgress: CalendarProgress? = nil
    var checkInProgress: CheckInProgress? = nil

    var activeCalendarID: String? {
        let expected = modelChoice.provider == .gpt ? CodexConnectors.calendarID : CalendarReader.claudeID
        guard calendarProgress?.connectorID == expected, connections?.contains(expected) == true else { return nil }
        return expected
    }

    func monitors(_ source: Connector) -> Bool {
        if source.isGoogleCalendar { return activeCalendarID == source.id }
        return source.isGmail && mailSettings?.connectorID == source.id && connections?.contains(source.id) == true
    }


    /// Older bots stored these two preferences inside their Gmail configuration.
    var preferences: ProactivitySettings {
        get {
            proactivitySettings ?? ProactivitySettings(level: mailSettings?.level ?? .balanced,
                                                       frequency: mailSettings?.frequency ?? .auto)
        }
        set { proactivitySettings = newValue }
    }

    /// Project the shared preferences onto the Gmail plan without storing a second copy.
    var activeMailSettings: MailSettings? {
        guard var settings = mailSettings else { return nil }
        settings.frequency = preferences.frequency
        settings.proactivity = preferences.level
        return settings
    }

    /// Only an explicit connection action can start monitoring. Opening an old
    /// chat-only bot or saving unrelated profile edits must not expand its access.
    mutating func setConnection(_ connector: Connector, enabled: Bool) {
        guard connector.provider == modelChoice.provider, !enabled || connector.canEnable else { return }
        var ids = (connections ?? []).filter { $0 != connector.id }
        if enabled { ids.append(connector.id) }
        connections = ids.isEmpty ? nil : ids
        if connector.isGoogleCalendar {
            if !enabled { calendarProgress = nil }
            else if activeCalendarID == nil { calendarProgress = CalendarProgress(connectorID: connector.id) }
            return
        }
        guard connector.isGmail else { return }
        if !enabled {
            configureMail(nil)
        } else if mailSettings == nil, connector.mailReader != nil {
            configureMail(MailSettings(connectorID: connector.id, quickChecks: connector.canProbeGmail))
        }
    }

    var canWatchMail: Bool {
        guard let settings = mailSettings, settings.replies else { return false }
        return settings.watches.filter { mailProgress?.resolved.contains($0.key) != true }.count < 5
    }

    mutating func addMailWatch(_ text: String) -> UUID? {
        guard canWatchMail, var settings = mailSettings else { return nil }
        settings.watches.removeAll { mailProgress?.resolved.contains($0.key) == true }
        guard settings.add(text) else { return nil }
        configureMail(settings)
        return settings.watches.last?.id
    }

    mutating func removeMailWatch(_ id: UUID) {
        guard var settings = mailSettings else { return }
        settings.watches.removeAll { $0.id == id }
        configureMail(settings)
    }

    mutating func configureMail(_ settings: MailSettings?) {
        if proactivitySettings == nil, let old = mailSettings ?? settings, old.frequency != nil || old.proactivity != nil {
            proactivitySettings = ProactivitySettings(level: old.level, frequency: old.frequency ?? .auto)
        }
        guard var settings, connections?.contains(settings.connectorID) == true,
              settings.connectorID == (modelChoice.provider == .gpt ? CodexConnectors.gmailID : ClaudeGmail.connectorID) else {
            mailSettings = nil
            mailProgress = nil
            return
        }
        if mailProgress == nil || mailSettings?.connectorID != settings.connectorID { mailProgress = MailProgress() }
        settings.frequency = nil
        settings.proactivity = nil
        mailProgress?.retain(settings)
        mailSettings = settings
    }
    /// Older messages folded into a summary, which the bot sees instead of them.
    var summary: String? = nil
    /// The last message the summary covers.
    var summaryThrough: UUID? = nil
    /// When the dreaming pass last ran for this bot.
    var lastDream: Date? = nil

    /// Index just past the summarized messages; 0 when there's no summary (or it's for a cleared chat).
    private var summaryEnd: Int {
        guard summary != nil, let through = summaryThrough,
              let i = messages.firstIndex(where: { $0.id == through }) else { return 0 }
        return i + 1
    }

    var hasSummary: Bool { summaryEnd > 0 }

    /// The messages the summary doesn't cover; the bot sees these word for word.
    var recentMessages: [Message] { Array(messages[summaryEnd...]) }

    var jobList: [BotJob] {
        get { jobs ?? [] }
        set { jobs = newValue.isEmpty ? nil : newValue }
    }

    var isPinned: Bool { pinned == true }

    /// The effort for the selected provider.
    var reasoningEffort: String {
        get { (modelChoice.provider == .claude ? claudeReasoningEffort : gptReasoningEffort) ?? "" }
        set {
            let effort = newValue.isEmpty ? nil : newValue
            if modelChoice.provider == .claude { claudeReasoningEffort = effort } else { gptReasoningEffort = effort }
        }
    }

    var modelChoice: ModelChoice {
        get {
            guard let p = provider.flatMap(AppConfig.Provider.init(rawValue:)), let model else { return .defaultChoice }
            return ModelChoice(provider: p, id: model)
        }
        set {
            provider = newValue.provider.rawValue
            model = newValue.id
        }
    }

    var preview: String {
        guard let last = messages.last(where: {
            !$0.content.isEmpty || $0.images?.isEmpty == false || $0.documents?.isEmpty == false
                || $0.jobNotes?.isEmpty == false || $0.memoryNotes?.isEmpty == false
        }) else { return "No messages yet" }
        if last.content.isEmpty, let note = last.jobNotes?.first { return note.title }
        if last.content.isEmpty, let note = last.memoryNotes?.first { return note.text }
        if last.isError == true { return "Couldn't get a reply" }
        if last.content.isEmpty, let doc = last.documents?.first { return doc.name }
        if last.content.isEmpty { return "Photo" }
        let line = last.content.split(separator: "\n").first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
        return line.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "#", with: "")
            .replacingOccurrences(of: "`", with: "").trimmingCharacters(in: .whitespaces)
    }

    static let defaults: [Bot] = [
        Bot(name: "Assistant", instructions: "A sharp, friendly general assistant.", shape: 0, color: 0, pinned: true),
        Bot(name: "Writer", instructions: "Helps draft and polish emails, posts and docs. Reply in the user's language.", shape: 1, color: 1),
        Bot(name: "Coder", instructions: "A senior software engineer. Give working code with brief explanations.", shape: 2, color: 2),
        Bot(name: "Coach", instructions: "A practical, evidence-based health and fitness coach.", shape: 3, color: 3),
    ]
}

struct EditorRequest: Identifiable {
    let id = UUID()
    var bot: Bot
    var isNew: Bool
    var tab: BotEditor.Tab = .tasks
    var originalJobs = Set<UUID>()

    func mergedJobs(_ live: [BotJob]) -> [BotJob] {
        let draft = bot.jobList
        let edited = draft.compactMap { job -> BotJob? in
            let current = live.first { $0.id == job.id }
            if current == nil && originalJobs.contains(job.id) { return nil }
            return job.mergingRun(from: current)
        }
        let known = originalJobs.union(draft.map(\.id))
        return edited + live.filter { !known.contains($0.id) }
    }
}

@MainActor
final class ChatStore: ObservableObject {
    @Published var bots: [Bot] = [] {
        didSet { Notifier.shared.badge(bots.filter(\.unread).count) }
    }
    @Published var selectedID: UUID? {
        didSet { if oldValue != selectedID { resetAttachments() } }
    }
    @Published var draft = ""
    @Published var pendingImages: [String] = []
    @Published var pendingDocuments: [DocumentAttachment] = []
    @Published private(set) var pendingAttachmentCount = 0
    @Published var attachmentErrors: [String] = []
    private var attachmentSession = UUID()
    @Published var editor: EditorRequest?
    @Published private(set) var streaming: Set<UUID> = []
    /// What a streaming bot is doing right now, e.g. "Gmail · search threads".
    @Published private(set) var activity: [UUID: String] = [:]
    /// Bots controlling the computer right now; they get the stop bar.
    @Published private(set) var computerActive: Set<UUID> = []
    @Published private(set) var browserActive: Set<UUID> = []
    /// Long messages the user folded or unfolded, relative to the default (yours folded, replies open).
    @Published var toggledFolds: Set<UUID> = []
    /// Runs that may use the computer; the relay only accepts actions while there are some.
    private var computerRuns: Set<UUID> = [] {
        didSet { ComputerRelay.shared.active = !computerRuns.isEmpty }
    }
    @Published private(set) var connectors: [Connector] = []
    private var codexConnectorRefresh: Task<Void, Never>?

    private var tasks: [UUID: Task<Void, Never>] = [:]
    /// Jobs started while their bot was busy; they run once it's free.
    @Published private var queuedJobs: [(bot: UUID, job: UUID)] = []
    /// Bots whose older messages are being folded into their summary.
    private var compacting: Set<UUID> = []
    /// Bots whose dreaming pass is running.
    private var dreaming: Set<UUID> = []
    private var scheduler: Timer?
    private var checkingIn: UUID?
    private var lastCheckInBot: UUID?
    private var checkInTask: Task<Void, Never>?
    private var checkInTimeout: Task<Void, Never>?
    private var calendarTask: Task<Void, Never>?
    private var checkingCalendar: UUID?
    private var lastCalendarBot: UUID?
    private var checkingMail: UUID?
    private var mailTask: Task<Void, Never>?
    private var mailTimeout: Task<Void, Never>?
    private var mailRun: UUID?
    private var lastMailBot: UUID?
    private let fileURL: URL
    private static let saveQueue = DispatchQueue(label: "Bot27.save", qos: .utility)
    /// Per bot, a fingerprint of the messages last written to daily notes.
    private var archivedFingerprints: [UUID: Int] = [:]

    init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Bot27", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("bots.json")
        AppConfig.migrate()
        load()
        if bots.isEmpty { bots = Bot.defaults }
        // Older bots and removed providers move to the Settings default, keeping their history.
        let needsProviderMigration = bots.contains { AppConfig.Provider(rawValue: $0.provider ?? "") == nil }
        for i in bots.indices where AppConfig.Provider(rawValue: bots[i].provider ?? "") == nil {
            bots[i].modelChoice = .defaultChoice
        }
        // One-time jobs used to count as tasks; anything with a time is a routine now.
        for i in bots.indices {
            let jobs = bots[i].jobList
            for m in bots[i].messages.indices {
                if bots[i].messages[m].jobID == nil, let title = bots[i].messages[m].job,
                   let job = jobs.first(where: { $0.title == title }) {
                    bots[i].messages[m].jobIsRoutine = job.isRoutine
                }
                bots[i].messages[m].jobNotes = bots[i].messages[m].jobNotes?.map { note in
                    var note = note
                    if let job = jobs.first(where: { $0.id == note.jobID }) { note.isRoutine = job.isRoutine }
                    return note
                }
            }
            bots[i].restoreTaskReports()
            bots[i].migrateCheckIns()
        }
        for bot in bots { MemoryStore.setUp(bot) }
        archiveDailyNotes()
        // The main bot starts pinned, once; after that pinning is the user's call.
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: "pinnedMainBot") {
            if let i = bots.firstIndex(where: { $0.name == Bot.defaults[0].name }) { bots[i].pinned = true }
            defaults.set(true, forKey: "pinnedMainBot")
        }
        selectedID = sortedBots.first?.id
        if needsProviderMigration { save() }
        if let data = defaults.data(forKey: "connectorCatalog"),
           let cached = try? JSONDecoder().decode([Connector].self, from: data) {
            connectors = cached.filter { $0.provider == .claude }
        }
        refreshConnectors()
        ModelCatalog.shared.refreshIfNeeded(force: true)
        ComputerRelay.shared.start()
        Notifier.shared.open = { [weak self] id in self?.select(id) }
        Notifier.shared.isShowing = { [weak self] id in NSApp.isActive && self?.selectedID == id }
        Notifier.shared.setUp()
        // Saves are written in the background; finish them before quitting.
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                               object: nil, queue: nil) { _ in ChatStore.flushSaves() }
        // Asking is what puts Bot27 in System Settings' permission lists.
        if bots.contains(where: { $0.computerUse == true }), !ComputerPermissions.granted {
            ComputerPermissions.request()
        }
        scheduler = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.runDueJobs() }
        }
        Task {
            try? await Task.sleep(for: .seconds(3))
            runDueJobs()
        }
    }

    func refreshConnectors() {
        codexConnectorRefresh?.cancel()
        connectors.removeAll { $0.provider == .gpt }
        connectors.append(CodexConnectors.gmail(status: "checking"))
        connectors.append(CodexConnectors.calendar(status: "checking"))
        codexConnectorRefresh = Task {
            let apps = await CodexConnectors.discover(custom: AppConfig.current.codexPath)
            guard !Task.isCancelled else { return }
            connectors.removeAll { $0.provider == .gpt }
            connectors.append(contentsOf: apps)
        }
        Task {
            // Connectors can still be "pending" when the CLI starts; retry, then keep the
            // last known tools for any that haven't finished connecting.
            var found: [Connector] = []
            for attempt in 0..<4 {
                if attempt > 0 { try? await Task.sleep(for: .seconds(3)) }
                found = await ClaudeCLI.discoverConnectors(custom: AppConfig.current.claudePath)
                if !found.contains(where: { $0.status == "pending" }) { break }
            }
            guard !found.isEmpty else { return }
            let previous = connectors
            found = found.map { c in
                guard c.status == "pending", let old = previous.first(where: { $0.id == c.id }), !old.tools.isEmpty
                else { return c }
                return old
            }
            connectors = found + connectors.filter { $0.provider == .gpt }
            if let data = try? JSONEncoder().encode(found) {
                UserDefaults.standard.set(data, forKey: "connectorCatalog")
            }
        }
    }

    func connectorCatalog(for provider: AppConfig.Provider) -> [Connector] {
        connectors.filter { $0.provider == provider }
    }

    /// Sidebar order: pinned bots first, each group most recent first.
    var sortedBots: [Bot] { bots.filter(\.isPinned) + bots.filter { !$0.isPinned } }

    var selectedBot: Bot? { bots.first { $0.id == selectedID } }
    var isStreaming: Bool { selectedID.map { streaming.contains($0) } ?? false }

    // MARK: - Bots

    func select(_ id: UUID) {
        selectedID = id
        Notifier.shared.seen(bot: id)
        // The selection itself isn't persisted; only clearing an unread dot needs a save.
        guard bots.first(where: { $0.id == id })?.unread == true else { return }
        mutate(id) { $0.unread = false }
        save()
    }

    func newBot() {
        let used = Set(bots.map { $0.color })
        let color = Theme.avatarColors.indices.first { !used.contains($0) } ?? Int.random(in: 0..<Theme.avatarColors.count)
        var bot = Bot(name: "", instructions: "", shape: Int.random(in: 0..<Theme.avatarShapes), color: color)
        bot.modelChoice = .defaultChoice
        bot.gptReasoningEffort = AppConfig.current.gptReasoningEffort
        bot.claudeReasoningEffort = AppConfig.current.claudeReasoningEffort
        editor = EditorRequest(bot: bot, isNew: true, tab: .settings)
    }

    func edit(_ id: UUID, tab: BotEditor.Tab = .tasks) {
        guard let bot = bots.first(where: { $0.id == id }) else { return }
        editor = EditorRequest(bot: bot, isNew: false, tab: tab, originalJobs: Set(bot.jobList.map(\.id)))
    }

    func commit(_ request: EditorRequest) {
        var request = request
        request.bot.configureMail(request.bot.mailSettings)
        if request.bot.activeCalendarID == nil { request.bot.calendarProgress = nil }
        if request.isNew {
            if request.bot.preferences.automaticCheckIns == nil { request.bot.checkInsEnabled = false }
            MemoryStore.setUp(request.bot)
            bots.insert(request.bot, at: 0)
            select(request.bot.id)
        } else {
            cancelCheckIn(request.bot.id)
            if let current = bots.first(where: { $0.id == request.bot.id }) {
                if current.activeMailSettings != request.bot.activeMailSettings || current.modelChoice != request.bot.modelChoice
                    || current.preferences.tracksTasks != request.bot.preferences.tracksTasks {
                    cancelMail(request.bot.id)
                }
                if current.activeCalendarID != request.bot.activeCalendarID || current.preferences != request.bot.preferences {
                    cancelCalendar(request.bot.id)
                }
            }
            mutate(request.bot.id) {
                $0.name = request.bot.name
                $0.instructions = request.bot.instructions
                $0.shape = request.bot.shape
                $0.color = request.bot.color
                $0.modelChoice = request.bot.modelChoice
                $0.gptReasoningEffort = request.bot.gptReasoningEffort
                $0.claudeReasoningEffort = request.bot.claudeReasoningEffort
                // A reminder may have arrived while the editor was open.
                if $0.calendarProgress?.connectorID != request.bot.activeCalendarID {
                    $0.calendarProgress = request.bot.calendarProgress
                } else if $0.preferences != request.bot.preferences {
                    $0.calendarProgress?.lastCheck = nil
                }
                $0.connections = request.bot.connections
                let wasFast = $0.activeMailSettings?.fast
                $0.preferences = request.bot.preferences
                $0.configureMail(request.bot.mailSettings)
                if wasFast != $0.activeMailSettings?.fast {
                    $0.mailProgress?.probeIDs = nil
                    $0.mailProgress?.lastProbe = nil
                    $0.mailProgress?.retryProbe = nil
                    $0.mailProgress?.digestThrough = nil
                }
                $0.computerUse = request.bot.computerUse
                $0.browserUse = request.bot.browserUse
                // A job may have run while the editor was open; keep that run.
                let live = $0.jobList
                $0.jobList = request.mergedJobs(live)
            }
        }
        save()
    }

    func togglePin(_ id: UUID) {
        mutate(id) { $0.pinned = !$0.isPinned }
        save()
    }

    // MARK: - Tasks & routines

    func isQueued(bot: UUID, job: UUID) -> Bool {
        queuedJobs.contains { $0.bot == bot && $0.job == job }
    }

    /// Runs a job now: posts its prompt into the bot's chat and replies to it.
    func runJob(bot botID: UUID, job jobID: UUID) {
        guard let bot = bots.first(where: { $0.id == botID }),
              let job = bot.jobList.first(where: { $0.id == jobID }), job.canRun else { return }
        if streaming.contains(botID) {
            if !isQueued(bot: botID, job: jobID) { queuedJobs.append((botID, jobID)) }
            return
        }
        mutate(botID) { bot in
            guard let i = bot.jobList.firstIndex(where: { $0.id == jobID }) else { return }
            let current = bot.jobList[i]
            let start = Message(role: .user, content: current.runPrompt, job: current.title, jobID: current.id,
                                jobIsRoutine: current.isRoutine)
            bot.jobList[i].lastRun = start.date
            bot.messages.append(start)
        }
        // Scheduled routines stay isolated from chat history; ▶ task runs can see the conversation.
        respond(in: botID, isolated: job.isRoutine)
    }

    /// Runs the dreaming pass for a bot in the background: lasting notes from its recent daily notes go
    /// into MEMORY.md.
    func dream(_ id: UUID) {
        guard !dreaming.contains(id), let bot = bots.first(where: { $0.id == id }) else { return }
        let started = Date()
        guard let notes = Dreaming.input(for: id, since: bot.lastDream, now: started) else {
            mutate(id) { $0.lastDream = started }
            save()
            return
        }
        var config = AppConfig.current.with(Compaction.model(for: bot.modelChoice))
        config.gptReasoningEffort = bot.gptReasoningEffort
        config.claudeReasoningEffort = bot.claudeReasoningEffort
        config.systemPrompt = Dreaming.instructions(bot: id)
        let input = [Message(role: .user, content: "Recent daily notes:\n\n" + notes)]
        dreaming.insert(id)
        Task { [weak self] in
            let text = await Self.complete(config, input)
            self?.finishDream(id, text: text, at: started)
        }
    }

    private func finishDream(_ id: UUID, text: String?, at date: Date) {
        dreaming.remove(id)
        guard bots.contains(where: { $0.id == id }) else { return }
        // A failed pass waits for the next night rather than retrying every tick.
        mutate(id) { $0.lastDream = date }
        save()
        guard let text else { return }
        for block in MemorySpec.blocks(in: text) {
            guard let spec = block.spec else { continue }
            if let note = spec.saved {
                MemoryStore.add(note, for: id)
            } else if spec.action == "forget", let note = spec.text {
                MemoryStore.remove(note, for: id)
            }
        }
    }

    /// A whole reply to a one-off prompt, or nil if it failed.
    private static func complete(_ config: AppConfig, _ input: [Message]) async -> String? {
        var text = ""
        do {
            let replies: AsyncThrowingStream<String, Error>
            switch config.provider {
            case .claude: replies = ClaudeCLI(config: config).stream(input)
            case .gpt: replies = CodexCLI(config: config).stream(input)
            }
            for try await delta in replies { text += delta }
        } catch {
            return nil
        }
        return text
    }

    /// Turns ```bot27-job, ```bot27-connect and ```bot27-memory blocks in the bot's latest reply into
    /// jobs, connection requests and memory notes, and replaces them with cards. A ```bot27-recall block
    /// posts the matching notes back; returns true when the bot should answer again with them.
    @discardableResult
    private func applyActionBlocks(in botID: UUID) -> Bool {
        guard let bot = bots.first(where: { $0.id == botID }), let i = bot.messages.indices.last,
              bot.messages[i].role == .assistant else { return false }
        let source = bot.messages[..<i].last { $0.role == .user && $0.notice != RecallSpec.notice }
        var body = bot.messages[i].content
        let changes = TaskChange.extract(from: &body)
        let watch = bot.mailSettings?.replies == true ? MailSettings.watch(in: body,
            source: source?.notice == nil && source?.job == nil ? source?.content : nil)
            : (cleaned: body, quote: nil)
        let content = watch.cleaned
        let blocks = JobSpec.blocks(in: content)
        let connects = ConnectSpec.blocks(in: content)
        let memories = MemorySpec.blocks(in: content)
        let recalls = RecallSpec.blocks(in: content)
        guard content != bot.messages[i].content || !blocks.isEmpty || !connects.isEmpty || !memories.isEmpty || !recalls.isEmpty else { return false }

        // Routines run in sessions of their own and don't save notes. Search results aren't the user asking.
        let isRoutine = bot.messages[..<i].last(where: { $0.role == .user && $0.notice != RecallSpec.notice })?.job != nil
        // At most two searches in a row; then the bot has to answer.
        let searches = bot.messages[..<i].reversed()
            .prefix { $0.notice == RecallSpec.notice || $0.role == .assistant }
            .filter { $0.notice == RecallSpec.notice }.count
        let results = searches < 2 ? recalls.compactMap(\.spec).map { $0.results(for: botID) } : []
        var memoryNotes: [MemoryNote] = []
        for block in memories where !isRoutine {
            guard let spec = block.spec else { continue }
            if let text = spec.saved {
                if MemoryStore.add(text, for: botID, spec.target) {
                    memoryNotes.append(MemoryNote(text: text, change: .saved, file: spec.target))
                }
            } else if spec.action == "forget", let text = spec.text,
                      // The note may be in another file than the block says.
                      let file = ([spec.target] + MemoryFile.allCases.filter { $0 != spec.target })
                          .first(where: { MemoryStore.remove(text, for: botID, $0) }) {
                memoryNotes.append(MemoryNote(text: text, change: .forgotten, file: file))
            }
        }

        var connections = bot.connections ?? []
        var computerUse = bot.computerUse == true
        var browserUse = bot.browserUse == true
        var connectNotes: [ConnectNote] = []
        for block in connects {
            guard let spec = block.spec else { continue }
            let connector = connectorCatalog(for: bot.modelChoice.provider).first { $0.find(spec.connector) }
            if spec.connector.caseInsensitiveCompare(Connector.browserID) == .orderedSame {
                if spec.action == "disconnect" {
                    if browserUse {
                        browserUse = false
                        connectNotes.append(ConnectNote(connectorID: Connector.browserID, name: "Browser use", state: .disconnected))
                    }
                } else if !(browserUse && bot.modelChoice.provider.canUseComputer) {
                    connectNotes.append(ConnectNote(connectorID: Connector.browserID, name: "Browser use", state: .requested))
                }
            } else if spec.connector.caseInsensitiveCompare(Connector.computerID) == .orderedSame {
                if spec.action == "disconnect" {
                    if computerUse {
                        computerUse = false
                        connectNotes.append(ConnectNote(connectorID: Connector.computerID, name: "Computer use", state: .disconnected))
                    }
                } else if !(computerUse && bot.modelChoice.provider.canUseComputer) {
                    connectNotes.append(ConnectNote(connectorID: Connector.computerID, name: "Computer use", state: .requested))
                }
            } else if spec.action == "disconnect" {
                guard let connector, connections.contains(connector.id) else { continue }
                connections.removeAll { $0 == connector.id }
                connectNotes.append(ConnectNote(connectorID: connector.id, name: connector.name, state: .disconnected))
            } else if let connector, connector.isConnected {
                let usable = bot.modelChoice.provider == connector.provider && connections.contains(connector.id)
                if !usable {
                    connectNotes.append(ConnectNote(connectorID: connector.id, name: connector.name, state: .requested))
                }
            } else {
                connectNotes.append(ConnectNote(connectorID: connector?.id, name: connector?.name ?? spec.connector,
                                                state: .unavailable))
            }
        }

        var jobs = bot.jobList
        var notes: [JobNote] = []
        for block in blocks {
            guard let spec = block.spec else {
                notes.append(JobNote(title: "Couldn't set this up", detail: "The bot's request was malformed.",
                                     isRoutine: true, change: .failed))
                continue
            }
            if spec.action == "delete", let id = spec.id.flatMap(UUID.init(uuidString:)),
               let j = jobs.firstIndex(where: { $0.id == id }) {
                let job = jobs.remove(at: j)
                notes.append(JobNote(jobID: nil, title: job.title, detail: job.scheduleText,
                                     isRoutine: job.isRoutine, change: .deleted))
            } else if let job = spec.makeJob() {
                jobs.append(job)
                notes.append(JobNote(jobID: job.id, title: job.title, detail: job.scheduleText,
                                     isRoutine: job.isRoutine, change: .created))
            } else {
                notes.append(JobNote(title: spec.title ?? "Couldn't set this up",
                                     detail: "Missing or invalid schedule.", isRoutine: true, change: .failed))
            }
        }

        var cleaned = content
        let ranges = (blocks.map(\.range) + connects.map(\.range) + memories.map(\.range) + recalls.map(\.range))
            .sorted { $0.lowerBound > $1.lowerBound }
        for range in ranges { cleaned.removeSubrange(range) }
        cleaned = cleaned.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        mutate(botID) {
            $0.jobList = jobs
            if results.isEmpty, let source, !changes.isEmpty, bot.messages[i].isError != true {
                notes += $0.trackConversation(changes, source: source)
            }
            $0.messages[i].content = cleaned
            $0.messages[i].jobNotes = notes.isEmpty ? nil : notes
            $0.messages[i].connectNotes = connectNotes.isEmpty ? nil : connectNotes
            $0.messages[i].memoryNotes = memoryNotes.isEmpty ? nil : memoryNotes
            $0.connections = connections.isEmpty ? nil : connections
            $0.configureMail($0.mailSettings)
            if $0.activeCalendarID == nil { $0.calendarProgress = nil }
            if results.isEmpty, let quote = watch.quote, let watchID = $0.addMailWatch(quote) {
                $0.messages[i].mailWatchID = watchID
                if cleaned.isEmpty { $0.messages[i].content = "Watching for a Gmail reply." }
            }
            $0.computerUse = computerUse ? true : nil
            $0.browserUse = browserUse ? true : nil
            guard !results.isEmpty else { return }
            // A reply that only asked to search leaves nothing to show.
            if cleaned.isEmpty && notes.isEmpty && connectNotes.isEmpty && memoryNotes.isEmpty { $0.messages.remove(at: i) }
            $0.messages.append(Message(role: .user,
                                       content: results.joined(separator: "\n\n")
                                           + "\n\n(These are search results from Bot27, not a message from the user. Now answer the user's last message.)",
                                       notice: RecallSpec.notice))
        }
        if let settings = bot.mailSettings, !connections.contains(settings.connectorID) { cancelMail(botID) }
        if let state = bot.calendarProgress, !connections.contains(state.connectorID) { cancelCalendar(botID) }
        return !results.isEmpty
    }

    /// The user approved a connection a bot asked for: enable it and let the bot carry on.
    func connect(bot botID: UUID, message messageID: UUID, connector connectorID: String) {
        guard !streaming.contains(botID) else { return }
        if connectorID == Connector.browserID {
            mutate(botID) { bot in
                bot.browserUse = true
                if !bot.modelChoice.provider.canUseComputer {
                    bot.modelChoice = ModelChoice(provider: .claude, id: AppConfig.current.claudeModel)
                }
                setConnectState(&bot, messageID, connectorID, .connected)
                bot.messages.append(Message(role: .user,
                                            content: "I turned on browser use for you. Please continue with my earlier request.",
                                            notice: "Browser use on"))
            }
            respond(in: botID)
            return
        }
        if connectorID == Connector.computerID {
            ComputerPermissions.request()
            mutate(botID) { bot in
                bot.computerUse = true
                if !bot.modelChoice.provider.canUseComputer {
                    bot.modelChoice = ModelChoice(provider: .claude, id: AppConfig.current.claudeModel)
                }
                setConnectState(&bot, messageID, connectorID, .connected)
                bot.messages.append(Message(role: .user,
                                            content: "I turned on computer use for you. Please continue with my earlier request.",
                                            notice: "Computer use on"))
            }
            respond(in: botID)
            return
        }
        guard let selected = bots.first(where: { $0.id == botID }),
              let connector = connectorCatalog(for: selected.modelChoice.provider).first(where: { $0.id == connectorID }),
              connector.canEnable else { return }
        mutate(botID) { bot in
            bot.setConnection(connector, enabled: true)
            // A previously unavailable request may have no ID, or an ID from the old provider.
            if let m = bot.messages.firstIndex(where: { $0.id == messageID }) {
                bot.messages[m].connectNotes = bot.messages[m].connectNotes?.map { note in
                    var note = note
                    if connector.find(note.name), note.state == .requested || note.state == .unavailable {
                        note.connectorID = connectorID
                    }
                    return note
                }
            }
            setConnectState(&bot, messageID, connectorID, .connected)
            bot.messages.append(Message(role: .user,
                                        content: "I connected \(connector.name). Please continue with my earlier request.",
                                        notice: "\(connector.name) connected"))
        }
        respond(in: botID)
    }

    func declineConnect(bot botID: UUID, message messageID: UUID, connector connectorID: String?) {
        mutate(botID) { setConnectState(&$0, messageID, connectorID, .declined) }
        save()
    }

    private func setConnectState(_ bot: inout Bot, _ messageID: UUID, _ connectorID: String?, _ state: ConnectNote.State) {
        guard let m = bot.messages.firstIndex(where: { $0.id == messageID }) else { return }
        bot.messages[m].connectNotes = bot.messages[m].connectNotes?.map { note in
            var note = note
            if note.connectorID == connectorID { note.state = state }
            return note
        }
    }

    /// Removes a job a bot just created from chat.
    func undoJob(bot botID: UUID, message messageID: UUID, job jobID: UUID) {
        mutate(botID) { bot in
            bot.jobList.removeAll { $0.id == jobID }
            guard let m = bot.messages.firstIndex(where: { $0.id == messageID }) else { return }
            bot.messages[m].jobNotes = bot.messages[m].jobNotes?.map { note in
                var note = note
                if note.jobID == jobID { note.change = .undone }
                return note
            }
        }
        save()
    }

    /// Reverses a memory change a reply made: forgets a saved note or restores a forgotten one.
    func undoMemory(bot botID: UUID, message messageID: UUID, note index: Int) {
        mutate(botID) { bot in
            guard let m = bot.messages.firstIndex(where: { $0.id == messageID }),
                  let notes = bot.messages[m].memoryNotes, notes.indices.contains(index),
                  notes[index].change != .undone else { return }
            var note = notes[index]
            let file = note.file ?? .memory
            if note.change == .saved { MemoryStore.remove(note.text, for: botID, file) } else { MemoryStore.add(note.text, for: botID, file) }
            note.undid = note.change
            note.change = .undone
            bot.messages[m].memoryNotes?[index] = note
        }
        save()
    }

    private func runDueJobs() {
        let queued = queuedJobs
        queuedJobs = []
        for item in queued { runJob(bot: item.bot, job: item.job) }

        let now = Date()
        for bot in bots where !streaming.contains(bot.id) {
            if let job = bot.jobList.first(where: { $0.isDue(at: now) }) {
                runJob(bot: bot.id, job: job.id)
            }
        }
        checkDueMail(now: now)
        checkDueCalendar(now: now)
        checkInIfDue(now: now)
        // One bot dreams at a time.
        if Dreaming.enabled, dreaming.isEmpty,
           let bot = bots.first(where: { !streaming.contains($0.id) && Dreaming.due(last: $0.lastDream, now: now) }) {
            dream(bot.id)
        }
    }

    // MARK: - Proactive check-ins

    private func cancelCheckIn(_ id: UUID) {
        guard checkingIn == id else { return }
        checkInTask?.cancel()
        checkInTimeout?.cancel()
        checkInTimeout = nil
        checkInTask = nil
        checkingIn = nil
    }

    private func checkInIfDue(now: Date) {
        guard checkingIn == nil else { return }
        let start = bots.firstIndex { $0.id == lastCheckInBot }.map { $0 + 1 } ?? 0
        for bot in bots[start...] + bots[..<start] where bot.checkInsEnabled {
            let id = bot.id
            guard !streaming.contains(id), !compacting.contains(id), !dreaming.contains(id),
                  checkingMail != id, checkingCalendar != id, editor?.bot.id != id,
                  selectedID != id || draft.isEmpty else { continue }
            var progress = bot.checkInProgress ?? CheckInProgress()
            guard progress.due(bot, now: now) else { continue }
            let notes = MemoryStore.notes(for: id, .user)
            guard let plan = CheckInPlan(bot: bot, now: now, userNotes: notes) else { continue }
            // Reserve the slot before launching. A silent result, error or restart must
            // never turn the 30-second scheduler into a loop of paid model calls.
            progress.lastReview = now
            mutate(id) { $0.checkInProgress = progress }
            save()
            checkingIn = id
            lastCheckInBot = id
            let config = AppConfig.current.with(bot.modelChoice)
            checkInTask = Task { [weak self] in
                let suggestion = await plan.review(config: config)
                guard let self, !Task.isCancelled, self.checkingIn == id else { return }
                self.checkInTimeout?.cancel()
                self.checkInTimeout = nil
                self.checkInTask = nil
                self.checkingIn = nil
                let finished = Date()
                guard let suggestion, let live = self.bots.first(where: { $0.id == id }),
                      !self.streaming.contains(id), self.selectedID != id || self.draft.isEmpty,
                      self.editor?.bot.id != id, plan.isCurrent(original: bot, live: live, now: finished),
                      MemoryStore.notes(for: id, .user) == notes else { return }
                self.mutate(id) { $0.checkInProgress?.record(suggestion.source, at: finished) }
                self.postUpdate(suggestion.message, notice: CheckInProgress.notice, bot: id)
                self.save()
            }
            checkInTimeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(120)) } catch { return }
                self?.cancelCheckIn(id)
            }
            break
        }
    }

    // MARK: - Read-only calendar checks

    private func cancelCalendar(_ id: UUID) {
        guard checkingCalendar == id else { return }
        calendarTask?.cancel()
        calendarTask = nil
        checkingCalendar = nil
    }

    private func checkDueCalendar(now: Date) {
        guard calendarTask == nil else { return }
        let start = bots.firstIndex { $0.id == lastCalendarBot }.map { $0 + 1 } ?? 0
        for bot in bots[start...] + bots[..<start] where !streaming.contains(bot.id) {
            guard let connectorID = bot.activeCalendarID, let progress = bot.calendarProgress,
                  let plan = CalendarPlan(bot.preferences, progress: progress, now: now),
                  let source = connectors.first(where: { $0.id == connectorID && $0.canReadCalendar }) else { continue }
            let id = bot.id
            lastCalendarBot = id
            checkingCalendar = id
            let config = AppConfig.current.with(bot.modelChoice)
            calendarTask = Task { [weak self] in
                let events = await CalendarReader.events(plan, source: source, config: config)
                guard let self, !Task.isCancelled else { return }
                self.calendarTask = nil
                self.checkingCalendar = nil
                let finished = Date()
                guard !self.streaming.contains(id), (8..<22).contains(Calendar.current.component(.hour, from: finished)),
                      let live = self.bots.first(where: { $0.id == id }), live.activeCalendarID == connectorID,
                      live.preferences == bot.preferences, var state = live.calendarProgress,
                      self.connectors.contains(where: { $0.id == connectorID && $0.canReadCalendar }) else { return }
                guard let events else {
                    self.mutate(id) { $0.calendarProgress?.retryAfter = finished.addingTimeInterval(300) }
                    return
                }
                let message = state.reminders(events, now: finished, through: plan.through)
                state.lastCheck = plan.now
                self.mutate(id) { $0.calendarProgress = state }
                if let message {
                    self.postUpdate(message, notice: CalendarProgress.notice, bot: id)
                    self.save()
                }
            }
            break
        }
    }

    // MARK: - Read-only Gmail checks

    func mailReader(for bot: Bot) -> Connector? {
        guard let settings = bot.mailSettings, bot.connections?.contains(settings.connectorID) == true
        else { return nil }
        return connectorCatalog(for: bot.modelChoice.provider).first { $0.id == settings.connectorID }?.mailReader
    }

    private func checkDueMail(now: Date) {
        guard checkingMail == nil, streaming.isEmpty else { return }
        // Round robin so a frequent watch cannot starve other bots.
        let start = bots.firstIndex { $0.id == lastMailBot }.map { $0 + 1 } ?? 0
        for bot in bots[start...] + bots[..<start] where bot.mailSettings != nil {
            if checkMail(bot.id, now: now) {
                lastMailBot = bot.id
                break
            }
        }
    }

    private func checkMail(_ id: UUID, now: Date) -> Bool {
        guard checkingMail == nil, !streaming.contains(id),
              let bot = bots.first(where: { $0.id == id }), let settings = bot.activeMailSettings,
              let reader = mailReader(for: bot) else { return false }
        let progress = bot.mailProgress ?? MailProgress()
        guard var plan = MailPlan(settings, progress, now: now),
              !plan.probe || reader.canProbeGmail else { return false }
        if bot.preferences.tracksTasks {
            plan.taskContext = TaskChange.context(bot.jobList, mail: true)
        }
        let run = UUID()
        mailRun = run
        checkingMail = id
        let config = AppConfig.current.with(bot.modelChoice)
        let catalog = connectorCatalog(for: config.provider)
        let language = Locale.preferredLanguages.first ?? "en"
        mailTask = Task { [weak self] in
            let result = await MailRunner.check(plan: plan, progress: progress, config: config,
                                                reader: reader, catalog: catalog, language: language)
            guard !Task.isCancelled, let self, self.mailRun == run else { return }
            self.finishMail(id, plan: plan, result: result)
        }
        mailTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(180)) } catch { return }
            guard let self, self.mailRun == run else { return }
            self.mailTask?.cancel()
            self.finishMail(id, plan: plan, result: nil)
        }
        return true
    }

    func stopMailWatch(bot id: UUID, watch: UUID) {
        cancelMail(id)
        mutate(id) { $0.removeMailWatch(watch) }
        save()
    }

    private func cancelMail(_ id: UUID) {
        guard checkingMail == id else { return }
        mailTask?.cancel()
        resetMailRun()
    }

    private func resetMailRun() {
        mailTimeout?.cancel()
        mailTimeout = nil
        mailTask = nil
        mailRun = nil
        checkingMail = nil
    }

    private func finishMail(_ id: UUID, plan: MailPlan, result: MailResult?) {
        resetMailRun()
        guard let bot = bots.first(where: { $0.id == id }), bot.activeMailSettings == plan.settings,
              mailReader(for: bot) != nil, !streaming.contains(id) else { return }
        guard let (progress, message, changes) = result else {
            var failed = bot.mailProgress ?? MailProgress()
            failed.log(plan.start, count: nil, failure: .timeout)
            mutate(id) { $0.mailProgress = failed }
            save()
            return
        }
        var notes: [JobNote] = []
        mutate(id) { bot in
            bot.mailProgress = progress
            guard bot.preferences.tracksTasks else { return }
            for change in changes {
                if let note = change.task.apply(to: &bot.jobList, source: .gmail, messageID: change.messageID,
                                                threadID: change.threadID, at: plan.start) {
                    notes.append(note)
                }
            }
        }
        // No need to rewrite the entire chat archive every minute. On restart an earlier
        // cursor just replays the overlap. Model reviews and errors are saved immediately.
        if plan.probe, progress.retryProbe == nil, progress.history == bot.mailProgress?.history,
           bot.mailProgress?.retryProbe == nil, bot.mailProgress?.lastProbe != nil { return }
        if let message {
            let nightReply = plan.probe && plan.watches.contains {
                $0.overnight == true && progress.resolved.contains($0.key)
            }
            postUpdate(message, notice: MailSettings.notice, bot: id, overnight: nightReply, notes: notes)
        }
        save()
    }

    private func postUpdate(_ text: String, notice: String, bot id: UUID, overnight: Bool = false,
                            notes: [JobNote] = []) {
        mutate(id) {
            $0.messages.append(Message(role: .assistant, content: text,
                                       jobNotes: notes.isEmpty ? nil : notes, notice: notice))
            if selectedID != id { $0.unread = true }
        }
        moveToTop(id)
        if overnight || (8..<22).contains(Calendar.current.component(.hour, from: Date())),
           let latest = bots.first(where: { $0.id == id }) {
            Notifier.shared.replied(bot: latest)
        }
    }

    private func updateComputerBar() {
        let items = bots.compactMap { bot -> (id: UUID, label: String)? in
            let computer = computerActive.contains(bot.id), browser = browserActive.contains(bot.id)
            guard computer || browser else { return nil }
            let what = computer && browser ? "your computer and browser" : computer ? "your computer" : "your browser"
            return (bot.id, "\(bot.name) is using \(what)")
        }
        ComputerBar.shared.update(items: items) { [weak self] id in self?.stop(id) }
    }

    func setModel(_ id: UUID, _ choice: ModelChoice) {
        cancelMail(id)
        cancelCalendar(id)
        cancelCheckIn(id)
        mutate(id) {
            $0.modelChoice = choice
            $0.configureMail($0.mailSettings)
            if $0.activeCalendarID == nil { $0.calendarProgress = nil }
        }
        save()
    }

    func clear(_ id: UUID) {
        cancelMail(id)
        cancelCalendar(id)
        cancelCheckIn(id)
        stop(id)
        deleteAttachments(of: id)
        mutate(id) {
            $0.messages = []
            $0.summary = nil
            $0.summaryThrough = nil
        }
        save()
    }

    func delete(_ id: UUID) {
        cancelMail(id)
        cancelCalendar(id)
        cancelCheckIn(id)
        stop(id)
        deleteAttachments(of: id)
        MemoryStore.delete(id)
        bots.removeAll { $0.id == id }
        if selectedID == id { selectedID = sortedBots.first?.id }
        save()
    }

    private func deleteAttachments(of id: UUID) {
        guard let bot = bots.first(where: { $0.id == id }) else { return }
        ImageStore.delete(bot.messages.flatMap { $0.images ?? [] })
        DocumentStore.delete(bot.messages.flatMap { $0.documents ?? [] })
    }

    // MARK: - Attachments

    func attach(_ providers: [NSItemProvider]) {
        importAttachments(providers.map { provider in { try await AttachmentLoader.load(provider) } })
    }

    func attach(fileURL: URL) {
        attach(fileURLs: [fileURL])
    }

    func attach(fileURLs: [URL]) {
        importAttachments(fileURLs.map { url in { try await AttachmentLoader.load(url) } })
    }

    private func importAttachments(_ loaders: [() async throws -> AttachmentLoader.Result]) {
        let session = attachmentSession
        pendingAttachmentCount += loaders.count
        Task {
            for loader in loaders {
                guard session == attachmentSession else { return }
                do {
                    let result = try await loader()
                    guard session == attachmentSession else {
                        switch result {
                        case .image(let name): ImageStore.delete([name])
                        case .document(let document): DocumentStore.delete([document])
                        }
                        return
                    }
                    switch result {
                    case .image(let name): pendingImages.append(name)
                    case .document(let document): pendingDocuments.append(document)
                    }
                } catch {
                    guard session == attachmentSession else { return }
                    attachmentErrors.append(error.localizedDescription)
                }
                pendingAttachmentCount -= 1
            }
        }
    }

    private func resetAttachments() {
        attachmentSession = UUID()
        ImageStore.delete(pendingImages)
        DocumentStore.delete(pendingDocuments)
        pendingImages = []
        pendingDocuments = []
        pendingAttachmentCount = 0
        attachmentErrors = []
    }

    func removePending(_ name: String) {
        pendingImages.removeAll { $0 == name }
        ImageStore.delete([name])
    }

    func removePendingDocument(_ id: UUID) {
        let removed = pendingDocuments.filter { $0.id == id }
        pendingDocuments.removeAll { $0.id == id }
        DocumentStore.delete(removed)
    }

    // MARK: - Messages

    func send(_ option: String? = nil) {
        guard let id = selectedID, !streaming.contains(id) else { return }
        guard option != nil || pendingAttachmentCount == 0 else { return }
        let typed = (option ?? draft).trimmingCharacters(in: .whitespacesAndNewlines)
        let documents = option == nil ? pendingDocuments : []
        let images = option == nil ? pendingImages : []
        guard !typed.isEmpty || !images.isEmpty || !documents.isEmpty else { return }
        if option == nil {
            draft = ""
            pendingImages = []
            pendingDocuments = []
        }
        mutate(id) {
            $0.messages.append(Message(role: .user, content: typed,
                                       images: images.isEmpty ? nil : images,
                                       documents: documents.isEmpty ? nil : documents))
        }
        respond(in: id)
    }

    func regenerate() {
        guard let id = selectedID, !streaming.contains(id), let last = selectedBot?.messages.last,
              !last.isSourceUpdate else { return }
        mutate(id) { bot in
            while bot.messages.last?.role == .assistant && bot.messages.last?.isSourceUpdate != true { bot.messages.removeLast() }
        }
        respond(in: id)
    }

    func stop(_ id: UUID? = nil) {
        guard let id = id ?? selectedID, let task = tasks[id] else { return }
        task.cancel()
        tasks[id] = nil
        streaming.remove(id)
        activity[id] = nil
        computerActive.remove(id)
        browserActive.remove(id)
        computerRuns.remove(id)
        updateComputerBar()
        mutate(id) { bot in
            if let i = bot.messages.indices.last, bot.messages[i].role == .assistant {
                _ = TaskChange.extract(from: &bot.messages[i].content)
            }
            if bot.currentTaskIndex != nil, let i = bot.messages.indices.last, bot.messages[i].role == .assistant {
                _ = TaskReport.extract(from: &bot.messages[i].content)
                bot.updateCurrentTask(TaskReport(status: .needsAttention, summary: "Run stopped"))
            }
            if let last = bot.messages.last, last.role == .assistant, last.content.isEmpty {
                bot.messages.removeLast()
            }
        }
        save()
    }

    /// Replies in a bot's chat. A routine run (`isolated`) sees only its own messages.
    private func respond(in id: UUID, isolated: Bool = false) {
        guard let bot = bots.first(where: { $0.id == id }) else { return }
        cancelMail(id)
        cancelCalendar(id)
        cancelCheckIn(id)
        let isTask = bot.currentTaskIndex != nil
        let isTrackedTask = bot.currentTaskIndex.map { bot.jobList[$0].tracking != nil } ?? false
        if isTask {
            mutate(id) { $0.markCurrentTaskRunning() }
        }
        // Persist the user's message and daily notes even if the provider never replies.
        save()
        // A user can answer a check-in directly. Never feed raw external alerts into chat.
        let usable: (Message) -> Bool = {
            $0.isError != true && (!$0.isSourceUpdate || $0.isCheckIn) && !($0.notice != nil && $0.content.isEmpty)
        }
        let routineStart = max(0, bot.messages.lastIndex(where: { $0.job != nil }) ?? bot.messages.count - 1)
        let history = isolated ? Array(bot.messages[routineStart...]).filter(usable) : bot.recentMessages.filter(usable)
        let daily = DailyNotes.recent(for: id)
        mutate(id) { $0.messages.append(Message(role: .assistant, content: "")) }
        moveToTop(id)

        var config = AppConfig.current.with(bot.modelChoice)
        config.gptReasoningEffort = bot.gptReasoningEffort
        config.claudeReasoningEffort = bot.claudeReasoningEffort
        let catalog = connectorCatalog(for: config.provider)
        let enabled = catalog.filter { $0.isConnected && bot.connections?.contains($0.id) == true }
        var connectionNote = ""
        if !enabled.isEmpty {
            connectionNote = "You can look things up in the user's \(enabled.map(\.name).joined(separator: ", ")). "
                + "Access is read-only: you cannot send, delete or change anything."
            if enabled.contains(where: \.canDraft) {
                connectionNote += " When asked to write an email, create a draft and tell the user it's waiting in their Drafts folder."
            }
        }
        let allConnectors = catalog
        let connectHint = Connector.chatInstructions(bot: bot, catalog: catalog, provider: config.provider)
        let useComputer = config.provider.canUseComputer && bot.computerUse == true
        let useBrowser = config.provider.canUseComputer && bot.browserUse == true
        config.systemPrompt = [config.systemPrompt, "Your name is \(bot.name).", bot.instructions, connectionNote,
                               useComputer ? ComputerPermissions.botRules : "",
                               useBrowser ? (config.provider == .gpt ? NativeBrowser.botRules : BrowserUse.botRules) : "",
                               !isolated && !isTask && bot.canWatchMail
                                   ? MailSettings.instructions : "",
                               connectHint, BotJob.chatInstructions(existing: bot.jobList),
                               MemoryPrompt.chatInstructions(bot: id, main: !isolated),
                               daily.isEmpty ? "" : "Recent daily notes (dated chat logs; may overlap this conversation):\n" + daily,
                               !isolated && bot.hasSummary ?"Older messages in this chat, summarized (the recent ones follow in full):\n"
                                   + (bot.summary ?? "") : "",
                               AppConfig.optionsHint,
                               !isolated && !isTask && bot.preferences.tracksTasks
                                   ? TaskChange.chatInstructions(bot.jobList) : "",
                               isTask ? TaskReport.instructions : "",
                               // Last, so the rest of the prompt stays the same from one message to the next.
                               BotJob.clock()]
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
        streaming.insert(id)
        if useComputer { computerRuns.insert(id) }
        tasks[id] = Task { [weak self] in
            var failure: String?
            do {
                try Task.checkCancellation()
                let replies: AsyncThrowingStream<String, Error>
                let onActivity: (String) -> Void = { text in
                    Task { @MainActor in self?.activity[id] = text.isEmpty ? nil : text }
                }
                let onComputer: () -> Void = {
                    Task { @MainActor in
                        guard let self, self.streaming.contains(id), !self.computerActive.contains(id) else { return }
                        self.computerActive.insert(id)
                        self.updateComputerBar()
                    }
                }
                let onBrowser: () -> Void = {
                    Task { @MainActor in
                        guard let self, self.streaming.contains(id), !self.browserActive.contains(id) else { return }
                        self.browserActive.insert(id)
                        self.updateComputerBar()
                    }
                }
                switch config.provider {
                case .claude:
                    replies = ClaudeCLI(config: config, connectors: enabled, allConnectors: allConnectors,
                                        onActivity: onActivity, computerUse: useComputer,
                                        onComputer: onComputer, browserUse: useBrowser,
                                        onBrowser: onBrowser).stream(history)
                case .gpt:
                    replies = CodexCLI(config: config, connectors: enabled, onActivity: onActivity, computerUse: useComputer,
                                       onComputer: onComputer, browserUse: useBrowser,
                                       onBrowser: onBrowser).stream(history)
                }
                for try await delta in replies {
                    try Task.checkCancellation()
                    self?.mutate(id) { bot in
                        guard !bot.messages.isEmpty else { return }
                        bot.messages[bot.messages.count - 1].content += delta
                    }
                }
            } catch {
                failure = error.localizedDescription
            }
            guard let self, !Task.isCancelled else { return }
            var report: TaskReport?
            if isTask || failure != nil {
                self.mutate(id) { bot in
                    guard let i = bot.messages.indices.last, bot.messages[i].role == .assistant else { return }
                    if failure != nil { _ = TaskChange.extract(from: &bot.messages[i].content) }
                    if isTask { report = TaskReport.extract(from: &bot.messages[i].content) }
                }
            }
            if let failure { self.finishLast(in: id, error: failure) }
            self.tasks[id] = nil
            self.streaming.remove(id)
            self.activity[id] = nil
            self.computerActive.remove(id)
            self.browserActive.remove(id)
            self.computerRuns.remove(id)
            self.updateComputerBar()
            if self.applyActionBlocks(in: id) {
                // The bot searched its notes; let it answer with the results.
                self.save()
                self.respond(in: id, isolated: isolated)
                return
            }
            var silent = false
            self.mutate(id) { bot in
                if isTask {
                    bot.updateCurrentTask(.outcome(for: bot.messages.last, report: report, tracked: isTrackedTask))
                }
                // Remove an empty reply placeholder without notifying. Keep errors
                // and action cards even when they have no accompanying text.
                if let last = bot.messages.last, last.role == .assistant,
                   last.isError != true, last.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   last.images?.isEmpty != false, last.jobNotes?.isEmpty != false,
                   last.connectNotes?.isEmpty != false, last.memoryNotes?.isEmpty != false,
                   last.notice == nil {
                    bot.messages.removeLast()
                    silent = true
                }
            }
            if !silent {
                if let bot = self.bots.first(where: { $0.id == id }) { Notifier.shared.replied(bot: bot) }
                if self.selectedID != id { self.mutate(id) { $0.unread = true } }
            }
            self.save()
            self.compactIfNeeded(id)
        }
    }

    private func moveToTop(_ id: UUID) {
        mutate(id) { $0.updatedAt = Date() }
        if let idx = bots.firstIndex(where: { $0.id == id }), idx != 0 {
            bots.insert(bots.remove(at: idx), at: 0)
        }
    }

    /// Folds a long chat's older messages into its summary, after saving anything lasting in them
    /// to memory. Runs in the background; until it's done the bot just sees more messages.
    private func compactIfNeeded(_ id: UUID) {
        guard !compacting.contains(id), let bot = bots.first(where: { $0.id == id }) else { return }
        let recent = bot.recentMessages.filter { $0.isError != true && !$0.isSourceUpdate }
        guard let cut = Compaction.cut(recent) else { return }
        let older = Array(recent[..<cut])
        guard let through = older.last?.id else { return }
        var config = AppConfig.current.with(Compaction.model(for: bot.modelChoice))
        config.gptReasoningEffort = bot.gptReasoningEffort
        config.claudeReasoningEffort = bot.claudeReasoningEffort
        config.systemPrompt = Compaction.instructions(bot: id)
        let input = [Message(role: .user, content: Compaction.prompt(summary: bot.hasSummary ? bot.summary : nil,
                                                                     messages: older))]
        compacting.insert(id)
        Task { [weak self] in
            let text = await Self.complete(config, input) ?? ""
            self?.finishCompaction(id, text: text, through: through)
        }
    }

    private func finishCompaction(_ id: UUID, text: String, through: UUID) {
        compacting.remove(id)
        // The chat may have been cleared meanwhile.
        guard let bot = bots.first(where: { $0.id == id }), bot.messages.contains(where: { $0.id == through }) else { return }
        for block in MemorySpec.blocks(in: text) {
            if let spec = block.spec, let note = spec.saved { MemoryStore.add(note, for: id, spec.target) }
        }
        let summary = MemorySpec.strip(text)
        guard !summary.isEmpty else { return }
        mutate(id) {
            $0.summary = summary
            $0.summaryThrough = through
        }
        save()
    }

    private func finishLast(in id: UUID, error: String) {
        mutate(id) { bot in
            guard let i = bot.messages.indices.last else { return }
            if bot.messages[i].content.isEmpty {
                bot.messages[i].content = error
                bot.messages[i].isError = true
            } else {
                bot.messages.append(Message(role: .assistant, content: error, isError: true))
            }
        }
    }

    private func mutate(_ id: UUID, _ body: (inout Bot) -> Void) {
        guard let idx = bots.firstIndex(where: { $0.id == id }) else { return }
        body(&bots[idx])
    }

    // MARK: - Persistence

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              var saved = try? JSONDecoder().decode([Bot].self, from: data) else { return }
        for b in saved.indices {
            for m in saved[b].messages.indices where saved[b].messages[m].role == .user {
                let parsed = DocumentAttachment.extractLegacy(from: saved[b].messages[m].content)
                guard !parsed.documents.isEmpty else { continue }
                saved[b].messages[m].content = parsed.content
                saved[b].messages[m].documents = (saved[b].messages[m].documents ?? []) + parsed.documents
            }
        }
        bots = saved
    }

    private func save() {
        // Encode and write off the main thread so the UI doesn't wait on every bot's history.
        // A serial queue keeps writes in order; the latest snapshot always lands last.
        let snapshot = bots, url = fileURL
        Self.saveQueue.async {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? data.write(to: url, options: .atomic)
        }
        archiveDailyNotes()
    }

    /// Waits for pending writes, e.g. before the app quits.
    static func flushSaves() { saveQueue.sync {} }

    private func archiveDailyNotes() {
        // Never archive an assistant reply while it is still arriving.
        for bot in bots where !streaming.contains(bot.id) {
            // Bots whose messages haven't changed since their last archive have nothing to add.
            let fingerprint = Self.archiveFingerprint(bot.messages)
            guard archivedFingerprints[bot.id] != fingerprint else { continue }
            do {
                try DailyNotes.save(bot.messages, for: bot.id)
                archivedFingerprints[bot.id] = fingerprint
            }
            catch { NSLog("Bot27: daily notes for %@ could not be saved: %@", bot.id.uuidString, error.localizedDescription) }
        }
    }

    /// Covers everything DailyNotes.save filters or writes on: new messages, and content
    /// or attachments filled in after the fact (e.g. a placeholder that becomes a reply).
    private static func archiveFingerprint(_ messages: [Message]) -> Int {
        var hasher = Hasher()
        for message in messages {
            hasher.combine(message.id)
            hasher.combine(message.content.utf8.count)
            hasher.combine(message.images?.count)
            hasher.combine(message.documents?.count)
            hasher.combine(message.notice)
            hasher.combine(message.job)
            hasher.combine(message.isError)
        }
        return hasher.finalize()
    }
}
