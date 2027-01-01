import Foundation

extension MailChecks {
    static func checkProactiveReviews(folder: URL, calendar: Calendar) async throws {
        let now = Date(timeIntervalSince1970: 9 * 3600)
        let before = now.addingTimeInterval(-1200)
        var bot = Bot(name: "Offline", instructions: "", shape: 0, color: 0)
        let gmail = CodexConnectors.gmail(status: "connected", tools: ["search_email_ids"])
        bot.provider = "gpt"
        bot.model = "fixture"
        bot.connections = [gmail.id]
        var old = bot
        old.setConnection(gmail, enabled: true)
        old.migrateCheckIns()
        precondition(old.checkInsEnabled)
        old.setConnection(gmail, enabled: false)
        precondition(old.checkInsEnabled)
        old.checkInsEnabled = false
        old.migrateCheckIns()
        precondition(!old.checkInsEnabled)
        bot.migrateCheckIns()
        precondition(!bot.checkInsEnabled)
        bot.connections = nil
        var progress = CheckInProgress()
        precondition(!progress.due(bot, now: now, calendar: calendar))
        bot.checkInsEnabled = true
        precondition(CheckInPlan(bot: bot, now: now, userNotes: []) == nil)
        let user = Message(role: .user, content: "周五前准备好报销材料", date: before)
        bot.messages = [
            Message(role: .user, content: "routine instruction", date: before, job: "routine"),
            Message(role: .assistant, content: "routine output", date: before),
            user,
            Message(role: .assistant, content: "先核对金额", date: before),
            Message(role: .assistant, content: "disabled Gmail notice", date: before, notice: MailSettings.notice)
        ]
        var task = BotJob(title: "Submit receipts", prompt: "File the expense report", kind: .manual, date: before)
        task.createdAt = before
        var completed = BotJob(title: "Finished", prompt: "old action", kind: .manual, date: before)
        completed.taskReport = TaskReport(status: .completed, summary: "Done")
        bot.jobList = [task, completed, BotJob(title: "Scheduled", prompt: "never run", kind: .daily, date: before)]
        let id = task.id.uuidString
        let plan = CheckInPlan(bot: bot, now: now, userNotes: ["Prefer Mandarin"])!
        precondition(plan.prompt.contains("Prefer Mandarin") && plan.prompt.contains(id) && plan.prompt.contains(user.id.uuidString))
        precondition(!plan.prompt.contains("routine output") && !plan.prompt.contains("routine instruction"))
        precondition(!plan.prompt.contains("disabled Gmail notice") && !plan.prompt.contains("never run"))
        precondition(!plan.prompt.contains(completed.id.uuidString) && !plan.prompt.contains("old action"))
        let text = "周五要交报销单，今天可以先把发票按项目整理好。"
        let valid = #"{"send":true,"source":"\#(id)","quote":"Submit receipts","priority":"important","message":"\#(text)"}"#
        precondition(plan.suggestion(from: valid)?.message == text)
        for bad in [#"{"send":false}"#, "not JSON", valid.replacingOccurrences(of: id, with: completed.id.uuidString),
                    valid.replacingOccurrences(of: "Submit receipts", with: "fake"),
                    valid.replacingOccurrences(of: text, with: "bot27-job: send"),
                    valid.replacingOccurrences(of: text, with: "先核对金额"),
                    valid.replacingOccurrences(of: text, with: "https://example.com")] {
            precondition(plan.suggestion(from: bad) == nil)
        }
        precondition(progress.due(bot, now: now, calendar: calendar))
        precondition(!progress.due(bot, now: now.addingTimeInterval(13 * 3600), calendar: calendar))
        var busy = bot
        busy.messages.append(Message(role: .user, content: "Here", date: now))
        precondition(!progress.due(busy, now: now, calendar: calendar))
        precondition(plan.isCurrent(original: bot, live: bot, now: now, calendar: calendar))
        precondition(!plan.isCurrent(original: bot, live: busy, now: now, calendar: calendar))
        precondition(!plan.isCurrent(original: bot, live: bot, now: now.addingTimeInterval(121), calendar: calendar))
        var changed = bot
        changed.checkInsEnabled = false
        precondition(!plan.isCurrent(original: bot, live: changed, now: now, calendar: calendar))
        changed = bot
        changed.jobList[0].taskReport = TaskReport(status: .completed, summary: "Submitted")
        changed.jobList[0].tracking = TaskTracking(origin: .chat, latest: .chat, updatedAt: before,
                                                   messageID: user.id.uuidString)
        precondition(!plan.isCurrent(original: bot, live: changed, now: now, calendar: calendar))
        precondition(CheckInPlan(bot: changed, now: now, userNotes: []) == nil)
        for level in ProactivitySettings.Level.allCases {
            var copy = bot
            copy.preferences.level = level
            copy.preferences.frequency = .minute
            var limits = CheckInProgress(lastReview: now)
            let next = now.addingTimeInterval(Double(level.reviewHours * 3600))
            precondition(!limits.due(copy, now: next.addingTimeInterval(-1), calendar: calendar))
            precondition(limits.due(copy, now: next, calendar: calendar))
            for i in 0..<level.checkInLimit { limits.record(String(i), at: now) }
            precondition(!limits.due(copy, now: next, calendar: calendar))
            precondition(limits.due(copy, now: now.addingTimeInterval(86400), calendar: calendar))
            let review = CheckInPlan(bot: copy, now: now, userNotes: [])!
            precondition((review.suggestion(from: valid) != nil) == (level != .low))
            let update = valid.replacingOccurrences(of: "important", with: "update")
            precondition((review.suggestion(from: update) != nil) == (level == .high))
        }
        progress.record(id, at: now)
        progress.lastReview = now
        bot.checkInProgress = progress
        bot.messages.append(Message(role: .assistant, content: text, date: now, notice: CheckInProgress.notice))
        let restored = try JSONDecoder().decode(Bot.self, from: JSONEncoder().encode(bot))
        precondition(restored.checkInProgress == progress && restored.messages.last?.isSourceUpdate == true)
        let second = CheckInPlan(bot: restored, now: now.addingTimeInterval(7200), userNotes: [])!
        precondition(second.suggestion(from: valid) == nil && !second.prompt.contains(id))
        let other = valid.replacingOccurrences(of: id, with: user.id.uuidString)
            .replacingOccurrences(of: "Submit receipts", with: "报销材料")
        precondition(second.suggestion(from: other) == nil)
        precondition(second.suggestion(from: other.replacingOccurrences(of: text, with: "这次报销还需要附上签字页吗？")) != nil)
        print("PASS: check-in consent, no-source scheduling, evidence, levels, quiet hours, daily caps and persistence")

        let cli = folder.appendingPathComponent("check-in")
        let stub = #"""
        #!/usr/bin/python3
        import sys,json
        a=sys.argv
        data=sys.stdin.read()
        assert '--chrome' not in a and '--allowedTools' not in a
        assert 'Submit receipts' in data
        reply='\#(valid)'
        def emit(**kwargs): print(json.dumps(kwargs),flush=True)
        if 'exec' in a:
            assert 'features.apps=false' in a and 'web_search="disabled"' in a
            assert 'features.shell_tool=false' in a and 'features.plugins=false' in a
            assert 'read-only' in a and '--ephemeral' in a
            emit(type='item.completed',item=dict(type='agent_message',text=reply))
            emit(type='turn.completed')
        else:
            assert a[a.index('--tools')+1]=='' and '--strict-mcp-config' in a
            assert '--no-chrome' in a and a[a.index('--permission-mode')+1]=='dontAsk'
            emit(type='result',result=reply)
        """#
        try stub.write(to: cli, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
        for provider in AppConfig.Provider.allCases {
            let config = AppConfig(provider: provider, claudeModel: "fixture", claudePath: cli.path,
                                   gptModel: "fixture", codexPath: cli.path, systemPrompt: "")
            let suggestion = await plan.review(config: config)
            precondition(suggestion?.message == text)
            print("PASS: \(provider) isolated proactive review without Gmail, calendar, browser, or actions")
        }
    }
}
