import SwiftUI

struct ProactivityView: View {
    @EnvironmentObject private var store: ChatStore
    @Binding var bot: Bot
    @AppStorage("notifyEnabled") private var notificationsEnabled = true

    // Only present sources that can produce automatic updates. Keep the row
    // visible when signed out so the user can still revoke an existing grant.
    private var sources: [Connector] {
        Connector.dataSources(for: bot.modelChoice.provider, in: store.connectors)
    }

    private var levelDescription: String {
        let level = bot.preferences.level
        guard bot.activeCalendarID != nil else { return level.description }
        let calendar = "Look ahead \(bot.preferences.calendarWindowMinutes) minutes for events."
        return bot.mailSettings == nil ? calendar : level.description + " " + calendar
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    FieldLabel("Data sources")
                    Spacer()
                    Button { store.refreshConnectors() } label: {
                        Image(systemName: "arrow.clockwise").font(.system(size: 12))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.secondary)
                    .accessibilityLabel("Refresh data sources")
                }
                VStack(spacing: 10) {
                    ForEach(sources) { source in
                        if source.id != sources.first?.id { Divider() }
                        sourceRow(source)
                    }
                }
                .whiteField(padding: 12)
            }

            VStack(alignment: .leading, spacing: 7) {
                FieldLabel("Proactivity level")
                VStack(alignment: .leading, spacing: 9) {
                    Picker("Proactivity level", selection: $bot.preferences.level) {
                        ForEach(ProactivitySettings.Level.allCases, id: \.self) { level in
                            Text(level.rawValue.capitalized).tag(level)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    Text(levelDescription)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .whiteField(padding: 12)
            }

            VStack(alignment: .leading, spacing: 5) {
                Toggle("Proactive check-ins", isOn: $bot.checkInsEnabled)
                    .toggleStyle(.switch).controlSize(.small)
                let level = bot.preferences.level
                Text("Use this bot’s model \(level.reviewHours == 1 ? "hourly" : "every \(level.reviewHours) hours") to review recent chats, saved preferences and open tasks. Up to \(level.checkInLimit) \(level.checkInLimit == 1 ? "message" : "messages") a day.")
                    .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if bot.checkInsEnabled && !notificationsEnabled {
                    Text("Chat only. Turn on Notifications in Bot27 Settings for desktop alerts.")
                        .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                Toggle("Automatically track tasks", isOn: $bot.preferences.tracksTasks)
                    .toggleStyle(.switch).controlSize(.small)
                Text("Find to-dos in chat and enabled Gmail checks, update progress and mark resolved items complete. Press ▶ on any task to check or advance it in chat.")
                    .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            FrequencyTuner(settings: $bot.preferences,
                           canProbe: sources.allSatisfy { !$0.isGmail || !bot.monitors($0) || !$0.isConnected || $0.canProbeGmail })
        }
    }

    private func sourceRow(_ source: Connector) -> some View {
        HStack(spacing: 10) {
            Image(systemName: source.isGoogleCalendar ? "calendar" : "envelope")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.text)
                .frame(width: 32, height: 32)
                .background(RoundedRectangle(cornerRadius: 8).fill(Theme.chip))
            VStack(alignment: .leading, spacing: 2) {
                Text(source.name).font(.system(size: 13, weight: .medium))
                if source.status == "checking" {
                    Text("Checking connection…").foregroundStyle(Theme.secondary)
                } else if !source.isConnected {
                    Link(source.provider == .gpt ? "Connect in ChatGPT" : "Connect in Claude",
                         destination: source.connectionURL)
                } else if !source.canEnable {
                    Text("\(source.name) search unavailable").foregroundStyle(Theme.warning)
                } else if source.isGoogleCalendar && bot.calendarProgress?.retryAfter != nil {
                    Text("Couldn’t check calendar. Will retry automatically.").foregroundStyle(Theme.warning)
                } else if source.isGoogleCalendar {
                    Text("Reminders for events on your primary calendar.")
                        .foregroundStyle(Theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(source.canDraft ? "Read mail, draft on request and flag updates." : "Read mail and flag updates.")
                        .foregroundStyle(Theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.system(size: 11.5))
            Spacer(minLength: 4)
            Toggle(source.name, isOn: Binding(get: { bot.monitors(source) },
                                              set: { bot.setConnection(source, enabled: $0) }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(!bot.monitors(source) && !source.canEnable)
        }
    }
}

private struct FrequencyTuner: View {
    @Binding var settings: ProactivitySettings
    let canProbe: Bool

    var body: some View {
        let options = settings.frequencies(canProbe: canProbe)
        VStack(alignment: .leading, spacing: 7) {
            FieldLabel("Data check frequency")
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Check for updates")
                        .font(.system(size: 13))
                    Spacer()
                    Picker("Data check frequency", selection: $settings.frequency) {
                        ForEach(options, id: \.self) { option in
                            Text(option.label).tag(option)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                }
                Slider(value: Binding(
                    get: { Double(options.firstIndex(of: settings.frequency) ?? 0) },
                    set: { settings.frequency = options[Int($0.rounded())] }
                ), in: 0...Double(options.count - 1), step: 1)
                .accessibilityLabel("Data check frequency")
                .accessibilityValue(settings.frequency.label)
                HStack {
                    Text("Auto")
                    Spacer()
                    Text("4 hours")
                }
                .font(.system(size: 11))
                .foregroundStyle(Theme.secondary)
                if !canProbe && settings.frequency.needsProbe {
                    Text("Gmail checks paused. Choose Automatic or an hourly interval for this connection.")
                        .font(.system(size: 12)).foregroundStyle(Theme.warning)
                }
            }
            .whiteField(padding: 12)
        }
    }
}
