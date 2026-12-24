import Foundation

extension AdminSampleBoard.Words {
    var causes: [AdminCause] {
        func stopped(_ names: [String]) -> [AdminCause.Item] {
            names.enumerated().map { AdminCause.Item(id: "\($0.offset)", name: $0.element) }
        }
        return [
            AdminCause(
                group: "c", cause: "1", title: say("Videos cannot be prepared for playing", "تعذّر تجهيز مرئيات للتشغيل"),
                reason: say(
                    "The file ends early: the upload stopped before it was complete.",
                    "الملف ناقص: توقّف الرفع قبل أن يكتمل."),
                app: "processor", source: "processing", items: stopped([titles[2], titles[4], titles[6]]), count: 5,
                retryable: 3, times: 14, firstSeen: ago(30 * 60), lastSeen: ago(12)),
            AdminCause(
                group: "c", cause: "2", title: "Caption translation failed", reason: "The request timed out",
                app: "api-videos", source: "ai", items: stopped([titles[0], titles[5]]), count: 2, retryable: 2, times: 6,
                firstSeen: ago(300), lastSeen: ago(44)),
            AdminCause(
                group: "c", cause: "3", title: "Contact email not sent", reason: nil, app: "admin-api", source: "email",
                items: stopped([say("A reply to a message", "رد على رسالة")]), count: 1, retryable: 0, times: 1,
                firstSeen: ago(70), lastSeen: ago(70)),
        ]
    }

    var jobs: [AdminJob] {
        [
            AdminJob(
                id: "transcode:1", pipeline: "media", kind: "transcode", title: titles[2], channel: oldCity, state: .failed,
                reason: "invalid_input", attempt: 3, updatedAt: ago(12),
                lines: [
                    AdminJob.Line(id: 0, at: ago(21), code: "queued"), AdminJob.Line(id: 1, at: ago(20), code: "started"),
                    AdminJob.Line(id: 2, at: ago(18), code: "phase", phase: "processing"),
                    AdminJob.Line(id: 3, at: ago(14), code: "progress", progress: 0.38),
                    AdminJob.Line(id: 4, at: ago(12), code: "failed", reason: "invalid_input"),
                ], actions: [.retry]),
            AdminJob(
                id: "import:2", pipeline: "imports", kind: "import-file", title: titles[4], channel: kitchen, state: .failed,
                reason: "not_found", attempt: 3, updatedAt: ago(270), blocked: "pipeline_off"),
            AdminJob(
                id: "transcode:3", pipeline: "media", kind: "transcode", title: titles[3],
                channel: say("City Mosques", "مساجد المدن"), state: .running, progress: 0.72, updatedAt: ago(1),
                actions: [.cancel]),
            AdminJob(
                id: "caption:4", pipeline: "captions", kind: "transcribe", title: titles[1], channel: garden,
                state: .running, phase: "transcribing", progress: 0.41, updatedAt: ago(2), actions: [.cancel]),
            AdminJob(
                id: "caption:5", pipeline: "captions", kind: "translate", title: titles[5], channel: garden,
                state: .retrying, reason: "rate_limited", attempt: 2, updatedAt: ago(6),
                nextTry: now.addingTimeInterval(480), actions: [.cancel]),
            AdminJob(
                id: "transcode:6", pipeline: "media", kind: "transcode", title: titles[6], channel: relief, state: .queued,
                attempt: 0, updatedAt: ago(11), actions: [.cancel]),
        ]
    }
}

/// The sample errors and jobs as a service, for UI tests and pictures.
public actor SampleAdminWork: AdminWorkServicing {
    private let isQuiet: Bool
    private let failure: CoreError?
    private var closed: Set<String> = []
    private var retried: Set<String> = []
    private var asked: [String: AdminJob.Command] = [:]

    public init(state: AdminSampleBoard.State = .usual, failure: CoreError? = nil) {
        isQuiet = state == .quiet
        self.failure = failure
    }

    private func words(_ language: AppLanguage) -> AdminSampleBoard.Words {
        AdminSampleBoard.Words(arabic: language == .ar, now: .now)
    }

    public func causes(_ language: AppLanguage) async throws -> AdminCauseList {
        if let failure { throw failure }
        let causes = (isQuiet ? [] : words(language).causes).filter { !closed.contains($0.id) }.map { cause in
            AdminCause(
                group: cause.group, cause: cause.cause, title: cause.title, reason: cause.reason, app: cause.app,
                source: cause.source, items: cause.items, count: cause.count, retryable: cause.retryable,
                retrying: retried.contains(cause.id) ? cause.retryable : 0, times: cause.times, firstSeen: cause.firstSeen,
                lastSeen: cause.lastSeen)
        }
        return AdminCauseList(causes: causes, total: causes.count)
    }

    public func retry(_ cause: AdminCause) async throws -> Int {
        if let failure { throw failure }
        guard cause.retryable > 0 else { throw AdminRefusal(code: "nothing_to_retry") }
        retried.insert(cause.id)
        return cause.retryable
    }

    public func close(_ cause: AdminCause) async throws {
        if let failure { throw failure }
        closed.insert(cause.id)
    }

    public func jobs(_ language: AppLanguage) async throws -> AdminJobList {
        if let failure { throw failure }
        let jobs = isQuiet ? [] : words(language).jobs
        return AdminJobList(jobs: jobs, failed: jobs.count { $0.state.hasFailed }, hasMore: false)
    }

    public func job(_ id: String, _ language: AppLanguage) async throws -> AdminJob {
        if let failure { throw failure }
        guard !isQuiet, let job = words(language).jobs.first(where: { $0.id == id }) else { throw CoreError.notFound }
        guard let command = asked[id] else { return job }
        return AdminJob(
            id: job.id, pipeline: job.pipeline, kind: job.kind, title: job.title, channel: job.channel, state: job.state,
            phase: job.phase, reason: job.reason, attempt: job.attempt, attempts: job.attempts, progress: job.progress,
            updatedAt: job.updatedAt, nextTry: job.nextTry, lines: job.lines, command: command)
    }

    public func ask(_ action: AdminJob.Action, of job: AdminJob, key: String) async throws -> AdminJob.Command {
        if let failure { throw failure }
        let command = AdminJob.Command(action: action, state: .queued)
        asked[job.id] = command
        return command
    }
}
