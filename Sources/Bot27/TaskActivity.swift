import Foundation

extension TaskReport {
    /// Run errors and pending permissions take precedence over a model's completion claim.
    static func outcome(for reply: Message?, report: Self? = nil, tracked: Bool = false) -> Self {
        guard let reply, reply.role == .assistant, !reply.isSourceUpdate else {
            return Self(status: .needsAttention, summary: "No reply received")
        }
        let preview = brief(reply.content)
        if reply.isError == true {
            return Self(status: .needsAttention, summary: preview.isEmpty ? "Run failed" : preview)
        }
        if let connection = reply.connectNotes?.first(where: { [.requested, .unavailable, .declined].contains($0.state) }) {
            return Self(status: .needsAttention, summary: "Connect \(connection.name) to continue")
        }
        if let failed = reply.jobNotes?.first(where: { $0.change == .failed }) {
            return Self(status: .needsAttention, summary: brief(failed.detail))
        }
        if let report { return report }
        let summary = preview.isEmpty ? reply.jobNotes?.first?.title ?? "" : preview
        guard !summary.isEmpty else { return Self(status: .needsAttention, summary: "No reply received") }
        let question = summary.hasSuffix("?") || summary.hasSuffix("？")
        return Self(status: question ? .needsAttention : (tracked ? .inProgress : .completed), summary: summary)
    }
}

extension Bot {
    /// Recall and connection notices continue the same run. A normal user message ends it.
    var currentTaskIndex: Int? {
        guard let source = messages.last(where: { $0.role == .user && $0.notice == nil }),
              let id = source.jobID, source.jobIsRoutine == false else { return nil }
        return jobList.firstIndex {
            $0.id == id && !$0.isRoutine && $0.lastRun == source.date
        }
    }

    mutating func markCurrentTaskRunning() {
        guard let index = currentTaskIndex else { return }
        let existing = jobList[index].taskReport?.summary ?? ""
        jobList[index].taskReport = TaskReport(status: .running, summary: existing.isEmpty ? "Running…" : existing)
    }

    mutating func updateCurrentTask(_ report: TaskReport, at date: Date = Date()) {
        guard let index = currentTaskIndex else { return }
        jobList[index].taskReport = report
        if report.status != .running, let updated = jobList[index].tracking?.updatedAt {
            jobList[index].tracking?.updatedAt = max(updated, date)
        }
    }

    /// Older runs were labeled only with a title. Match the prompt and start time as well,
    /// and never look past the next user turn for an answer.
    mutating func restoreTaskReports() {
        for (index, job) in jobList.enumerated() where !job.isRoutine {
            if job.taskReport?.status == .running {
                jobList[index].taskReport = TaskReport(status: .needsAttention, summary: "Run interrupted")
                continue
            }
            guard job.taskReport == nil, let ran = job.lastRun,
                  let start = messages.lastIndex(where: {
                      $0.role == .user
                          && ($0.jobID == job.id || ($0.jobID == nil && $0.job == job.title && $0.content == job.prompt))
                          && abs($0.date.timeIntervalSince(ran)) < 1
                  }) else { continue }
            let turn = messages.dropFirst(start + 1).prefix { $0.role == .assistant || $0.notice == RecallSpec.notice }
            jobList[index].taskReport = .outcome(for: turn.last(where: { !$0.isSourceUpdate }),
                                                 tracked: job.tracking != nil)
        }
    }
}
