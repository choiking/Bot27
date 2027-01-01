import Combine
import SwiftUI

struct BotEditor: View {
    enum Tab: String {
        case tasks = "Tasks", routines = "Routines"
        case profile = "Profile", proactivity = "Proactivity", memory = "Memory"

        var isSetting: Bool {
            switch self {
            case .tasks, .routines: false
            case .profile, .proactivity, .memory: true
            }
        }
    }

    @EnvironmentObject var store: ChatStore
    @ObservedObject private var modelCatalog = ModelCatalog.shared
    @Environment(\.dismiss) private var dismiss
    @State var request: EditorRequest
    @State private var hoveredTab: Tab?
    /// The notes files as opened; shown read-only.
    private let files: [MemoryFile: String]
    @State private var file = MemoryFile.user

    init(request: EditorRequest) {
        _request = State(initialValue: request)
        files = Dictionary(uniqueKeysWithValues: MemoryFile.allCases.map { ($0, MemoryStore.read(request.bot.id, $0)) })
    }

    private var canSave: Bool { !request.bot.name.trimmingCharacters(in: .whitespaces).isEmpty }

    private var headerTitle: String {
        if request.isNew { return "New Bot" }
        let name = request.bot.name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "Untitled Bot" : name
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(Theme.border).frame(width: 1)
            VStack(alignment: .leading, spacing: 15) {
                Text(request.tab.rawValue)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(Theme.text)
                    .accessibilityAddTraits(.isHeader)

                ScrollView {
                    page
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 2)
                }
                .id(request.tab)
                .scrollIndicators(.never)
                .padding(.horizontal, request.tab.isSetting ? 0 : -10)

                Divider()
                HStack(spacing: 10) {
                    Spacer()
                    Button("Cancel") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                        .buttonStyle(EditorActionStyle(primary: false))
                    Button(request.isNew ? "Create" : "Save") { save() }
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(EditorActionStyle(primary: true))
                        .disabled(!canSave)
                }
            }
            .padding(24)
        }
        .frame(width: 656, height: 628)
        .background(Theme.bg)
        .onChange(of: request.bot.modelChoice.provider) {
            request.bot.configureMail(nil)
            request.bot.calendarProgress = nil
        }
        .onChange(of: store.bots.first(where: { $0.id == request.bot.id })?.jobList.map(\.id)) {
            // Capture new arrivals without re-adding items deleted in this editing session.
            guard let live = store.bots.first(where: { $0.id == request.bot.id }) else { return }
            for job in live.jobList where request.originalJobs.insert(job.id).inserted {
                request.bot.jobList.append(job)
            }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                BotAvatar(shape: request.bot.shape, color: request.bot.color, size: 38)
                VStack(alignment: .leading, spacing: 3) {
                    Text(headerTitle)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .help(headerTitle)
                    Text(request.bot.modelChoice.name)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.secondary)
                        .help(request.bot.modelChoice.name)
                }
                .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.top, 4)
            .padding(.bottom, 18)

            sidebarRow(.tasks, icon: "checkmark.circle")
            sidebarRow(.routines, icon: "arrow.triangle.2.circlepath")

            Divider().padding(.horizontal, 6).padding(.vertical, 10)
            FieldLabel("Settings")
                .padding(.horizontal, 10)
                .padding(.bottom, 6)
                .accessibilityAddTraits(.isHeader)

            sidebarRow(.profile, icon: "person")
            sidebarRow(.proactivity, icon: "bolt")
            sidebarRow(.memory, icon: "book")

            Spacer()
            if !request.isNew && request.tab.isSetting {
                Button(role: .destructive) {
                    store.delete(request.bot.id)
                    dismiss()
                } label: {
                    Label("Delete Bot", systemImage: "trash")
                        .foregroundStyle(.red)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 24)
        .frame(width: 175)
        .background(Theme.sidebar)
    }

    private func sidebarRow(_ tab: Tab, icon: String) -> some View {
        let selected = request.tab == tab
        return Button {
            request.tab = tab
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 16))
                    .frame(width: 18)
                Text(tab.rawValue)
                    .font(.system(size: 14, weight: selected ? .semibold : .regular))
            }
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            .background(selected ? Theme.selected : hoveredTab == tab ? Theme.hover : .clear,
                        in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onHover { hoveredTab = $0 ? tab : (hoveredTab == tab ? nil : hoveredTab) }
    }

    @ViewBuilder private var page: some View {
        switch request.tab {
        case .tasks, .routines:
            JobsList(bot: $request.bot, routines: request.tab == .routines, run: run)
        case .profile: profile
        case .proactivity: ProactivityView(bot: $request.bot)
        case .memory: memoryTab
        }
    }

    private func save() {
        request.bot.name = request.bot.name.trimmingCharacters(in: .whitespaces)
        store.commit(request)
        dismiss()
    }

    private var memoryTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("This bot's own files; other bots can't see them. Every chat reads these files, and routines read all but MEMORY.md. AGENTS.md holds your workspace instructions; the bot adds memories to the other files as you talk. This view is read-only.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Picker("", selection: $file) {
                    ForEach(MemoryFile.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
                Text(file.caption)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(2)
            }
            ScrollView {
                let text = files[file] ?? ""
                Text(text.isEmpty ? "Nothing yet. Tell the bot something about yourself and it adds it here." : text)
                    .font(.system(size: 13))
                    .foregroundStyle(text.isEmpty ? Theme.secondary.opacity(0.7) : Theme.text)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(height: 230)
            .whiteField()
            HStack {
                Text("The folder also holds daily notes in memory/.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondary)
                Spacer()
                Button {
                    let folder = MemoryStore.folder(for: request.bot.id)
                    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(folder)
                } label: {
                    Label("Open Memory Folder", systemImage: "folder")
                }
            }
        }
    }

    /// Saves the bot, closes the editor and runs the job in the chat so you can watch it.
    private func run(_ job: BotJob) {
        guard canSave else { return }
        save()
        store.select(request.bot.id)
        store.runJob(bot: request.bot.id, job: job.id)
    }

    private var profile: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                FieldLabel("Look")
                HStack(spacing: 10) {
                    ForEach(0..<Theme.avatarShapes, id: \.self) { shape in
                        Button { request.bot.shape = shape } label: {
                            BotAvatar(shape: shape, color: request.bot.color, size: 38)
                                .padding(5)
                                .background(RoundedRectangle(cornerRadius: 10)
                                    .stroke(request.bot.shape == shape ? Theme.text : .clear, lineWidth: 2))
                        }
                        .buttonStyle(.plain)
                    }
                }
                HStack(spacing: 11) {
                    ForEach(Theme.avatarColors.indices, id: \.self) { i in
                        Button { request.bot.color = i } label: {
                            Circle().fill(Theme.avatarColors[i])
                                .frame(width: 24, height: 24)
                                .padding(3)
                                .overlay(Circle().stroke(request.bot.color == i ? Theme.text : .clear, lineWidth: 2))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 5)
            }

            VStack(alignment: .leading, spacing: 6) {
                FieldLabel("Name")
                TextField("e.g. 推特 bot", text: $request.bot.name)
                    .textFieldStyle(.plain)
                    .whiteField()
            }

            VStack(alignment: .leading, spacing: 6) {
                FieldLabel("Model")
                Menu {
                    ModelMenuItems(selected: request.bot.modelChoice) { request.bot.modelChoice = $0 }
                } label: {
                    Text(request.bot.modelChoice.name)
                }
                .profileMenu()
                .help(request.bot.modelChoice.name)
            }

            if modelCatalog.efforts(for: request.bot.modelChoice.provider, model: request.bot.modelChoice.id)?.isEmpty != true {
                VStack(alignment: .leading, spacing: 6) {
                    FieldLabel("Reasoning effort")
                    ReasoningPicker(title: "Reasoning effort", provider: request.bot.modelChoice.provider,
                                    model: request.bot.modelChoice.id, selection: $request.bot.reasoningEffort)
                    .labelsHidden()
                    .profileMenu()
                    Text("Higher effort gives the model more time to think and may use more of your usage allowance.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondary)
                }
            }

            ModelCatalogStatus()

            ConnectionsPicker(bot: $request.bot)

            BrowserUsePicker(bot: $request.bot)

            ComputerUsePicker(bot: $request.bot)

            VStack(alignment: .leading, spacing: 6) {
                FieldLabel("What should this bot do?")
                TextEditor(text: $request.bot.instructions)
                    .font(.system(size: 13))
                    .scrollContentBackground(.hidden)
                    .frame(height: 100)
                    .whiteField(padding: 6)
            }
        }
    }
}

/// Browser control uses the runtime belonging to the selected model provider.
struct BrowserUsePicker: View {
    @Binding var bot: Bot

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            FieldLabel("Browser use")
            if !bot.modelChoice.provider.canUseComputer {
                Text("Browser use works with Claude and GPT models.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.secondary)
            } else {
                Toggle(isOn: Binding(get: { bot.browserUse == true },
                                     set: { bot.browserUse = $0 ? true : nil })) {
                    Text("Let this bot use Google Chrome to open, read and act on web pages")
                        .font(.system(size: 12))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch)
                .controlSize(.mini)
                .whiteField()
                if bot.modelChoice.provider == .gpt {
                    Text("Uses OpenAI Computer Use from the ChatGPT desktop app, with Chrome window control as a fallback. Your existing Chrome logins are reused; Claude Code is not required.")
                        .font(.system(size: 11.5)).foregroundStyle(Theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if bot.browserUse == true && NativeBrowser.locate() == nil {
                        Label("Open ChatGPT and enable Computer Use to install its runtime.", systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 11.5)).foregroundStyle(Theme.warning)
                    }
                } else {
                    if bot.browserUse == true && !BrowserUse.isInstalled {
                        Link("Install Claude in Chrome", destination: URL(string: "https://claude.ai/chrome")!)
                            .font(.system(size: 11.5))
                    }
                    Text("Uses Claude in Chrome. Sign in to the extension and Claude Code with the same account and organization.")
                        .font(.system(size: 11.5)).foregroundStyle(Theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Off by default. Uses your signed-in Chrome. The Stop bar ends the current run; the bot asks before sending or posting unless already authorized.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Per-bot switch for computer use, with the macOS permissions it needs.
struct ComputerUsePicker: View {
    @Binding var bot: Bot
    @State private var granted = ComputerPermissions.granted
    private let timer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            FieldLabel("Computer use")
            if !bot.modelChoice.provider.canUseComputer {
                Text("Computer use works with Claude and GPT models.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.secondary)
            } else {
                Toggle(isOn: Binding(get: { bot.computerUse == true },
                                     set: { on in
                                         bot.computerUse = on ? true : nil
                                         if on { ComputerPermissions.request() }
                                     })) {
                    Text("Let this bot see the screen and use the mouse and keyboard")
                        .font(.system(size: 12))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch)
                .controlSize(.mini)
                .whiteField()
                if bot.computerUse == true && !granted {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
                        Text("Allow Bot27 under Accessibility and Screen & System Audio Recording in System Settings → Privacy & Security, then reopen Bot27.")
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Open") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                        }
                    }
                    .font(.system(size: 11.5))
                }
                Text("Off by default. A bar at the top of the screen shows when it's in control, with a Stop button. It won't enter passwords or payment details, and asks before sending or deleting anything.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onReceive(timer) { _ in granted = ComputerPermissions.granted }
    }
}

private extension View {
    @ViewBuilder func profileMenu() -> some View {
        if #available(macOS 26, *) {
            self.buttonSizing(.flexible)
                .frame(width: 186)
                .padding(.vertical, 3)
        } else {
            self.frame(width: 186, alignment: .leading)
        }
    }
}

private struct EditorActionStyle: ButtonStyle {
    let primary: Bool
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        configuration.label
            .font(.system(size: 13, weight: primary ? .semibold : .medium))
            .foregroundStyle(primary ? .white : Theme.text)
            .padding(.horizontal, 15)
            .frame(height: 28)
            .background(primary ? Theme.userBubble : Theme.card, in: shape)
            .overlay(shape.stroke(Theme.border))
            .contentShape(shape)
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
    }
}

struct FieldLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.secondary)
    }
}

extension View {
    func whiteField(padding: CGFloat = 10) -> some View {
        self.padding(padding)
            .background(RoundedRectangle(cornerRadius: 10).fill(.white))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.border))
    }
}

// MARK: - Tasks & routines

struct JobsList: View {
    @EnvironmentObject private var store: ChatStore
    @Binding var bot: Bot
    let routines: Bool
    let run: (BotJob) -> Void
    @State private var editing: JobEditRequest?

    private var jobs: [BotJob] { bot.jobList.filter { $0.isRoutine == routines } }

    private var tasks: [BotJob] {
        let live = store.bots.first { $0.id == bot.id }?.jobList ?? []
        return jobs.map { draft in
            draft.mergingRun(from: live.first { $0.id == draft.id })
        }.sorted { lhs, rhs in
            let left = lhs.taskReport?.status == .needsAttention
            let right = rhs.taskReport?.status == .needsAttention
            if left != right { return left }
            return lhs.activityDate > rhs.activityDate
        }
    }

    private func completed(_ job: BotJob) -> Bool {
        job.taskReport?.status == .completed && !store.isQueued(bot: bot.id, job: job.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if jobs.isEmpty {
                Text(routines
                     ? "Routines run while Bot27 is open: once, on a repeating schedule, or every N minutes. Missed runs catch up once; interval routines with a time window only run within that window."
                     : bot.preferences.tracksTasks
                        ? "Tasks from chat and enabled Gmail checks appear here alongside tasks you add. Press ▶ on any task to run or advance it in chat."
                        : "Save a task here and press ▶ to run it in chat. Its latest result will appear below the title.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
            }

            if !routines {
                let items = tasks
                taskSection("In progress", items.filter { !completed($0) })
                taskSection("Completed", items.filter(completed))
            } else if !jobs.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Scheduled")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.secondary)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 4)
                    ForEach(jobs) { job in
                        RoutineRow(job: job,
                                   toggle: { on in
                                       update(job.id) {
                                           $0.enabled = on
                                           if on { $0.createdAt = Date() }
                                       }
                                   },
                                   edit: { editing = JobEditRequest(job: job, isNew: false) },
                                   run: { run(job) })
                    }
                }
            }

            Button {
                editing = JobEditRequest(job: routines ? .newRoutine() : .newTask(), isNew: true)
            } label: {
                Label(routines ? "New Routine" : "New Task", systemImage: "plus")
                    .font(.system(size: 13, weight: .medium))
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.unread)
            .padding(.horizontal, 10)
            .padding(.top, 2)
        }
        .sheet(item: $editing) { request in
            JobEditor(request: request) { saved in
                if request.isNew {
                    bot.jobList.append(saved)
                } else {
                    update(saved.id) { $0 = saved }
                }
            } delete: {
                bot.jobList.removeAll { $0.id == request.job.id }
            }
        }
    }

    @ViewBuilder
    private func taskSection(_ title: String, _ items: [BotJob]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.secondary)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 4)
                ForEach(items) { job in
                    TaskRow(job: job, queued: store.isQueued(bot: bot.id, job: job.id),
                            edit: { editing = JobEditRequest(job: job, isNew: false) },
                            run: { run(job) })
                }
            }
        }
    }

    private func update(_ id: UUID, _ change: (inout BotJob) -> Void) {
        guard let i = bot.jobList.firstIndex(where: { $0.id == id }) else { return }
        change(&bot.jobList[i])
    }
}

struct TaskRow: View {
    let job: BotJob
    let queued: Bool
    let edit: () -> Void
    let run: () -> Void
    @State private var hover = false

    private var status: TaskReport.Status { queued ? .inProgress : job.taskReport?.status ?? .inProgress }
    private var detail: String {
        if let text = job.taskReport?.summary, !text.isEmpty, text != "Running…" { return text }
        let brief = TaskReport.brief(job.prompt)
        return brief.isEmpty ? job.title : brief
    }
    private var summary: String {
        if queued { return "Queued · " + detail }
        if status == .running { return job.taskReport?.summary == "Running…" ? "Running…" : "Running · " + detail }
        let text = job.taskReport?.summary ?? TaskReport.brief(job.prompt)
        return status == .needsAttention ? "Needs attention · " + text : text
    }
    private var tooltip: String {
        var lines = [summary]
        if let tracking = job.tracking { lines.append("Auto · \(tracking.origin.rawValue)") }
        if let ran = job.lastRun { lines.append("Last run · " + ran.formatted(date: .abbreviated, time: .shortened)) }
        return lines.joined(separator: "\n")
    }

    @ViewBuilder private var icon: some View {
        switch status {
        case .completed:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.white, Theme.secondary)
        case .needsAttention:
            Image(systemName: "minus.circle.fill").foregroundStyle(.white, Color.orange)
        case .running:
            ProgressView().controlSize(.small)
        case .inProgress:
            Image(systemName: queued ? "clock" : "circle").foregroundStyle(Theme.secondary)
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Button(action: edit) {
                HStack(spacing: 13) {
                    icon.font(.system(size: 19)).frame(width: 21, height: 21).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(job.title)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Theme.text)
                        Text(summary)
                            .font(.system(size: 13, weight: .regular))
                            .foregroundStyle(Theme.secondary)
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .help(tooltip)
            if !queued && status != .running {
                Button(action: run) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(hover ? Theme.text : Theme.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .help(status == .completed ? "Run again" : status == .needsAttention ? "Continue" : "Run now")
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(hover ? Theme.hover : .clear, in: RoundedRectangle(cornerRadius: 11))
        .onHover { hover = $0 }
    }
}

struct RoutineRow: View {
    let job: BotJob
    let toggle: (Bool) -> Void
    let edit: () -> Void
    let run: () -> Void
    @State private var hover = false

    private var timing: (subtitle: String, tooltip: String) {
        let schedule = job.kind == .interval && job.runWindow == nil
            ? "Every \(job.intervalMinutes ?? 10) minutes" : job.scheduleText
        var details = [job.scheduleText]
        var subtitle = schedule
        if job.enabled, !job.isDone, let next = job.nextSlot(after: Date()) {
            let time = Calendar.current.isDateInToday(next)
                ? next.formatted(date: .omitted, time: .shortened)
                : next.formatted(.dateTime.month(.abbreviated).day().hour().minute())
            subtitle += " · Next " + time
            details.append("Next " + next.formatted(date: .abbreviated, time: .shortened))
        }
        if let ran = job.lastRun {
            let last = (job.isDone ? "Done " : "Last ") + ran.formatted(date: .abbreviated, time: .shortened)
            if job.isDone || !job.enabled { subtitle += " · " + last }
            details.append(last)
        }
        return (subtitle, details.joined(separator: "\n"))
    }

    var body: some View {
        let timing = self.timing
        HStack(spacing: 8) {
            Button(action: edit) {
                HStack(spacing: 13) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 19))
                        .foregroundStyle(job.enabled && !job.isDone ? Color.green : Theme.secondary)
                        .frame(width: 21, height: 21)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(job.title.isEmpty ? "Untitled" : job.title)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Theme.text)
                        Text(timing.subtitle)
                            .lineLimit(2)
                            .font(.system(size: 13, weight: .regular))
                            .foregroundStyle(Theme.secondary)
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .help(timing.tooltip)
            if !job.isDone {
                Toggle(job.title, isOn: Binding(get: { job.enabled }, set: toggle))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .tint(.blue)
                    .labelsHidden()
                    .help(job.enabled ? "Pause routine" : "Resume routine")
            }
            Button(action: run) {
                Image(systemName: "play.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(hover ? Theme.text : Theme.secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .help("Run now")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(hover ? Theme.hover : .clear, in: RoundedRectangle(cornerRadius: 11))
        .onHover { hover = $0 }
    }
}

struct JobEditRequest: Identifiable {
    let id = UUID()
    var job: BotJob
    var isNew: Bool
}

struct JobEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var job: BotJob
    private let isNew: Bool
    private let onSave: (BotJob) -> Void
    private let onDelete: () -> Void

    init(request: JobEditRequest, save: @escaping (BotJob) -> Void, delete: @escaping () -> Void) {
        _job = State(initialValue: request.job)
        isNew = request.isNew
        onSave = save
        onDelete = delete
    }


    private var noun: String { job.isRoutine ? "Routine" : "Task" }
    private var canSave: Bool {
        let hasTitle = !job.title.trimmingCharacters(in: .whitespaces).isEmpty
        let hasPrompt = !job.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasSummary = !(job.taskReport?.summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return hasTitle && (job.tracking == nil ? hasPrompt : (hasSummary || hasPrompt)) && job.isValidSchedule
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(isNew ? "New \(noun)" : "Edit \(noun)").font(.system(size: 17, weight: .semibold))

            VStack(alignment: .leading, spacing: 6) {
                FieldLabel("Title")
                TextField(job.isRoutine ? "e.g. Morning inbox summary" : "e.g. Draft follow-up emails", text: $job.title)
                    .textFieldStyle(.plain)
                    .whiteField()
            }

            if let tracking = job.tracking {
                VStack(alignment: .leading, spacing: 8) {
                    FieldLabel("Progress")
                    TextField("Latest update", text: Binding(get: { job.taskReport?.summary ?? "" },
                        set: {
                            let text = String($0.prefix(160))
                            if job.taskReport == nil { job.taskReport = TaskReport(status: .inProgress, summary: text) }
                            else { job.taskReport?.summary = text }
                        }), axis: .vertical)
                        .lineLimit(2...5).textFieldStyle(.plain).whiteField()
                    Picker("Status", selection: Binding(get: { job.taskReport?.status ?? .inProgress },
                        set: {
                            if job.taskReport == nil { job.taskReport = TaskReport(status: $0, summary: "") }
                            else { job.taskReport?.status = $0 }
                        })) {
                        Text("In progress").tag(TaskReport.Status.inProgress)
                        Text("Needs attention").tag(TaskReport.Status.needsAttention)
                        Text("Completed").tag(TaskReport.Status.completed)
                    }
                    .pickerStyle(.segmented)
                    Text("Detected in \(tracking.origin.rawValue) · Last update from \(tracking.latest.rawValue) · \(tracking.updatedAt.formatted())")
                        .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                }

                VStack(alignment: .leading, spacing: 6) {
                    FieldLabel("What should the bot do when you press ▶? (optional)")
                    TextEditor(text: $job.prompt)
                        .font(.system(size: 13))
                        .scrollContentBackground(.hidden)
                        .frame(height: 80)
                        .whiteField(padding: 6)
                    Text("Leave blank to let the bot check progress and advance this task automatically.")
                        .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    FieldLabel("What should the bot do?")
                    TextEditor(text: $job.prompt)
                        .font(.system(size: 13))
                        .scrollContentBackground(.hidden)
                        .frame(height: 110)
                        .whiteField(padding: 6)
                }

                if !job.isRoutine, !isNew, job.taskReport != nil {
                    VStack(alignment: .leading, spacing: 8) {
                        FieldLabel("Progress")
                        TextField("Latest update", text: Binding(get: { job.taskReport?.summary ?? "" },
                            set: { job.taskReport?.summary = String($0.prefix(160)) }), axis: .vertical)
                            .lineLimit(2...4).textFieldStyle(.plain).whiteField()
                        Picker("Status", selection: Binding(get: { job.taskReport?.status ?? .inProgress },
                            set: { job.taskReport?.status = $0 })) {
                            Text("In progress").tag(TaskReport.Status.inProgress)
                            Text("Needs attention").tag(TaskReport.Status.needsAttention)
                            Text("Completed").tag(TaskReport.Status.completed)
                        }
                        .pickerStyle(.segmented)
                    }
                }
            }

            if job.isRoutine {
                VStack(alignment: .leading, spacing: 8) {
                    FieldLabel("When")
                    Picker("", selection: $job.kind) {
                        ForEach(BotJob.Kind.routineKinds, id: \.self) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    switch job.kind {
                    case .manual:
                        EmptyView()
                    case .once:
                        DatePicker("Run at", selection: $job.date, in: Date()...)
                    case .hourly:
                        Picker("At minute", selection: minute) {
                            ForEach([0, 15, 30, 45], id: \.self) { Text(String(format: ":%02d", $0)).tag($0) }
                        }
                        .fixedSize()
                    case .interval:
                        intervalControls
                    case .daily, .weekdays:
                        DatePicker("Time", selection: $job.date, displayedComponents: .hourAndMinute)
                    case .weekly:
                        HStack {
                            Picker("Day", selection: $job.weekday) {
                                ForEach(1...7, id: \.self) { Text(Calendar.current.weekdaySymbols[$0 - 1]).tag($0) }
                            }
                            .fixedSize()
                            DatePicker("at", selection: $job.date, displayedComponents: .hourAndMinute)
                        }
                    }
                    if let next = job.nextSlot(after: Date()) {
                        Text("Next run: " + next.formatted(date: .complete, time: .shortened))
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.secondary)
                    }
                }
            } else if job.tracking == nil {
                Text("No time: runs when you press ▶. To run it at a time, make it a routine instead.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondary)
            }

            HStack {
                if !isNew {
                    Button("Delete", role: .destructive) {
                        onDelete()
                        dismiss()
                    }
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isNew ? "Add" : "Done") {
                    job.title = job.title.trimmingCharacters(in: .whitespaces)
                    if job.tracking != nil {
                        if (job.taskReport?.summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            job.taskReport = TaskReport(status: job.taskReport?.status ?? .inProgress,
                                                        summary: TaskReport.brief(job.prompt))
                        }
                        job.tracking?.updatedAt = Date()
                        job.tracking?.latest = .manual
                    }
                    // A rescheduled one-off task should run again; an edited routine starts
                    // from now rather than firing for a time that already passed today.
                    if job.kind == .once, job.date > Date() { job.lastRun = nil }
                    if job.isRoutine { job.createdAt = Date() }
                    onSave(job)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
            }
        }
        .padding(22)
        .frame(width: 500)
        .onChange(of: job.kind) {
            // Switching to "Once" shouldn't leave a time that has already passed.
            if job.kind == .once, job.date <= Date() { job.date = Date().addingTimeInterval(3600) }
            if job.kind == .interval {
                if job.intervalMinutes == nil { job.intervalMinutes = 10 }
                if job.timeZoneID == nil { job.timeZoneID = TimeZone.current.identifier }
            }
        }
        .background(Theme.bg)
    }

    private var intervalControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Every")
                TextField("Minutes", value: Binding(get: { job.intervalMinutes ?? 10 },
                                                     set: { job.intervalMinutes = $0 }), format: .number)
                    .frame(width: 60)
                Text("minutes (1–1440)")
            }
            Toggle("Limit running hours", isOn: Binding(get: { job.runWindow != nil }, set: { enabled in
                job.runWindow = enabled ? .init(startMinute: 600, endMinute: 120) : nil
            }))
            if let window = job.runWindow {
                HStack {
                    DatePicker("From", selection: windowTime(start: true), displayedComponents: .hourAndMinute)
                    DatePicker("Until", selection: windowTime(start: false), displayedComponents: .hourAndMinute)
                }
                .environment(\.timeZone, TimeZone(secondsFromGMT: 0)!)
                Text(window.endMinute < window.startMinute
                     ? "Ends the next day. The end time is excluded."
                     : "The start is included; the end is excluded.")
                    .font(.system(size: 11.5)).foregroundStyle(Theme.secondary)
            }
            TextField("Time zone (e.g. Asia/Shanghai)", text: Binding(
                get: { job.timeZoneID ?? TimeZone.current.identifier }, set: { job.timeZoneID = $0 }))
                .textFieldStyle(.roundedBorder)
            if !job.isValidSchedule {
                Text("Enter 1–1440 minutes, a valid time zone, and different start/end times.")
                    .font(.system(size: 11.5)).foregroundStyle(.red)
            }
        }
    }

    /// These picker dates encode only a wall-clock time, independent of the Mac's time zone.
    private func windowTime(start: Bool) -> Binding<Date> {
        Binding {
            let minute = start ? job.runWindow?.startMinute : job.runWindow?.endMinute
            return Date(timeIntervalSinceReferenceDate: Double(minute ?? 0) * 60)
        } set: { date in
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            let minute = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
            if start { job.runWindow?.startMinute = minute } else { job.runWindow?.endMinute = minute }
        }
    }

    private var minute: Binding<Int> {
        Binding {
            Calendar.current.component(.minute, from: job.date)
        } set: { m in
            job.date = Calendar.current.date(bySetting: .minute, value: m, of: job.date) ?? job.date
        }
    }
}
