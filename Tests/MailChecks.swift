import Foundation

/// Build with scripts/test-mail.sh. Fake CLI processes exercise the production adapters offline.
@main struct MailChecks {
    static func main() async throws {
        if CommandLine.arguments.count == 4, CommandLine.arguments[1] == "--live-gpt-empty" {
            // Exercise the manual review, on a future window with no message-reading tools.
            let gmail = CodexConnectors.gmail(status: "connected", tools: ["search_email_ids"])
            let config = AppConfig(provider: .gpt, claudeModel: "", claudePath: "",
                                   gptModel: CommandLine.arguments[3], codexPath: CommandLine.arguments[2], systemPrompt: "")
            let empty = MailProgress()
            let plan = MailPlan(MailSettings(connectorID: gmail.id, quickChecks: true), empty,
                                now: Date(timeIntervalSince1970: 2209075200), manual: true)!
            let check = await MailRunner.check(plan: plan, progress: empty, config: config, reader: gmail,
                                               catalog: [gmail], language: "en")
            guard check?.0.history.last?.count == 0, check?.0.inboxThrough == plan.start, check?.1 == nil else {
                print("FAIL", check?.0.history.last?.failureTitle ?? "No result"); exit(1)
            }
            print("PASS: manual GPT review with a future date and only the Gmail ID search tool")
            return
        }
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--live-claude" {
            // Explicit opt-in only. No mail contents or identifiers in test output.
            let end = Int(Date().timeIntervalSince1970)
            let future = MailQuery(after: end + 86400, before: end + 172800, inbox: true)
            let recent = MailQuery(after: end - 3600, before: end, inbox: true)
            guard let result = await ClaudeGmail.searchIDs(custom: CommandLine.arguments[2], queries: [future, recent]),
                  result[future.text]?.isEmpty == true, result[recent.text] != nil else {
                print("FAIL: no verified result"); exit(1)
            }
            print("PASS: Claude Gmail metadata searches without a model turn")
            return
        }
        let gmail = CodexConnectors.gmail(status: "connected", tools: [
            "search_emails", "read_email_thread", "create_draft", "read_attachment", "send_email", "update_draft"
        ])
        let claude = Connector(id: "claude_ai_Gmail", name: "Gmail", status: "connected",
                               tools: ["search_threads", "get_thread", "create_draft", "read_attachment", "send_email"]
                                    .map { "mcp__claude_ai_Gmail__" + $0 })
        let other = Connector(id: "other", name: "Calendar", status: "connected", tools: ["mcp__other__search"])
        precondition(other.mailReader == nil)
        precondition(gmail.mailReader!.tools.count == 2 && claude.mailReader!.tools.count == 2)
        let receipts = MailReceipts(gmail.mailReader!)
        receipts.observe(#"{"type":"item.started","item":{"type":"mcp_tool_call","server":"codex_apps","tool":"gmail.search_emails"}}"#)
        precondition(receipts.evidence == nil)
        receipts.observe(#"{"type":"item.completed","item":{"type":"mcp_tool_call","server":"codex_apps","tool":"gmail.search_emails","status":"completed","result":{"content":[]}}}"#)
        precondition(receipts.evidence?.isEmpty == true)
        receipts.observe(#"{"type":"item.completed","item":{"type":"mcp_tool_call","server":"codex_apps","tool":"gmail.read_email_thread","status":"failed"}}"#)
        precondition(receipts.evidence == nil)
        let idSearch = CodexConnectors.gmail(status: "connected", tools: ["search_email_ids"])
        let ids = MailReceipts(idSearch)
        ids.observe(#"{"type":"item.completed","item":{"type":"mcp_tool_call","server":"codex_apps","tool":"gmail.search_email_ids","status":"completed","result":{"structured_content":{"message_ids":["abc123456789","invalid value"]}}}}"#)
        precondition(ids.evidence == ["abc123456789"])
        let legacy = try JSONDecoder().decode(MailProgress.Check.self, from: Data(#"{"date":820429312.5}"#.utf8))
        precondition(legacy.failureTitle == "Check failed")
        precondition(MailFailure.classify(ClaudeError.failed("401 unauthorized")) == .login)
        precondition(MailFailure.classify(ClaudeError.failed("429")) == .limit)
        var bot = Bot(name: "Offline", instructions: "", shape: 0, color: 0, provider: "gpt", model: "fixture")
        bot.configureMail(MailSettings(connectorID: gmail.id))
        precondition(bot.mailSettings == nil)
        bot.connections = [gmail.id]
        bot.configureMail(MailSettings(connectorID: gmail.id))
        precondition(bot.mailSettings != nil && bot.mailProgress != nil)
        bot.provider = "claude"
        bot.configureMail(bot.mailSettings)
        precondition(bot.mailSettings == nil && bot.mailProgress == nil)
        print("PASS: connector consent, provider switch and failed tool receipts")
        let quickGPT = CodexConnectors.gmail(status: "connected", tools: ["search_email_ids", "read_email"])
        for mail in [quickGPT, claude] {
            var profile = Bot(name: "Profile", instructions: "", shape: 0, color: 0,
                              provider: mail.provider.rawValue, model: "fixture", connections: [other.id])
            precondition(profile.preferences == ProactivitySettings())
            profile.preferences.level = .high
            profile.preferences.frequency = .fifteen
            precondition(profile.activeMailSettings == nil)
            profile.setConnection(mail, enabled: true)
            precondition(profile.activeMailSettings?.level == .high && profile.activeMailSettings?.frequency == .fifteen)
            precondition(profile.mailSettings?.proactivity == nil && profile.mailSettings?.frequency == nil)
            var legacyBot = profile
            legacyBot.proactivitySettings = nil
            legacyBot.mailSettings?.frequency = .three
            legacyBot.mailSettings?.proactivity = .low
            var migrated = try JSONDecoder().decode(Bot.self, from: JSONEncoder().encode(legacyBot))
            precondition(migrated.activeMailSettings?.level == .low && migrated.activeMailSettings?.frequency == .three)
            migrated.setConnection(mail, enabled: false)
            precondition(migrated.preferences == ProactivitySettings(level: .low, frequency: .three))
            precondition(profile.connections == [other.id, mail.id] && profile.mailSettings?.fast == true)
            precondition(profile.mailSettings?.important == true && profile.mailSettings?.deadlines == true)
            precondition(profile.mailProgress != nil)
            let watch = profile.addMailWatch("Waiting for Alex")!
            profile.mailProgress?.checked[watch.uuidString] = Date()
            profile.removeMailWatch(watch)
            precondition(profile.mailSettings?.watches.isEmpty == true && profile.mailProgress?.checked.isEmpty == true)
            for n in 1...5 { precondition(profile.addMailWatch("Watch \(n)") != nil) }
            precondition(!profile.canWatchMail)
            let key = profile.mailSettings!.watches[0].key
            profile.mailProgress?.resolved.insert(key)
            precondition(profile.canWatchMail && profile.addMailWatch("Watch 1") != nil)
            precondition(profile.mailProgress?.resolved.isEmpty == true)
            var disconnected = mail
            disconnected.status = "unavailable"
            profile.setConnection(disconnected, enabled: false)
            precondition(profile.connections == [other.id] && profile.mailSettings == nil && profile.mailProgress == nil)
            var restored = try JSONDecoder().decode(Bot.self, from: JSONEncoder().encode(profile))
            precondition(restored.preferences == ProactivitySettings(level: .high, frequency: .fifteen))
            precondition(restored.activeMailSettings == nil)
            restored.setConnection(mail, enabled: true)
            precondition(restored.activeMailSettings?.level == .high && restored.activeMailSettings?.frequency == .fifteen)
            profile.setConnection(disconnected, enabled: true)
            precondition(profile.connections == [other.id])
            profile.connections = [mail.id]
            profile.configureMail(profile.mailSettings)
            precondition(profile.mailSettings == nil)
        }
        print("PASS: single email switch on both providers, chat-only migration, follow-up cancellation and offline revocation")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        func hour(_ h: Int) -> Date { Date(timeIntervalSince1970: Double(h * 3600)) }
        try checkPreferences(calendar: calendar)
        var prefs = MailSettings(connectorID: gmail.id)
        var old = MailProgress()
        precondition(MailPlan(prefs, old, now: hour(3), calendar: calendar) == nil)
        precondition(MailPlan(prefs, old, now: hour(3), manual: true, calendar: calendar) != nil)
        precondition(MailPlan.next(prefs, old, now: hour(22), calendar: calendar) == hour(32))
        let first = MailPlan(prefs, old, now: hour(9), calendar: calendar)!
        try checkTaskTracking(plan: first)
        let empty = #"{"checked":["inbox"],"items":[]}"#
        let ok = first.applying(empty, evidence: [], to: old)!
        precondition(ok.1 == nil && ok.0.inboxThrough == hour(9))
        old = ok.0
        precondition(MailPlan.next(prefs, old, now: hour(10), calendar: calendar) == hour(14))
        var paused = old
        paused.pausedUntil = hour(15)
        precondition(MailPlan(prefs, paused, now: hour(14), calendar: calendar) == nil)
        precondition(MailPlan(prefs, old, now: hour(14), calendar: calendar) != nil)
        prefs.dailyOnly = true
        precondition(MailPlan.next(prefs, old, now: hour(10), calendar: calendar) == hour(33))
        prefs.dailyOnly = false
        let message = "waiting for Alex's reply about pricing"
        let block = "```bot27-watch\n{\"quote\":\"\(message)\"}\n```"
        precondition(MailSettings.watch(in: block, source: nil).quote == nil)
        precondition(MailSettings.watch(in: block, source: "Hi").quote == nil)
        precondition(MailSettings.watch(in: block, source: "I'm \(message)").quote == message)
        precondition(prefs.add(message) && !prefs.add(message.uppercased()))
        prefs.watches[0].created = hour(10)
        let watch = prefs.watches[0].key
        let target = MailPlan(prefs, old, now: hour(11), calendar: calendar)!
        precondition(!target.inbox && target.keys == [watch])
        let bound = "{\"checked\":[\"\(watch)\"],\"threads\":{\"\(watch)\":\"thread01\"},\"items\":[]}"
        precondition(target.applying(bound, evidence: [], to: old) == nil)
        old = target.applying(bound, evidence: ["thread01"], to: old)!.0
        precondition(MailPlan.next(prefs, old, now: hour(12), calendar: calendar) == hour(13))
        let both = MailPlan(prefs, old, now: hour(14), calendar: calendar)!
        precondition(both.inbox && both.watches.count == 1)
        let reply = """
        {"checked":["inbox","\(watch)"],"items":[
            {"key":"\(watch)","messageID":"mail1234","threadID":"thread01","summary":"Alex replied"},
            {"key":"inbox","messageID":"mail1234","summary":"Same message"}]}
        """
        precondition(both.applying(empty, evidence: [], to: old) == nil)
        precondition(both.applying(reply, evidence: [], to: old) == nil)
        precondition(both.applying(reply.replacingOccurrences(of: "thread01", with: "thread02"),
                                   evidence: ["mail1234"], to: old) == nil)
        let result = both.applying(reply, evidence: ["mail1234"], to: old)!
        precondition(result.1 == "Alex replied" && result.0.resolved.contains(watch))
        precondition(MailPlan.next(prefs, result.0, now: hour(15), calendar: calendar) == hour(19))
        let restored = try JSONDecoder().decode(MailProgress.self, from: JSONEncoder().encode(result.0))
        precondition(both.applying(reply, evidence: ["mail1234"], to: restored)!.1 == nil)
        var onlyReplies = prefs
        onlyReplies.important = false
        onlyReplies.deadlines = false
        precondition(MailPlan.next(onlyReplies, restored, now: hour(15), calendar: calendar) == nil)
        let handled = """
        {"checked":["\(watch)"],"items":[{"key":"\(watch)","messageID":"mail5678","threadID":"thread01","summary":"","handled":true}]}
        """
        let quiet = target.applying(handled, evidence: ["mail5678"], to: old)!
        precondition(quiet.1 == nil && quiet.0.resolved.contains(watch))
        old.log(hour(14), count: nil)
        precondition(MailPlan.next(prefs, old, now: hour(14), calendar: calendar) == hour(15))
        for _ in 0..<12 { old.log(hour(15), count: 0) }
        precondition(MailPlan.next(prefs, old, now: hour(16), calendar: calendar) == hour(32))
        var failed = MailProgress()
        failed.log(hour(1), count: nil, failure: .invalidReport)
        let fast = MailSettings(connectorID: gmail.id, quickChecks: true)
        precondition(MailPlan.next(fast, failed, now: hour(1), calendar: calendar) == hour(8))
        precondition(MailPlan(fast, failed, now: hour(1), manual: true, calendar: calendar) != nil)
        let failedData = try JSONEncoder().encode(failed)
        let decoded = try JSONDecoder().decode(MailProgress.self, from: failedData)
        precondition(decoded.history.last?.failureTitle == MailFailure.invalidReport.title)
        print("PASS: schedules, quiet hours, daily cap, exact chat evidence, thread checks, deduplication and retry")

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await checkProactiveReviews(folder: folder, calendar: calendar)
        try await checkCalendar(folder: folder, calendar: calendar)
        let cli = folder.appendingPathComponent("offline")
        let stub = #"""
        #!/usr/bin/python3
        import json,sys
        def emit(**kwargs): print(json.dumps(kwargs), flush=True)
        a=sys.argv
        if 'app-server' in a:
            from pathlib import Path
            mode=Path(a[0]).with_name('mode').read_text()
            assert 'apps._default.enabled=false' in a and 'features.plugins=false' in a
            assert any('tools.search_email_ids.enabled=true' in x for x in a)
            assert not any('search_emails' in x or 'draft' in x for x in a)
            for line in sys.stdin:
                req=json.loads(line)
                method=req['method']
                if method=='initialized': continue
                if method=='initialize': result={}
                elif method=='thread/start':
                    assert req['params']['ephemeral']
                    result={'thread':{'id':'test'}}
                else:
                    assert method=='mcpServer/tool/call'
                    p=req['params']
                    assert p['tool']=='gmail.search_email_ids' and p['server']=='codex_apps'
                    args=p['arguments']
                    assert 'in:inbox' in args['query'] and 'before:' in args['query']
                    data=dict(message_ids=[])
                    if mode=='malformed': data={}
                    if mode in ('page','repeat'):
                        if mode=='repeat' or not args.get('next_page_token'):
                            data=dict(message_ids=['abcdef123456'],next_page_token='p')
                        else: data=dict(message_ids=['abc123456789'])
                    result=dict(isError=mode=='error',structuredContent=data)
                emit(id=req['id'],result=result)
            sys.exit()
        if '-p' in a and '--include-partial-messages' not in a:
            from pathlib import Path
            mode=Path(a[0]).with_name('mode').read_text()
            tool='mcp__claude_ai_Gmail__search_threads'
            assert a[a.index('--allowedTools')+1]==tool
            assert a[a.index('--permission-mode')+1]=='dontAsk'
            assert '--no-session-persistence' in a and '--no-chrome' in a
            assert a[a.index('--tools')+1]==''
            for line in sys.stdin:
                req=json.loads(line)
                assert req['type']=='control_request'
                p=req['request']
                method=p['subtype']
                if method=='initialize': result={}
                elif method=='mcp_status':
                    search=dict(name='search_threads',annotations=dict(readOnly=mode!='unsafe'))
                    server=dict(name='claude.ai Gmail',status='needs-auth' if mode=='revoked' else 'connected',tools=[search])
                    result=dict(mcpServers=[server])
                else:
                    assert method=='mcp_call' and p['tool']==tool and mode not in ('unsafe','revoked')
                    assert p['check_permissions'] and p['result_not_for_model']
                    args=p['arguments']
                    assert args['view']=='THREAD_VIEW_METADATA_ONLY' and args['pageSize']==50
                    def msg(key,stamp=35950,labels=['INBOX'],sender='alex@example.com'):
                        return dict(id=key,internalDate=str(stamp*1000),labelIds=labels,sender=sender)
                    data={}
                    if mode=='malformed': data=dict(threads=[dict(id='thread01')])
                    if mode=='unavailable':
                        emit(type='control_response',response=dict(request_id=req['request_id'],subtype='error'))
                        continue
                    if mode=='missingDate': data=dict(threads=[dict(messages=[dict(id='missdate')])])
                    if mode=='repeat': data=dict(nextPageToken='p')
                    if mode=='page':
                        if not args.get('pageToken'):
                            data=dict(nextPageToken='p',threads=[dict(id='thread02',messages=[msg('abcdef123456')])])
                        else:
                            assert args['pageToken']=='p'
                            new=msg('abc123456789')
                            del new['internalDate']
                            new['date']='1970-01-01T09:59:10Z'
                            data=dict(threads=[dict(id='thread01',messages=[new,
                                msg('sentmail',labels=['INBOX','SENT']),msg('promotions',labels=['INBOX','CATEGORY_PROMOTIONS']),
                                msg('oldmail',stamp=-60000),msg('futuremail',stamp=37000)])])
                    if mode=='reply':
                        assert 'from:alex@example.com ' in args['query']
                        data=dict(threads=[dict(id='thread01',messages=[msg('abc123456789'),
                            msg('newreply',stamp=36050),msg('otherreply',stamp=36050,sender='sam@example.com')])])
                    result=dict(isError=mode=='error',structuredContent=data)
                emit(type='control_response',response=dict(request_id='unrelated',subtype='error'))
                emit(type='control_response',response=dict(request_id=req['request_id'],subtype='success',response=result))
            sys.exit()
        request=sys.stdin.read()
        assert 'Check Gmail' in request and 'inbox' in request
        reply=json.dumps(dict(checked=['inbox'],items=[dict(key='inbox',messageID='abc123456789',summary='Meeting moved')]))
        result=[dict(type='text',text=json.dumps(dict(messages=[dict(id='abc123456789')])))]
        if 'exec' in a:
            assert 'apps._default.enabled=false' in a
            assert 'web_search="disabled"' in a
            assert any('tools.search_emails.enabled=true' in x for x in a)
            assert not any('draft' in x or 'read_attachment' in x or 'send_email' in x for x in a)
            emit(type='item.completed',item=dict(type='agent_message',text='Checking Gmail {progress}'))
            emit(type='item.completed',item=dict(type='mcp_tool_call',server='codex_apps',tool='gmail.search_emails',
                                                  status='completed',result=dict(content=result)))
            emit(type='item.completed',item=dict(type='agent_message',text=reply))
            emit(type='turn.completed')
        else:
            assert a[a.index('--permission-mode')+1]=='dontAsk'
            assert '--no-chrome' in a and a[a.index('--tools')+1]==''
            allowed=a[a.index('--allowedTools')+1]
            blocked=a[a.index('--disallowedTools')+1]
            assert 'search_threads' in allowed and 'mcp__other' in blocked
            for tool in ['create_draft','read_attachment','send_email']:
                assert tool not in allowed and tool in blocked
            emit(type='assistant',message=dict(content=[dict(type='tool_use',id='call',name='mcp__claude_ai_Gmail__search_threads')]))
            emit(type='user',message=dict(content=[dict(type='tool_result',tool_use_id='call',content=result)]))
            emit(type='result',result=reply)
        """#
        try stub.write(to: cli, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
        for connector in [gmail, claude] {
            let config = AppConfig(provider: connector.provider, claudeModel: "fixture", claudePath: cli.path,
                                   gptModel: "fixture", codexPath: cli.path, systemPrompt: "")
            let plan = MailPlan(MailSettings(connectorID: connector.id), MailProgress(), now: hour(9),
                                calendar: calendar)!
            let check = await MailRunner.check(plan: plan, progress: MailProgress(), config: config,
                                               reader: connector, catalog: [connector, other], language: "en")
            precondition(check?.1 == "Meeting moved", "No verified result from \(connector.id)")
            print("PASS: \(connector.id) read-only CLI run with verified Gmail result")
        }
        let gpt = CodexConnectors.gmail(status: "connected", tools: ["search_email_ids", "search_emails", "create_draft"])
        for reader in [gpt, claude] {
            try await checkProbes(cli: cli, calendar: calendar, gmail: reader, other: other)
        }
    }

    static func checkPreferences(calendar: Calendar) throws {
        let start = Date(timeIntervalSince1970: 9 * 3600)
        for id in [CodexConnectors.gmailID, ClaudeGmail.connectorID] {
            var settings = MailSettings(connectorID: id, quickChecks: true)
            let legacy = try JSONDecoder().decode(MailSettings.self, from: JSONEncoder().encode(settings))
            precondition(legacy.frequency == nil && legacy.level == .balanced)
            precondition(ProactivitySettings().frequencies(canProbe: false) == [.auto, .hourly, .twoHours, .fourHours])
            precondition(settings.add("ASAP reply from Alex"))
            let key = settings.watches[0].key
            var progress = MailProgress()
            progress.inboxThrough = start
            progress.checked[key] = start
            for frequency in ProactivitySettings.Frequency.allCases where frequency != .auto {
                settings.frequency = frequency
                let due = start.addingTimeInterval(Double(frequency.rawValue * 60))
                precondition(MailPlan.next(settings, progress, now: start, calendar: calendar) == due)
                precondition(MailPlan(settings, progress, now: due.addingTimeInterval(-1), calendar: calendar) == nil)
                precondition(MailPlan(settings, progress, now: due, calendar: calendar)?.keys == ["inbox", key])
            }
            settings.frequency = .auto
            precondition(MailPlan.next(settings, progress, now: start, calendar: calendar) == start.addingTimeInterval(60))
            settings.frequency = .fifteen
            let response = """
            {"checked":["inbox","\(key)"],"items":[
                {"key":"inbox","messageID":"urgent01","priority":"urgent","summary":"Today"},
                {"key":"inbox","messageID":"action01","priority":"important","summary":"Important"},
                {"key":"inbox","messageID":"update01","priority":"update","summary":"Update"},
                {"key":"\(key)","messageID":"reply001","priority":"update","summary":"Reply"}]}
            """
            let evidence: Set<String> = ["urgent01","action01","update01","reply001"]
            for level in ProactivitySettings.Level.allCases {
                settings.proactivity = level
                let restored = try JSONDecoder().decode(MailSettings.self, from: JSONEncoder().encode(settings))
                precondition(restored.frequency == .fifteen && restored.level == level)
                let plan = MailPlan(restored, progress, now: start.addingTimeInterval(900), manual: true, calendar: calendar)!
                precondition(plan.prompt(progress: progress, language: "en").contains(level.description))
                let result = plan.applying(response, evidence: evidence, to: progress)!
                let expected: [String]
                switch level {
                case .low: expected = ["Today", "Reply"]
                case .balanced: expected = ["Today", "Important", "Reply"]
                case .high: expected = ["Today", "Important", "Update", "Reply"]
                }
                precondition(result.1 == expected.joined(separator: "\n\n"))
                precondition(result.0.resolved.contains(key) && result.0.history.last?.count == expected.count)
            }
        }
        print("PASS: frequency overrides, automatic schedule, saved levels, priority filtering and explicit replies")
    }

    static func checkProbes(cli: URL, calendar: Calendar, gmail: Connector, other: Connector) async throws {
        let now = Date(timeIntervalSince1970: 10 * 3600)
        let config = AppConfig(provider: gmail.provider, claudeModel: "fixture", claudePath: cli.path,
                               gptModel: "fixture", codexPath: cli.path, systemPrompt: "")
        var settings = MailSettings(connectorID: gmail.id, quickChecks: true)
        let original = MailProgress()
        let plan = MailPlan(settings, original, now: now, calendar: calendar)!
        precondition(plan.probe && gmail.canProbeGmail && !MailSettings(connectorID: "other", quickChecks: true).fast)
        precondition(!MailPlan(settings, original, now: now, manual: true, calendar: calendar)!.probe)
        precondition(plan.screened([:], progress: original) == nil)
        func run(_ plan: MailPlan, _ old: MailProgress) async -> MailResult? {
            await MailRunner.check(plan: plan, progress: old, config: config,
                                   reader: gmail, catalog: [gmail, other], language: "en")
        }
        let mode = cli.deletingLastPathComponent().appendingPathComponent("mode")
        try "empty".write(to: mode, atomically: true, encoding: .utf8)
        let empty = await run(plan, original)!
        precondition(empty.0.history.isEmpty && empty.0.lastProbe == now && empty.0.inboxThrough == now)
        precondition(MailPlan.next(settings, empty.0, now: now, calendar: calendar) == now.addingTimeInterval(300))
        let failures = ["malformed", "error", "repeat"] + (gmail.provider == .claude ? ["unsafe", "revoked", "unavailable", "missingDate"] : [])
        for failure in failures {
            try failure.write(to: mode, atomically: true, encoding: .utf8)
            let failed = await run(plan, original)!
            precondition(failed.0.history.isEmpty && failed.0.inboxThrough == nil && failed.0.lastProbe == nil)
            precondition(MailPlan.next(settings, failed.0, now: now, calendar: calendar) == now.addingTimeInterval(300))
        }
        try "page".write(to: mode, atomically: true, encoding: .utf8)
        let changed = await run(plan, original)!
        precondition(changed.1 == "Meeting moved" && changed.0.history.count == 1)
        precondition(changed.0.probeIDs?["inbox"] == ["abcdef123456", "abc123456789"])
        let saved = try JSONDecoder().decode(MailProgress.self, from: JSONEncoder().encode(changed.0))
        let later = now.addingTimeInterval(300)
        let again = MailPlan(settings, saved, now: later, calendar: calendar)!
        let duplicate = await run(again, saved)!
        precondition(duplicate.1 == nil && duplicate.0.history == saved.history && duplicate.0.inboxThrough == later)
        if gmail.provider == .claude {
            try "reply".write(to: mode, atomically: true, encoding: .utf8)
            let q = MailQuery(after: 35900, before: 36100, inbox: false, sender: "alex@example.com")
            let reply = await ClaudeGmail.searchIDs(custom: cli.path, queries: [q])
            precondition(reply?[q.text] == ["newreply", "abc123456789"])
            var watched = MailSettings(connectorID: gmail.id, important: false, deadlines: false, quickChecks: true)
            precondition(watched.add("alex@example.com launch"))
            let key = watched.watches[0].key
            var seen = MailProgress()
            seen.checked[key] = now
            seen.threads[key] = "thread01"
            seen.probeIDs = [key: ["abc123456789"]]
            let follow = MailPlan(watched, seen, now: later, calendar: calendar)!
            let search = follow.searches(seen)[key]!
            let (second, _) = follow.screened([search.text: reply![q.text]!], progress: seen)!
            precondition(second.keys == [key])
            let report = """
            {"checked":["\(key)"],"items":[{"key":"\(key)","messageID":"newreply","threadID":"thread01","summary":"OK"}]}
            """
            precondition(second.applying(report, evidence: ["newreply"], to: seen)?.0.resolved == [key])
            print("PASS: Claude sender filtering, revoked authorization, new reply in a seen thread")
        }
        print("PASS: \(gmail.id) empty probes, invalid responses, pagination, retry and persisted deduplication")

        settings.newsletters = true
        precondition(settings.add("一有 Alex 回复就提醒我") && settings.add("Waiting for Sam"))
        for index in settings.watches.indices { settings.watches[index].created = now }
        let urgent = settings.watches[0].key, normal = settings.watches[1].key
        let all = MailPlan(settings, original, now: now, calendar: calendar)!
        precondition(all.keys == ["inbox", "digest", urgent, normal])
        var targeted = settings
        precondition(targeted.add("alex@example.com launch OR in:trash"))
        let specific = targeted.watches.last!
        let filtered = MailPlan(targeted, original, now: now, manual: true, calendar: calendar)!
        let query = filtered.searches(original)[specific.key]!.text
        precondition(query.contains(" from:alex@example.com ") && !query.contains(" OR "))
        precondition(MailSettings.Watch(subject: "alex@example.com} OR x").sender == nil)
        let queries = all.searches(original).mapValues(\.text)
        precondition(queries[urgent] == queries[normal] && !queries[urgent]!.contains("Alex"))
        var ids = Dictionary(uniqueKeysWithValues: Set(queries.values).map { ($0, Set<String>()) })
        ids[queries[urgent]!] = ["reply123"]
        let (review, staged) = all.screened(ids, progress: original)!
        precondition(review.keys == [urgent, normal] && staged.digestThrough == now && staged.checked.isEmpty)
        let response = """
        {"checked":["\(urgent)","\(normal)"],"items":[
          {"key":"\(urgent)","messageID":"oldmail","summary":"Out of scope"}]}
        """
        precondition(review.applying(response, evidence: ["oldmail"], to: staged) == nil)
        precondition(review.applying(response.replacingOccurrences(of: "oldmail", with: "reply123"),
                                     evidence: ["reply123"], to: staged)?.0.resolved == [urgent])
        let (_, quiet) = all.screened(ids.mapValues { _ in [] }, progress: original)!
        func due(_ seconds: Double) -> Set<String> {
            MailPlan(settings, quiet, now: now.addingTimeInterval(seconds), calendar: calendar)?.keys ?? []
        }
        precondition(due(59).isEmpty && due(60) == [urgent] && due(180) == [urgent, normal])
        precondition(due(300) == [urgent, normal, "inbox"])
        precondition(due(13 * 3600).isEmpty)
        settings.watches[0].overnight = true
        precondition(due(13 * 3600) == [urgent])
        var paused = quiet
        paused.pausedUntil = now.addingTimeInterval(3600)
        precondition(MailPlan.next(settings, paused, now: now, calendar: calendar) == paused.pausedUntil)
        for _ in 0..<12 { paused.log(now, count: 0) }
        precondition(MailPlan.next(settings, paused, now: now, calendar: calendar) == Date(timeIntervalSince1970: 86400))
        print("PASS: 1/3/5 minute scheduling, daily digest, independent lanes, explicit overnight consent and limits")
    }
}
