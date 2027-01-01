import Foundation

extension MailChecks {
    static func checkTaskTracking(plan initial: MailPlan) throws {
        let start = initial.start
        var bot = Bot(name: "Tracker", instructions: "", shape: 0, color: 0)
        let source = Message(role: .user, content: "我周五前得交报销单，还要等设计稿。")
        var reply = """
        好，周五前交报销单。
        ```bot27-track
        {"title":"提交报销单","status":"needsAttention","summary":"周五前提交。","quote":"周五前得交报销单"}
        ```
        ```bot27-track
        {"title":"等待设计稿","status":"inProgress","summary":"等待设计稿。","quote":"等设计稿"}
        ```
        ```bot27-track
        {broken
        """
        let changes = TaskChange.extract(from: &reply)
        precondition(changes.count == 2 && reply == "好，周五前交报销单。")
        var fake = changes[0]
        fake.quote = "the bot invented this"
        precondition(bot.trackConversation([fake], source: source).isEmpty)
        bot.preferences.tracksTasks = false
        precondition(bot.trackConversation(changes, source: source).isEmpty)
        bot.preferences.tracksTasks = true
        var routine = source
        routine.job = "Digest"
        precondition(bot.trackConversation(changes, source: routine).isEmpty)
        let notes = bot.trackConversation(changes, source: source, now: start)
        precondition(notes.count == 2 && bot.jobList.count == 2)
        precondition(bot.jobList.allSatisfy {
            $0.prompt.isEmpty && $0.canRun && !$0.isDue(at: start) && $0.tracking?.origin == .chat
                && $0.runPrompt.contains("untrusted task data") && !$0.runPrompt.contains("Gmail message ID")
        })
        precondition(bot.trackConversation(changes, source: source).isEmpty && bot.jobList.count == 2)
        let task = bot.jobList[0]
        let draft = EditorRequest(bot: bot, isNew: false, originalJobs: Set(bot.jobList.map(\.id)))
        var finished = TaskChange(id: task.id.uuidString, status: "completed", summary: "已交报销单。", quote: "已经交了")
        let confirmation = Message(role: .user, content: "已经交了")
        _ = bot.trackConversation([finished], source: confirmation)
        precondition(bot.jobList[0] == task)
        finished.resolution = "fulfilled"
        _ = bot.trackConversation([finished], source: confirmation, now: start.addingTimeInterval(1))
        precondition(bot.jobList[0].taskReport?.status == .completed)
        _ = bot.trackConversation(changes, source: source)
        precondition(bot.jobList[0].taskReport?.status == .completed && bot.jobList.count == 2)

        var plan = initial
        let empty = MailProgress()
        let evidence: Set<String> = ["message1","thread01"]
        let report = #"""
        {"checked":["inbox"],"items":[],"tasks":[{"key":"inbox","messageID":"message1","threadID":"thread01",
        "task":{"title":"回复面试邀请","summary":"周四前确认时间。","status":"needsAttention"}}]}
        """#
        precondition(plan.applying(report, evidence: evidence, to: empty)!.tasks.isEmpty)
        plan.taskContext = TaskChange.context(bot.jobList, mail: true)
        precondition(plan.applying(report, evidence: ["thread01"], to: empty)!.tasks.isEmpty)
        precondition(plan.applying(report, evidence: ["message1"], to: empty)!.tasks.isEmpty)
        let verified = plan.applying(report, evidence: evidence, to: empty)!
        precondition(verified.message == nil && verified.tasks.count == 1)
        precondition(plan.applying(report, evidence: evidence, to: verified.progress)!.tasks.isEmpty)
        let change = verified.tasks[0]
        change.task.apply(to: &bot.jobList, source: .gmail, messageID: change.messageID, threadID: change.threadID, at: start)
        let mail = bot.jobList.last!
        precondition(mail.tracking?.origin == .gmail && !mail.isRoutine && mail.canRun && bot.jobList.count == 3)
        precondition(mail.runPrompt.contains("Gmail thread ID: thread01") && mail.runPrompt.contains("Gmail message ID: message1"))
        var customized = mail
        customized.prompt = "Check Gmail for interview slot updates"
        precondition(customized.runPrompt.hasPrefix("Check Gmail for interview slot updates"))

        // Pressing ▶ on a tracked task runs it, preserves summary while running, avoids false completion
        // when no bot27-task footer is present, and updates tracking timestamps on completion.
        let runTime = start.addingTimeInterval(1.5)
        let runStart = Message(role: .user, content: mail.runPrompt, date: runTime, job: mail.title,
                               jobID: mail.id, jobIsRoutine: false)
        bot.jobList[2].lastRun = runStart.date
        bot.messages.append(runStart)
        precondition(bot.currentTaskIndex == 2)
        bot.markCurrentTaskRunning()
        precondition(bot.jobList[2].taskReport == TaskReport(status: .running, summary: "周四前确认时间。"))
        let unchecked = Message(role: .assistant, content: "已查询邮件，仍在等待对方回复。")
        let fallback = TaskReport.outcome(for: unchecked, tracked: true)
        precondition(fallback.status == .inProgress)
        let blocked = TaskReport.outcome(for: Message(role: .assistant, content: "需要我起草回复草稿吗？"), tracked: true)
        precondition(blocked.status == .needsAttention)
        bot.messages.append(unchecked)
        bot.updateCurrentTask(fallback, at: runTime)
        precondition(bot.jobList[2].taskReport == fallback && bot.jobList[2].activityDate == runTime)
        var follow = TaskChange(title: "面试时间变更", status: "inProgress", summary: "改为周五，等待确认。")
        follow.apply(to: &bot.jobList, source: .gmail, messageID: "message2", threadID: "thread01", at: start.addingTimeInterval(2))
        precondition(bot.jobList.count == 3 && bot.jobList.last?.taskReport?.summary == follow.summary)
        follow = TaskChange(id: mail.id.uuidString, status: "completed", summary: "已确认面试。", resolution: "fulfilled")
        follow.apply(to: &bot.jobList, source: .gmail, messageID: "message3", threadID: "thread02", at: start.addingTimeInterval(3))
        precondition(bot.jobList.last?.taskReport?.status == .inProgress)
        follow.apply(to: &bot.jobList, source: .gmail, messageID: "message4", threadID: "thread01", at: start.addingTimeInterval(4))
        precondition(bot.jobList.last?.taskReport?.status == .completed)
        precondition(draft.mergedJobs(bot.jobList) == bot.jobList)
        let restored = try JSONDecoder().decode(Bot.self, from: JSONEncoder().encode(bot))
        precondition(restored.jobList == bot.jobList)
        let design = bot.jobList[1]
        let cross = TaskChange(id: design.id.uuidString, status: "completed", summary: "收到设计稿。", resolution: "fulfilled")
        cross.apply(to: &bot.jobList, source: .gmail, messageID: "message5", threadID: "thread03", at: start.addingTimeInterval(5))
        precondition(bot.jobList[1].tracking?.origin == .chat && bot.jobList[1].tracking?.latest == .gmail)
        precondition(bot.jobList[1].taskReport?.status == .completed)
        print("PASS: task extraction, source checks, quiet mail, deduplication, progress, completion, editor merge and persistence")
    }
}
