import AUNCoreBridge
import AUNDesign
import Foundation
import Observation

/// What failed and why, and the site's jobs.
@MainActor @Observable
final class WorkModel {
    let causes = Fetched<AdminCauseList>()
    let jobs = Fetched<AdminJobList>()
    let action: ServerAction
    @ObservationIgnored private var whole: [String: Fetched<AdminJob>] = [:]
    /// One key for each request about one state of a job: sent again after a lost answer, it is the same request.
    @ObservationIgnored private var keys: [String: String] = [:]
    private var language: AppLanguage
    private let service: any AdminWorkServicing
    private let access: AdminAccess
    private let onFailure: (AdminFailure) -> Void
    /// Something was tried again, stopped or closed: the counts are read again. With an ID, that is gone.
    @ObservationIgnored var onChanged: (String?) -> Void = { _ in }
    @ObservationIgnored private let toasts: ToastCenter

    init(
        service: any AdminWorkServicing, action: ServerAction, access: AdminAccess, language: AppLanguage,
        toasts: ToastCenter, onFailure: @escaping (AdminFailure) -> Void
    ) {
        self.service = service
        self.action = action
        self.access = access
        self.language = language
        self.toasts = toasts
        self.onFailure = onFailure
        causes.onFailure = onFailure
        jobs.onFailure = onFailure
    }

    // MARK: Reading

    func loadCauses(ifOlderThan seconds: TimeInterval = 0) async {
        guard access.seesErrors, causes.isOlder(than: seconds) || causes.failure != nil else { return }
        await causes.load { [service, language] in try await service.causes(language) }
    }

    func loadJobs(ifOlderThan seconds: TimeInterval = 0) async {
        guard access.seesJobs, jobs.isOlder(than: seconds) || jobs.failure != nil else { return }
        await jobs.load { [service, language] in try await service.jobs(language) }
    }

    func reload(_ language: AppLanguage) async {
        self.language = language
        for job in whole.values { job.clear() }
        if causes.value != nil { await loadCauses() }
        if jobs.value != nil { await loadJobs() }
    }

    /// The job in full; made when a page asks for it, so that the page can wait on it.
    func job(_ id: String) -> Fetched<AdminJob> {
        if let known = whole[id] { return known }
        let made = Fetched<AdminJob>()
        made.onFailure = onFailure
        whole[id] = made
        return made
    }

    func loadJob(_ id: String) async {
        await job(id).load { [service, language] in try await service.job(id, language) }
    }

    /// Reads a job, and again while the site has not carried out what was asked of it.
    func followJob(_ id: String) async {
        await loadJob(id)
        var tries = 0
        while !Task.isCancelled, tries < 20, job(id).value?.command?.isUnderWay == true {
            tries += 1
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            await loadJob(id)
        }
    }

    // MARK: Actions

    func retry(_ cause: AdminCause, _ l10n: L10n) async {
        let queued = await action.run(cause.id, readAgain: { await self.loadCauses() }) { [service] in
            try await service.retry(cause)
        }
        guard let queued else {
            if action.refusal?.key == "admin.refused.nothing_to_retry" { await loadCauses() }
            return
        }
        toasts.show(DisplayFormat.counted(queued, "admin.cause.queued", l10n))
        await loadCauses()
        onChanged(nil)
    }

    func close(_ cause: AdminCause, _ l10n: L10n) async {
        let closed: Bool? = await action.run(cause.id, readAgain: { await self.loadCauses() }) { [service] in
            try await service.close(cause)
            return true
        }
        guard closed == true else { return }
        toasts.show(l10n("admin.cause.closed", cause.name(l10n)))
        await loadCauses()
        onChanged(cause.id)
    }

    /// Asks for it; the page then says that it is on its way, and what came of it.
    func ask(_ wanted: AdminJob.Action, of job: AdminJob) async {
        let about = "\(job.id) \(wanted.rawValue) \(job.generation) \(job.revision)"
        let key = keys[about] ?? UUID().uuidString
        keys[about] = key
        let command = await action.run(job.id, readAgain: { await self.loadJob(job.id) }) { [service] in
            try await service.ask(wanted, of: job, key: key)
        }
        guard command != nil else { return }
        await followJob(job.id)
        await loadJobs()
        onChanged(nil)
    }
}
