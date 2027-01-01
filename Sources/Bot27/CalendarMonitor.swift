import Foundation

extension Connector {
    var isGoogleCalendar: Bool {
        switch provider {
        case .gpt: return id == CodexConnectors.calendarID && codexAppID == CodexConnectors.calendarAppID
        case .claude: return id == CalendarReader.claudeID
        }
    }

    var canReadCalendar: Bool {
        guard isGoogleCalendar, isConnected else { return false }
        let tool = provider == .gpt ? CodexConnectors.calendarPrefix + "search_events" : CalendarReader.claudeTool
        return allowedTools.contains(tool)
    }

    var canEnable: Bool {
        if isGmail { return mailReader != nil }
        if isGoogleCalendar { return canReadCalendar }
        return isConnected
    }

    var connectionURL: URL {
        if provider == .claude { return URL(string: "https://claude.ai/settings/connectors")! }
        return isGoogleCalendar ? CodexConnectors.calendarURL : CodexConnectors.setupURL
    }

    static func dataSources(for provider: AppConfig.Provider, in catalog: [Connector]) -> [Connector] {
        let available = catalog.filter { $0.provider == provider }
        let mail = available.first(where: \.isGmail) ?? (provider == .gpt
            ? CodexConnectors.gmail(status: "unavailable")
            : Connector(id: ClaudeGmail.connectorID, name: "Gmail", status: "unavailable", tools: []))
        let calendar = available.first(where: \.isGoogleCalendar) ?? (provider == .gpt
            ? CodexConnectors.calendar(status: "unavailable")
            : Connector(id: CalendarReader.claudeID, name: "Google Calendar", status: "unavailable", tools: []))
        return [mail, calendar]
    }
}

struct CalendarEvent: Equatable {
    let id: String
    let title: String
    let start: Date

    // Ignore declined invitations, cancellations and all-day dates. Only keep
    // the fields needed for a reminder, never the description or attendee list.
    init?(_ row: [String: Any]) {
        let guests = row["attendees"] as? [[String: Any]] ?? []
        guard let id = row["id"] as? String, !id.isEmpty, id.count <= 1024,
              row["status"] as? String != "cancelled",
              row["my_response_status"] as? String != "declined",
              !guests.contains(where: {
                  ($0["self"] as? Bool == true || $0["is_self"] as? Bool == true) &&
                      ($0["responseStatus"] as? String ?? $0["response_status"] as? String) == "declined"
              }),
              row["start_date"] as? String == nil,
              let stamp = row["start"] as? String ?? (row["start"] as? [String: Any])?["dateTime"] as? String,
              let date = (try? Date(stamp, strategy: .iso8601)) ??
                (try? Date(stamp, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
        else { return nil }
        self.id = id
        start = date
        let text = row["summary"] as? String ?? row["display_title"] as? String ?? ""
        title = text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(120).description
    }
}

/// Presence records explicit consent, separate from legacy chat-only connections.
struct CalendarProgress: Codable, Equatable {
    static let notice = "calendar-reminder"
    let connectorID: String
    var lastCheck: Date?
    var retryAfter: Date?
    var delivered: [String: Date] = [:]

    mutating func reminders(_ events: [CalendarEvent], now: Date, through: Date,
                            locale: Locale = .current) -> String? {
        retryAfter = nil
        lastCheck = now
        delivered = delivered.filter { $0.value > now }
        let chinese = locale.language.languageCode?.identifier == "zh"
        let clock = DateFormatter()
        clock.locale = locale
        clock.timeStyle = .short
        var lines: [String] = []
        for event in events.sorted(by: { $0.start < $1.start }) where event.start > now && event.start <= through {
            guard delivered[event.id] != event.start else { continue }
            delivered[event.id] = event.start
            let title = event.title.isEmpty ? (chinese ? "日程" : "Event") : event.title
            clock.dateStyle = Calendar.current.isDate(event.start, inSameDayAs: now) ? .none : .medium
            let time = clock.string(from: event.start)
            lines.append(chinese ? "「\(title)」将在 \(time) 开始。" : "\(title) starts at \(time).")
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }
}

extension ProactivitySettings {
    var calendarIntervalMinutes: Int { frequency == .auto ? 5 : frequency.rawValue }

    // With a long interval, also cover events due before the next check.
    var calendarWindowMinutes: Int { max(calendarIntervalMinutes, level.calendarLeadMinutes) }
}

struct CalendarPlan {
    let now: Date
    let through: Date

    init?(_ preferences: ProactivitySettings, progress: CalendarProgress, now: Date, calendar: Calendar = .current) {
        let interval = preferences.calendarIntervalMinutes
        guard (8..<22).contains(calendar.component(.hour, from: now)),
              (progress.retryAfter ?? .distantPast) <= now,
              (progress.lastCheck ?? .distantPast).addingTimeInterval(Double(interval * 60)) <= now else { return nil }
        self.now = now
        through = now.addingTimeInterval(Double(preferences.calendarWindowMinutes * 60))
    }
}

enum CalendarReader {
    static let claudeID = "claude_ai_Google_Calendar"
    static let claudeTool = "mcp__claude_ai_Google_Calendar__list_events"
    private static let invalid = URLError(.badServerResponse)

    static func events(_ plan: CalendarPlan, source: Connector, config: AppConfig) async -> [CalendarEvent]? {
        guard source.provider == config.provider, source.canReadCalendar else { return nil }
        let start = plan.now.ISO8601Format(), end = plan.through.ISO8601Format()
        switch source.provider {
        case .gpt:
            guard let path = CodexCLI.locate(custom: config.codexPath) else { return nil }
            let reader = CodexConnectors.calendar(status: "connected", tools: ["search_events"])
            return await CodexConnectors.session(path: path, apps: [reader], timeout: 45) { rpc in
                let result = try await rpc("thread/start", ["ephemeral": true, "sandbox": "read-only"])
                guard let thread = result["thread"] as? [String: Any], let id = thread["id"] as? String else { throw invalid }
                return try await pages(["calendar_id": "primary", "time_min": start, "time_max": end,
                                        "timezone_str": "UTC", "max_results": 100], claude: false) { args in
                    let response = try await rpc("mcpServer/tool/call", [
                        "threadId": id, "server": "codex_apps", "tool": "google_calendar.search_events", "arguments": args
                    ])
                    guard response["isError"] as? Bool != true,
                          let page = response["structuredContent"] as? [String: Any] else { throw invalid }
                    return page
                }
            }
        case .claude:
            guard let path = ClaudeCLI.locate(custom: config.claudePath) else { return nil }
            return await ClaudeReadSession.run(path: path, server: "claude.ai Google Calendar",
                                               tool: claudeTool, timeout: 45) { call in
                try await pages(["calendarId": "primary", "timeMin": start, "timeMax": end],
                                claude: true, call: call)
            }
        }
    }

    private static func pages(_ arguments: [String: Any], claude: Bool,
                              call: ([String: Any]) async throws -> [String: Any]) async throws -> [CalendarEvent] {
        var args = arguments, tokens = Set<String>(), events = [CalendarEvent]()
        while true {
            let page = try await call(args)
            guard let rows = (page["events"] ?? page["items"]) as? [[String: Any]] else {
                if claude && page.isEmpty { return events }
                throw invalid
            }
            events += rows.compactMap(CalendarEvent.init)
            guard let next = page[claude ? "nextPageToken" : "next_page_token"], !(next is NSNull) else { return events }
            guard let token = next as? String, tokens.count < 9, tokens.insert(token).inserted else { throw invalid }
            if token.isEmpty { return events }
            args[claude ? "pageToken" : "next_page_token"] = token
        }
    }
}
