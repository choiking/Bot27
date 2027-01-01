import Foundation

extension MailChecks {
    static func checkCalendar(folder: URL, calendar: Calendar) async throws {
        let cli = folder.appendingPathComponent("calendar-cli")
        let stub = #"""
        #!/usr/bin/python3
        import json,sys
        a=sys.argv
        gpt='app-server' in a
        app='connector_947e0d954944416db111db556030eea6'
        if gpt:
            assert 'apps._default.enabled=false' in a and 'features.plugins=false' in a
            assert 'apps.'+app+'.tools.search_events.enabled=true' in a
            assert not any('create_event' in x or 'search_email' in x or 'draft' in x for x in a)
        else:
            tool='mcp__claude_ai_Google_Calendar__list_events'
            assert a[a.index('--allowedTools')+1]==tool and a[a.index('--tools')+1]==''
            assert a[a.index('--permission-mode')+1]=='dontAsk'
        for line in sys.stdin:
            req=json.loads(line)
            p=req['params'] if gpt else req['request']
            method=req['method'] if gpt else p['subtype']
            if method=='initialized': continue
            if method=='initialize': result={}
            elif method=='thread/start':
                assert p['ephemeral'] and p['sandbox']=='read-only'
                result={'thread':{'id':'test'}}
            elif method=='mcp_status':
                result=dict(mcpServers=[dict(name='claude.ai Google Calendar',status='connected',
                    tools=[dict(name='list_events',annotations=dict(readOnly=True))])])
            else:
                args=p['arguments']
                if gpt:
                    assert method=='mcpServer/tool/call' and p['tool']=='google_calendar.search_events'
                    assert args['calendar_id']=='primary' and args['time_min'] < args['time_max']
                else:
                    assert method=='mcp_call' and p['tool']==tool and p['check_permissions'] and p['result_not_for_model']
                    assert args['calendarId']=='primary' and args['timeMin'] < args['timeMax']
                more=args.get('next_page_token' if gpt else 'pageToken')
                start='1970-01-01T09:15:00.000Z'
                event=dict(id='abc123',summary='Team sync',start=start if gpt else dict(dateTime=start))
                rows=[event,dict(event,status='cancelled'),dict(event,my_response_status='declined'),
                      dict(event,attendees=[{'self':True,'responseStatus':'declined'}]),
                      dict(event,start={'date':'1970-01-01'}),dict(event,start_date='1970-01-01')]
                data={'events' if gpt else 'items':rows if more else []}
                if not more: data['next_page_token' if gpt else 'nextPageToken']='second'
                result=dict(structuredContent=data)
            out=dict(id=req['id'],result=result) if gpt else dict(type='control_response',response=dict(
                request_id=req['request_id'],subtype='success',response=result))
            print(json.dumps(out),flush=True)
        """#
        try stub.write(to: cli, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
        let now = Date(timeIntervalSince1970: 9 * 3600)
        let gpt = CodexConnectors.calendar(status: "connected", tools: ["search_events", "create_event", "update_event"])
        let claude = Connector(id: CalendarReader.claudeID, name: "Google Calendar", status: "connected",
                               tools: [CalendarReader.claudeTool, "mcp__claude_ai_Google_Calendar__delete_event"])
        for source in [gpt, claude] {
            let mail = source.provider == .gpt ? CodexConnectors.gmail(status: "connected", tools: ["search_email_ids"])
                : Connector(id: ClaudeGmail.connectorID, name: "Gmail", status: "connected", tools: [ClaudeGmail.tool])
            let sources = Connector.dataSources(for: source.provider, in: [gpt, claude, mail])
            precondition(sources == [mail, source] && source.allowedTools.count == 1)
            let placeholders = Connector.dataSources(for: source.provider, in: [])
            precondition(placeholders.map(\.id) == sources.map(\.id) && placeholders.allSatisfy { !$0.canEnable })
            var bot = Bot(name: "Calendar", instructions: "", shape: 0, color: 0, provider: source.provider.rawValue,
                          model: "fixture", connections: [source.id])
            precondition(!bot.monitors(source) && bot.activeCalendarID == nil)
            bot.setConnection(source, enabled: true)
            precondition(bot.monitors(source) && !bot.monitors(mail))
            bot.setConnection(mail, enabled: true)
            precondition(bot.monitors(source) && bot.monitors(mail))
            bot.setConnection(mail, enabled: false)
            precondition(bot.monitors(source) && bot.mailSettings == nil)
            var state = bot.calendarProgress!
            let prefs = bot.preferences
            let plan = CalendarPlan(prefs, progress: state, now: now, calendar: calendar)!
            precondition(plan.through == now.addingTimeInterval(1800))
            precondition(CalendarPlan(prefs, progress: state, now: now.addingTimeInterval(-7200), calendar: calendar) == nil)
            for level in ProactivitySettings.Level.allCases {
                let alt = CalendarPlan(.init(level: level), progress: state, now: now, calendar: calendar)!
                precondition(alt.through.timeIntervalSince(now) == Double(level.calendarLeadMinutes * 60))
            }
            let config = AppConfig(provider: source.provider, claudeModel: "", claudePath: cli.path,
                                   gptModel: "", codexPath: cli.path, systemPrompt: "")
            let events = await CalendarReader.events(plan, source: source, config: config)
            precondition(events?.count == 1, "Expected only a timed, active meeting")
            let message = state.reminders(events!, now: now, through: plan.through)!
            precondition(message.contains("Team sync") && Message(role: .assistant, content: message, notice: CalendarProgress.notice).isSourceUpdate)
            precondition(CalendarPlan(prefs, progress: state, now: now.addingTimeInterval(299), calendar: calendar) == nil)
            precondition(CalendarPlan(prefs, progress: state, now: now.addingTimeInterval(300), calendar: calendar) != nil)
            let fixed = CalendarPlan(.init(frequency: .twoHours), progress: state, now: now.addingTimeInterval(7200), calendar: calendar)!
            precondition(fixed.through.timeIntervalSince(fixed.now) >= 7200)
            bot.calendarProgress = state
            let saved = try JSONEncoder().encode(bot)
            precondition(!String(decoding: saved, as: UTF8.self).contains("Team sync"))
            var restored = try JSONDecoder().decode(Bot.self, from: saved)
            precondition(restored.calendarProgress?.reminders(events!, now: now, through: plan.through) == nil)
            let moved = CalendarEvent(["id": "abc123", "start": "1970-01-01T09:27:00Z"])!
            precondition(restored.calendarProgress?.reminders([moved], now: now, through: plan.through) != nil)
            restored.provider = source.provider == .gpt ? "claude" : "gpt"
            precondition(restored.activeCalendarID == nil)
            bot.setConnection(mail, enabled: true)
            bot.setConnection(placeholders[1], enabled: false)
            precondition(bot.monitors(mail) && bot.calendarProgress == nil && bot.connections == [mail.id])
            print("PASS: \(source.id) opt-in, read-only pages, levels, frequency, quiet hours, filtering and deduplication")
        }
    }
}
