import AUNCoreBridge
import Foundation

extension UploadQueue {
    // MARK: Pause new uploads, pause everything now

    /// The failure key of an upload that waits for "Resume uploads".
    nonisolated static let heldKey = "studio.upload.state.held"

    static func isHeld(_ job: UploadJob) -> Bool { job.state == .paused && job.failure == heldKey }

    /// The pause of `accountID`'s uploads: the one set in this run, else the saved one.
    public func uploadHold(for accountID: String) -> UploadHold {
        holds[accountID] ?? UploadHold.saved(for: accountID, in: holdDefaults)
    }

    /// Nothing new starts: no upload that has not started, and no pre-encode. What runs finishes.
    public func pauseNewUploads(for accountID: String) {
        guard uploadHold(for: accountID) == .off else { return }
        setHold(.newWork, for: accountID)
        for job in jobs where job.accountID == accountID && job.state == .waiting && tasks[job.id] == nil {
            update(job.id) {
                $0.state = .paused
                $0.failure = Self.heldKey
            }
        }
    }

    /// What runs stops too: uploads where they are (they go on from there), pre-encodes to begin again from the start.
    public func pauseEverythingNow(for accountID: String) {
        guard uploadHold(for: accountID) != .everything else { return }
        setHold(.everything, for: accountID)
        letGo.subtract(jobs.filter { $0.accountID == accountID }.map(\.id))
        for job in jobs where job.accountID == accountID && (job.state == .waiting || job.isActive) {
            update(job.id) {
                $0.state = .paused
                $0.inFlight = 0
                $0.failure = Self.heldKey
            }
            tasks[job.id]?.cancel()
            preEncodeTasks[job.id]?.cancel()
        }
    }

    /// Everything that waits for it goes again, in the queue's order (the uploads that were running come first in it).
    public func resumeUploads(for accountID: String) {
        guard uploadHold(for: accountID) != .off else { return }
        setHold(.off, for: accountID)
        letGo.subtract(jobs.filter { $0.accountID == accountID }.map(\.id))
        for job in jobs where job.accountID == accountID && Self.isHeld(job) {
            update(job.id) {
                $0.state = .waiting
                $0.failure = nil
            }
        }
        kick()
    }

    /// Uploads of `accountID` that run now.
    public func runningUploadCount(for accountID: String) -> Int {
        jobs.filter { $0.accountID == accountID && tasks[$0.id] != nil }.count
    }

    /// Pre-encodes of `accountID` that run now.
    public func runningEncodeCount(for accountID: String) -> Int {
        jobs.filter { $0.accountID == accountID && preEncodeTasks[$0.id] != nil }.count
    }

    fileprivate func setHold(_ value: UploadHold, for accountID: String) {
        holds[accountID] = value
        value.save(for: accountID, in: holdDefaults)
    }
}

extension UploadQueue {
    /// Review frames of the queue (`-AUNFixturePreEncodeStallAt 0.4`): every rung's encode stops at that point and runs
    /// until it is cancelled, so the frame shows encoding in progress. Debug builds on fixtures only.
    static func fixturePreEncoder(_ encoder: PreEncoder, _ services: StudioServices) -> PreEncoder {
        #if DEBUG
            let at = UserDefaults.standard.double(forKey: "AUNFixturePreEncodeStallAt")
            guard !services.persistsUploads, at > 0 else { return encoder }
            var stalled = encoder
            stalled.encode = { _, _, _, progress in
                await progress(at)
                try await Task.sleep(for: .seconds(3600))
            }
            return stalled
        #else
            return encoder
        #endif
    }

    /// Fixtures have a good line, and neither the network nor the app's place on the screen matters to them.
    func useFixtureLine() {
        line.pace.arrived(8 << 20, in: 1)
        #if DEBUG
            if let shown = ShownUploads.fromLaunchArguments { show(shown) }
        #endif
    }

    /// UI tests shorten the stall limit (`-AUNUploadStallSeconds 3`) to show a stalled upload without a minute's wait. Only
    /// in a debug build, and only on fixtures (they never persist uploads); a release build ignores it.
    static func fixtureStallLimit(_ services: StudioServices) -> Duration? {
        #if DEBUG
            guard !services.persistsUploads else { return nil }
            let seconds = UserDefaults.standard.double(forKey: "AUNUploadStallSeconds")
            return seconds > 0 ? .seconds(seconds) : nil
        #else
            return nil
        #endif
    }
}
