import SwiftUI

struct SettingsView: View {
    @AppStorage("provider") private var provider = AppConfig.Provider.claude.rawValue
    @AppStorage("claudeModel") private var claudeModel = AppConfig.defaultClaudeModel
    @AppStorage("claudeReasoningEffort") private var claudeReasoningEffort = ""
    @AppStorage("claudePath") private var claudePath = ""
    @AppStorage("gptModel") private var gptModel = AppConfig.defaultGPTModel
    @AppStorage("gptReasoningEffort") private var gptReasoningEffort = ""
    @ObservedObject private var modelCatalog = ModelCatalog.shared
    @AppStorage("codexPath") private var codexPath = ""
    @AppStorage("systemPrompt") private var systemPrompt = AppConfig.defaultSystemPrompt

    var body: some View {
        Form {
            Section {
                Picker("New bots use", selection: $provider) {
                    ForEach(AppConfig.Provider.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
                }
            } footer: {
                Text("Each bot keeps its own model; change it in Edit Bot.")
                    .foregroundStyle(.secondary)
            }

            if provider == AppConfig.Provider.claude.rawValue {
                Section {
                    CatalogModelPicker(provider: .claude, selection: $claudeModel)
                    ReasoningPicker(title: "Default reasoning effort", provider: .claude, model: claudeModel,
                                    selection: $claudeReasoningEffort)
                    TextField("CLI path", text: $claudePath, prompt: Text(ClaudeCLI.locate(custom: "") ?? "Not found"))
                    if let found = ClaudeCLI.locate(custom: claudePath) {
                        Label(found, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .font(.system(size: 12))
                    } else {
                        Label("Claude Code CLI not found", systemImage: "xmark.circle.fill")
                            .foregroundStyle(.red)
                            .font(.system(size: 12))
                    }
                } header: {
                    Text("Claude")
                } footer: {
                    Text("Replies come from the Claude Code CLI on this Mac, using the account you're signed in with. Run `claude` in Terminal once to sign in.")
                        .foregroundStyle(.secondary)
                }
            } else if provider == AppConfig.Provider.gpt.rawValue {
                Section {
                    CatalogModelPicker(provider: .gpt, selection: $gptModel)
                    ReasoningPicker(title: "Default reasoning effort", provider: .gpt, model: gptModel,
                                    selection: $gptReasoningEffort)
                    TextField("CLI path", text: $codexPath, prompt: Text(CodexCLI.locate(custom: "") ?? "Not found"))
                    if let found = CodexCLI.locate(custom: codexPath) {
                        Label(found, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .font(.system(size: 12))
                    } else {
                        Label("Codex CLI not found", systemImage: "xmark.circle.fill")
                            .foregroundStyle(.red)
                            .font(.system(size: 12))
                    }
                    if let runtime = NativeBrowser.locate() {
                        Label("OpenAI browser runtime available", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green).font(.system(size: 12))
                        Text(runtime.manifest.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    } else {
                        Text("For GPT browser use, open ChatGPT and enable Computer Use. Claude Code is not required.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("GPT")
                } footer: {
                    Text("Replies come from the Codex CLI on this Mac, using your ChatGPT login. Run `codex login` in Terminal once to sign in. Connect Gmail or Google Calendar in ChatGPT using that same account, then enable each source in Edit Bot → Proactivity → Data sources. GPT replies arrive whole rather than word by word.")
                        .foregroundStyle(.secondary)
                }
            }

            ModelCatalogStatus()

            NotificationSettings()

            SessionSettings()

            ComputerUseSettings()

            Section("System Prompt") {
                TextEditor(text: $systemPrompt)
                    .font(.system(size: 13))
                    .frame(height: 90)
                Button("Reset to Default") { systemPrompt = AppConfig.defaultSystemPrompt }
            }
        }
        .task(id: claudePath + "|" + codexPath) {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            modelCatalog.refreshIfNeeded()
        }
        .formStyle(.grouped)
        .frame(width: 540, height: 620)
    }
}

/// The macOS permissions computer use needs, with their live status.
struct ComputerUseSettings: View {
    @State private var screen = ComputerPermissions.screenRecording
    @State private var accessibility = ComputerPermissions.accessibility
    private let timer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        Section {
            PermissionRow(icon: "display", title: "Screen Recording",
                          detail: "Lets Bot27 see the screen for bots with computer use.",
                          granted: screen,
                          pane: "Privacy_ScreenCapture")
            PermissionRow(icon: "cursorarrow.rays", title: "Accessibility",
                          detail: "Lets Bot27 click and type for bots with computer use.",
                          granted: accessibility,
                          pane: "Privacy_Accessibility")
            HStack {
                if !screen {
                    Text("macOS applies Screen Recording after Bot27 reopens.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if !screen {
                    Button("Reopen Bot27", action: relaunch)
                }
                Button {
                    ComputerPermissions.request()
                    refresh()
                } label: {
                    Label("Check again", systemImage: "arrow.clockwise")
                }
            }
        } header: {
            Text("Computer Use")
        } footer: {
            Text("Permissions are managed by macOS. Computer use stays off until you turn it on for a bot.")
                .foregroundStyle(.secondary)
        }
        .onReceive(timer) { _ in refresh() }
    }

    private func refresh() {
        screen = ComputerPermissions.screenRecording
        accessibility = ComputerPermissions.accessibility
    }

    private func relaunch() {
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = ["-n", Bundle.main.bundlePath]
        try? open.run()
        NSApp.terminate(nil)
    }
}

private struct PermissionRow: View {
    let icon: String
    let title: String
    let detail: String
    let granted: Bool
    let pane: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            Spacer()
            Label(granted ? "Granted" : "Not granted",
                  systemImage: granted ? "checkmark.circle" : "exclamationmark.circle")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(granted ? Color.green : Color.orange)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill((granted ? Color.green : Color.orange).opacity(0.12)))
            Button("Manage") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
            }
        }
        .padding(.vertical, 2)
    }
}

struct SessionSettings: View {
    @AppStorage("dreaming") private var dreaming = false

    var body: some View {
        Section {
            Toggle("Dream every night at 3:00", isOn: $dreaming)
        } header: {
            Text("Memory")
        } footer: {
            Text("Each bot keeps one ongoing chat; long chats are summarized instead of cut off. Main-chat messages are saved automatically by date in memory/, with missing notes recovered on startup. Every chat reads today's and yesterday's notes, and bots can search older ones. Routines run separately, without MEMORY.md. Dreaming reviews daily notes while Bot27 is running and moves lasting facts into MEMORY.md; missed runs catch up when the app opens.")
                .foregroundStyle(.secondary)
        }
    }
}

struct NotificationSettings: View {
    @AppStorage("notifyEnabled") private var enabled = true
    @AppStorage("notifyPreview") private var preview = true
    @ObservedObject private var notifier = Notifier.shared

    var body: some View {
        Section {
            Toggle("Notify me about new replies", isOn: $enabled)
                .onChange(of: enabled) { if enabled { notifier.requestPermission() } }
            Toggle("Show message preview", isOn: $preview)
                .disabled(!enabled)
            HStack {
                switch notifier.status {
                case .authorized, .provisional:
                    Label("Allowed by macOS", systemImage: "checkmark.circle").foregroundStyle(.green)
                case .denied:
                    Label("Turned off for Bot27 in System Settings", systemImage: "exclamationmark.circle")
                        .foregroundStyle(.orange)
                default:
                    Label("Not set up yet", systemImage: "questionmark.circle").foregroundStyle(.secondary)
                }
                Spacer()
                if notifier.status == .denied {
                    Button("Open Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=com.bot27.app")!)
                    }
                } else if notifier.status == .notDetermined {
                    Button("Allow") { notifier.requestPermission() }
                } else {
                    Button("Send Test") { notifier.sendTest() }
                }
            }
            .font(.system(size: 12))
        } header: {
            Text("Notifications")
        } footer: {
            Text("You're notified when a bot replies and you aren't looking at it. The Dock icon shows how many bots have unread replies.")
                .foregroundStyle(.secondary)
        }
        .onAppear { notifier.refreshStatus() }
    }
}
