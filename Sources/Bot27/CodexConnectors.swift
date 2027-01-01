import Foundation
import Darwin

/// Uses Codex's authenticated Apps runtime; Bot27 never reads or copies OAuth tokens.
enum CodexConnectors {
    static let gmailID = "codex_gmail"
    static let gmailAppID = "connector_2128aebfecb84f64a069897515042a44"
    static let toolPrefix = "mcp__codex_apps__gmail__"
    static let setupURL = URL(string: "https://chatgpt.com/apps/gmail/\(gmailAppID)")!

    static let calendarID = "codex_google_calendar"
    static let calendarAppID = "connector_947e0d954944416db111db556030eea6"
    static let calendarPrefix = "mcp__codex_apps__google_calendar__"
    static let calendarURL = URL(string: "https://chatgpt.com/apps/google-calendar/\(calendarAppID)")!
    static let calendarTools: Set<String> = ["list_calendars", "search_events", "read_event", "batch_read_event", "get_availability"]

    static func calendar(status: String, tools: [String] = []) -> Connector {
        Connector(id: calendarID, name: "Google Calendar", status: status,
                  tools: tools.map { calendarPrefix + $0 }, codexAppID: calendarAppID)
    }

    /// Explicit allowlist: newly added Gmail tools remain off until reviewed.
    static let allowedTools: Set<String> = [
        "get_profile", "list_labels", "list_drafts", "search_emails", "search_email_ids",
        "read_email", "read_email_thread", "batch_read_email", "batch_read_email_threads",
        "read_attachment", "create_draft", "update_draft",
    ]

    static func gmail(status: String, tools: [String] = []) -> Connector {
        Connector(id: gmailID, name: "Gmail", status: status,
                  tools: tools.map { toolPrefix + $0 }, codexAppID: gmailAppID)
    }

    /// Per-run configuration. Keep every other app off and deny new tools by default.
    static func arguments(for connectors: [Connector]) -> [String] {
        let apps = connectors.filter {
            $0.isConnected && (($0.id == gmailID && $0.codexAppID == gmailAppID) ||
                               ($0.id == calendarID && $0.codexAppID == calendarAppID))
        }
        var settings = ["features.apps=\(!apps.isEmpty)", "apps._default.enabled=false"]
        for app in apps {
            guard let id = app.codexAppID else { continue }
            let prefix = "apps.\(id)"
            settings += ["\(prefix).enabled=true", "\(prefix).default_tools_enabled=false",
                         "\(prefix).default_tools_approval_mode=\"prompt\""]
            for tool in Set(app.allowedTools.map(Connector.shortName)).sorted() {
                // Apps policy accepts the public tool title (`search_emails`), as well as
                // the raw MCP name (`gmail.search_emails`). Use titles to avoid dotted CLI keys.
                settings += ["\(prefix).tools.\(tool).enabled=true",
                             "\(prefix).tools.\(tool).approval_mode=\"approve\""]
            }
        }
        return settings.flatMap { ["-c", $0] }
    }

    static func statusText(_ connector: Connector) -> String {
        let name = connector.name
        switch connector.status {
        case "cli-missing": return "Install Codex or set its CLI path in Settings."
        case "checking": return "Checking your ChatGPT \(name) connection…"
        case "unavailable": return "Couldn't check \(name). Check your Codex login and network, update Codex if needed, then press Refresh."
        case "disabled": return "\(name) tools are unavailable. Check your ChatGPT app permissions, then press Refresh."
        default: return "Connect \(name) in ChatGPT using the same account as Codex, then press Refresh."
        }
    }

    /// One bounded stdio session. Keep the metadata and ID-only paths separate from model turns.
    typealias RPC = (String, [String: Any]) async throws -> [String: Any]
    static func session<T>(path: String, apps: [Connector], timeout: TimeInterval,
                                   run: (RPC) async throws -> T) async -> T? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        process.arguments = ["app-server", "-c", "features.plugins=false"]
            + arguments(for: apps)
        process.environment = CLIEnvironment.make()
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        func send(_ id: Int?, _ method: String, _ params: [String: Any] = [:]) throws {
            var request: [String: Any] = ["method": method, "params": params]
            if let id { request["id"] = id }
            var data = try JSONSerialization.data(withJSONObject: request)
            data.append(10)
            try input.fileHandleForWriting.write(contentsOf: data)
        }

        return await withTaskCancellationHandler {
            do {
                guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else {
                    return nil
                }
                try Task.checkCancellation()
                try process.run()
                let watchdog = Task.detached {
                    try? await Task.sleep(for: .seconds(timeout))
                    if !Task.isCancelled, process.isRunning { process.terminate() }
                }
                defer {
                    watchdog.cancel()
                    try? input.fileHandleForWriting.close()
                    if process.isRunning { process.terminate() }
                }
                try Task.checkCancellation()
                try send(1, "initialize", ["clientInfo": ["name": "bot27", "version": "1.0"],
                                           "capabilities": ["experimentalApi": true, "explicitGatewayOauth": true]])
                var lines = output.fileHandleForReading.bytes.lines.makeAsyncIterator()
                var expectedID = 1
                func receive() async throws -> [String: Any] {
                    while let line = try await lines.next() {
                        try Task.checkCancellation()
                        guard let response = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                              response["id"] as? Int == expectedID else { continue }
                        guard response["method"] == nil,
                              response["error"] == nil, let result = response["result"] as? [String: Any]
                        else { throw URLError(.badServerResponse) }
                        return result
                    }
                    throw URLError(.networkConnectionLost)
                }
                _ = try await receive()
                try send(nil, "initialized")
                return try await run { method, params in
                    try Task.checkCancellation()
                    expectedID += 1
                    try send(expectedID, method, params)
                    return try await receive()
                }
            } catch { return nil }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }

    /// Metadata only. Never reuse cached access after a failed refresh.
    static func discover(custom: String, timeout: TimeInterval = 30) async -> [Connector] {
        let apps = [gmail(status: "connected", tools: allowedTools.sorted()),
                    calendar(status: "connected", tools: calendarTools.sorted())]
        func unavailable(_ state: String) -> [Connector] {
            [gmail(status: state), calendar(status: state)]
        }
        guard let path = CodexCLI.locate(custom: custom) else { return unavailable("cli-missing") }
        return await session(path: path, apps: apps, timeout: timeout) { rpc in
            let result = try await rpc("app/installed", ["forceRefresh": true])
            guard let installed = result["apps"] as? [[String: Any]] else { throw URLError(.badServerResponse) }
            var found = [Connector]()
            for app in apps {
                guard let id = app.codexAppID else { continue }
                var entry = app
                entry.tools = []
                entry.status = "needs-auth"
                if let item = installed.first(where: { $0["id"] as? String == id }) {
                    entry.status = "disabled"
                    if item["enabled"] as? Bool == true, item["callable"] as? Bool == true {
                        entry.status = "unavailable"
                        let data = try? await rpc("app/read", ["appIds": [id], "includeTools": true])
                        if let details = data?["apps"] as? [[String: Any]],
                           let detail = details.first(where: { $0["id"] as? String == id }),
                           let summaries = detail["toolSummaries"] as? [[String: Any]] {
                            let enabled = summaries.filter { $0["isEnabled"] as? Bool != false }.compactMap { $0["name"] as? String }
                            entry.tools = app.tools.filter { enabled.contains(Connector.shortName($0)) }
                            entry.status = entry.tools.isEmpty ? "disabled" : "connected"
                        }
                    }
                }
                found.append(entry)
            }
            return found
        } ?? unavailable("unavailable")
    }

    /// No turn/start, model, or message reads. Never treat a failed or partial search as an empty inbox.
    static func searchIDs(custom: String, queries: [String], timeout: TimeInterval = 45) async -> [String: Set<String>]? {
        guard let path = CodexCLI.locate(custom: custom), !queries.isEmpty else { return nil }
        return await session(path: path, apps: [gmail(status: "connected", tools: ["search_email_ids"])], timeout: timeout) { rpc in
            let started = try await rpc("thread/start", ["ephemeral": true, "sandbox": "read-only"])
            guard let thread = started["thread"] as? [String: Any], let id = thread["id"] as? String else {
                throw URLError(.badServerResponse)
            }
            var results = [String: Set<String>]()
            for query in Set(queries) {
                var ids = Set<String>(), tokens = Set<String>()
                var args: [String: Any] = ["query": query, "max_results": 100]
                while true {
                    let result = try await rpc("mcpServer/tool/call", [
                        "threadId": id, "server": "codex_apps", "tool": "gmail.search_email_ids", "arguments": args
                    ])
                    guard result["isError"] as? Bool != true,
                          let data = result["structuredContent"] as? [String: Any],
                          let page = data["message_ids"] as? [String], page.count <= 100,
                          page.allSatisfy({ $0.wholeMatch(of: #/[a-zA-Z0-9_-]{6,100}/#) != nil })
                    else { throw URLError(.badServerResponse) }
                    ids.formUnion(page)
                    guard let next = data["next_page_token"], !(next is NSNull) else { break }
                    guard let token = next as? String, tokens.count < 9, tokens.insert(token).inserted
                    else { throw URLError(.badServerResponse) }
                    if token.isEmpty { break }
                    args["next_page_token"] = token
                }
                results[query] = ids
            }
            return results
        }
    }
}
