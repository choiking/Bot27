import Foundation
import Darwin

/// One hosted, read-only tool per session. No model turn or chat history.
enum ClaudeReadSession {
    typealias Call = ([String: Any]) async throws -> [String: Any]
    private static let invalid = URLError(.badServerResponse)

    static func run<T>(path: String, server: String, tool: String, timeout: TimeInterval,
                       body: (Call) async throws -> T) async -> T? {
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        process.arguments = ["-p", "--input-format", "stream-json", "--output-format", "stream-json",
                             "--verbose", "--no-chrome", "--tools", "", "--setting-sources", "",
                             "--permission-mode", "dontAsk", "--allowedTools", tool, "--no-session-persistence"]
        var env = CLIEnvironment.make()
        env["CLAUDE_CODE_DISABLE_CLAUDE_MDS"] = "1"
        env["MCP_CONNECTION_NONBLOCKING"] = "0"
        process.environment = env
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let writer = input.fileHandleForWriting
        @Sendable func stop() {
            guard process.isRunning else { return }
            let pid = process.processIdentifier
            _ = kill(getpgid(pid) == pid ? -pid : pid, SIGKILL)
        }
        return await withTaskCancellationHandler {
            do {
                guard fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else { return nil }
                try Task.checkCancellation()
                try process.run()
                let watchdog = Task.detached {
                    do { try await Task.sleep(for: .seconds(timeout)) } catch { return }
                    stop()
                }
                defer {
                    watchdog.cancel()
                    try? writer.close()
                    if process.isRunning { process.terminate() }
                }

                var lines = output.fileHandleForReading.bytes.lines.makeAsyncIterator()
                func control(_ request: [String: Any]) async throws -> [String: Any] {
                    try Task.checkCancellation()
                    let id = UUID().uuidString
                    let frame: [String: Any] = ["type": "control_request", "request_id": id, "request": request]
                    var data = try JSONSerialization.data(withJSONObject: frame)
                    data.append(10)
                    try writer.write(contentsOf: data)
                    while let line = try await lines.next() {
                        try Task.checkCancellation()
                        guard line.utf8.count <= 8_000_000,
                              let event = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                              event["type"] as? String != "control_request" else { throw invalid }
                        guard event["type"] as? String == "control_response",
                              let response = event["response"] as? [String: Any],
                              response["request_id"] as? String == id else { continue }
                        guard response["subtype"] as? String == "success",
                              let result = response["response"] as? [String: Any] else { throw invalid }
                        return result
                    }
                    throw invalid
                }

                _ = try await control(["subtype": "initialize", "hooks": [:]])
                // The account's hosted servers can still be loading at initialization.
                for attempt in 0...10 {
                    let status = try await control(["subtype": "mcp_status"])
                    guard let servers = status["mcpServers"] as? [[String: Any]] else { throw invalid }
                    let hosted = servers.first { $0["name"] as? String == server }
                    if hosted == nil || hosted?["status"] as? String == "pending" {
                        guard attempt < 10 else { throw invalid }
                        try await Task.sleep(for: .seconds(1))
                        continue
                    }
                    guard hosted?["status"] as? String == "connected",
                          let tools = hosted?["tools"] as? [[String: Any]],
                          let search = tools.first(where: { $0["name"] as? String == Connector.shortName(tool) }),
                          let annotations = search["annotations"] as? [String: Any],
                          annotations["readOnly"] as? Bool == true else { throw invalid }
                    break
                }

                return try await body { args in
                    let result = try await control(["subtype": "mcp_call", "tool": tool, "arguments": args,
                                                    "check_permissions": true, "result_not_for_model": true])
                    guard result["isError"] as? Bool != true,
                          let page = result["structuredContent"] as? [String: Any] else { throw invalid }
                    return page
                }
            } catch { return nil }
        } onCancel: { stop() }
    }

}
