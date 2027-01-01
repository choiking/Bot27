import Foundation

/// Control messages only. No user input, model turn, or access to another provider's account.
enum ClaudeGmail {
    static let connectorID = "claude_ai_Gmail"
    static let tool = "mcp__claude_ai_Gmail__search_threads"
    private static let pageSize = 50
    private static let invalid = URLError(.badServerResponse)

    static func searchIDs(custom: String, queries: Set<MailQuery>,
                          timeout: TimeInterval = 45) async -> [String: Set<String>]? {
        guard !queries.isEmpty, let path = ClaudeCLI.locate(custom: custom) else { return nil }
        return await ClaudeReadSession.run(path: path, server: "claude.ai Gmail", tool: tool, timeout: timeout) { call in
            var results = [String: Set<String>]()
            for query in queries {
                var ids = Set<String>(), tokens = Set<String>()
                var args: [String: Any] = ["query": query.text, "pageSize": pageSize, "view": "THREAD_VIEW_METADATA_ONLY"]
                while true {
                    let page = try await call(args)
                    ids.formUnion(try messageIDs(page, query: query))
                    guard let next = page["nextPageToken"] else { break }
                    guard let token = next as? String, !token.isEmpty, tokens.count < 19,
                          tokens.insert(token).inserted else { throw invalid }
                    args["pageToken"] = token
                }
                results[query.text] = ids
            }
            return results
        }
    }

    /// Gmail returns matching conversations with surrounding messages. Keep only incoming
    /// message IDs in this window, so a second reply in a seen thread remains detectable.
    private static func messageIDs(_ page: [String: Any], query: MailQuery) throws -> Set<String> {
        // An empty response is encoded as {}. Empty intermediate pages can have a token.
        let allowed: Set<String> = ["threads", "nextPageToken", "resultCountEstimate", "omittedContent"]
        guard Set(page.keys).isSubset(of: allowed) else { throw invalid }
        if page["threads"] == nil { return [] }
        guard let threads = page["threads"] as? [[String: Any]], threads.count <= pageSize else { throw invalid }
        var ids = Set<String>()
        let excluded: Set<String> = ["SENT", "DRAFT", "SPAM", "TRASH"]
        let timestamp = ISO8601DateFormatter()
        for thread in threads {
            guard let messages = thread["messages"] as? [[String: Any]], !messages.isEmpty else { throw invalid }
            for message in messages {
                guard let id = message["id"] as? String, id.wholeMatch(of: #/[a-zA-Z0-9_-]{6,100}/#) != nil
                else { throw invalid }
                let seconds: Int
                if let raw = message["internalDate"] as? String, let milliseconds = Int(raw) {
                    seconds = milliseconds / 1000
                } else if let raw = message["date"] as? String, let date = timestamp.date(from: raw) {
                    seconds = Int(date.timeIntervalSince1970)
                } else { throw invalid }
                guard seconds >= query.after, seconds < query.before else { continue }
                let labels = Set(message["labelIds"] as? [String] ?? [])
                if !labels.isDisjoint(with: excluded) { continue }
                if query.inbox && (!labels.contains("INBOX") || labels.contains("CATEGORY_PROMOTIONS")
                                    || labels.contains("CATEGORY_SOCIAL")) { continue }
                if let expected = query.sender {
                    guard let sender = message["sender"] as? String else { throw invalid }
                    let address = sender.split(separator: "<").last.map(String.init) ?? sender
                    if address.trimmingCharacters(in: CharacterSet(charactersIn: "> ")).lowercased() != expected.lowercased() {
                        continue
                    }
                }
                ids.insert(id)
            }
        }
        return ids
    }
}
