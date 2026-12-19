import AUNCoreBridge
import Foundation

extension UploadQueue {
    /// A saved job as a new start finds it.
    static func restarted(_ saved: UploadJob) -> UploadJob {
        var job = saved
        if job.isActive { job.state = .waiting }
        job.inFlight = 0
        // A pre-encode cut short by a relaunch is not resumed: the server encodes that file.
        if job.preEncode == .running { job.preEncode = .skipped }
        return job
    }

    static func resolve(_ bookmark: Data) -> URL? {
        var stale = false
        #if os(macOS)
            return try? URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, bookmarkDataIsStale: &stale)
        #else
            return try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale)
        #endif
    }

    /// The job's failure text, or nil when uploads are off for the account (nothing is said; the tab goes away).
    static func failureKey(_ error: any Error) -> String? {
        if error is UploadStalled { return "studio.upload.error.stalled" }
        if let core = error as? CoreError, core.hidesEntryPoint { return nil }
        if let refusal = (error as? CoreError)?.refusal { return StudioFailure.refusalMessage(refusal) }
        return switch error as? CoreError {
        case .offline: "studio.error.offline"
        case .signInRequired: "studio.error.signIn"
        case .forbidden: "studio.upload.error.forbidden"
        case .http(let status) where status == 429: "studio.upload.error.limit"
        case .invalid: "studio.upload.error.invalid"
        default: "studio.upload.error.generic"
        }
    }

    public func clearFinished() {
        for job in jobs where job.state == .done && job.ownsFile { try? FileManager.default.removeItem(at: job.file) }
        jobs.removeAll { $0.state == .done }
        save()
    }
}
