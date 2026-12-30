import AUNCoreBridge
import AUNDesign
import SwiftUI

/// What one upload's row says: its state in plain words, what is saved, and the one thing to do, if any.
struct UploadStatus: Equatable {
    enum Tone: Equatable {
        case plain
        /// One thing to do, and nothing is lost.
        case needsPerson
        /// It ended for a real reason.
        case ended
        case done
    }

    enum Action: Equatable { case signIn, chooseVideo, tryAgain, readTerms, chooseTime }

    /// The bar: gold while bytes go, grey while they are only kept.
    enum Bar: Equatable { case none, moving, saved }

    var line: String
    var more: String?
    var symbol: String?
    var tone = Tone.plain
    var bar = Bar.none
    var action: Action?

    /// What the row has to know beside the job.
    struct Around {
        var wait: UploadWait?
        var left: UploadTimeLeft.Shown?
        var isSlow = false
        var isGoingOn = false
        /// Another file than the upload's own was chosen last.
        var isWrongFile = false
        /// The job's account has to sign in again.
        var isSignedOut = false
        var isTermsGateOpen = false
        /// What became of its video; nil while that is being processed.
        var outcome: UploadOutcome?
        var now = Date()
    }

    init(_ job: UploadJob, _ around: Around, _ l10n: L10n) {
        self = Words(job: job, around: around, l10n: l10n).status
    }

    fileprivate init(
        _ line: String, more: String? = nil, symbol: String? = nil, tone: Tone = .plain, bar: Bar = .none, action: Action? = nil
    ) {
        self.line = line
        self.more = more
        self.symbol = symbol
        self.tone = tone
        self.bar = bar
        self.action = action
    }

    // MARK: Times

    /// "about 12 minutes left"
    static func text(_ left: UploadTimeLeft.Shown, _ l10n: L10n) -> String {
        switch left {
        case .underAMinute: l10n("studio.upload.left.underAMinute")
        case .minutes(let count): DisplayFormat.counted(count, "studio.upload.left.minutes", l10n)
        case .hours(let count): DisplayFormat.counted(count, "studio.upload.left.hours", l10n)
        case .days(let count): DisplayFormat.counted(count, "studio.upload.left.days", l10n)
        }
    }

    /// "Try again in 5 hours.", never sooner than it helps.
    static func again(in seconds: TimeInterval, _ l10n: L10n) -> String {
        let minutes = max(1, Int((seconds / 60).rounded(.up)))
        if minutes < 60 { return DisplayFormat.counted(minutes, "studio.upload.again.minutes", l10n) }
        let hours = (minutes + 59) / 60
        if hours < 24 { return DisplayFormat.counted(hours, "studio.upload.again.hours", l10n) }
        return DisplayFormat.counted((hours + 23) / 24, "studio.upload.again.days", l10n)
    }
}

/// Finds the words for a job's state.
private struct Words {
    let job: UploadJob
    let around: UploadStatus.Around
    let l10n: L10n

    private var hasSaved: Bool { job.savedFraction > 0 }
    private var percent: String { DisplayFormat.percent(job.savedFraction, l10n.language) }
    private var saved: String? { hasSaved ? l10n("studio.upload.state.saved", percent) : nil }
    private var kept: UploadStatus.Bar { hasSaved ? .saved : .none }

    var status: UploadStatus {
        switch job.state {
        case .done where around.outcome == .deleted:
            return UploadStatus(l10n("studio.upload.state.videoDeleted"), symbol: "trash")
        case .done where around.outcome == .failed:
            return UploadStatus(l10n("studio.upload.state.videoFailed"), symbol: "exclamationmark.circle", tone: .ended)
        case .done where job.needsPublishTime:
            return UploadStatus(
                l10n("studio.upload.state.timePassed"), symbol: "calendar.badge.clock", tone: .needsPerson, action: .chooseTime)
        case .done:
            let date = job.scheduleDate.map { DisplayFormat.dateTime($0, l10n.language) }
            return UploadStatus(
                date.map { l10n("studio.upload.state.scheduled", $0) }
                    ?? l10n(around.outcome == .ready ? "studio.upload.state.videoReady" : "studio.upload.state.done"),
                symbol: "checkmark.circle", tone: .done)
        case .failed: return failed
        case .paused: return paused
        case _ where around.isSignedOut || around.wait == .signIn:
            return UploadStatus(
                l10n("studio.upload.state.signIn"), more: saved, symbol: "person", tone: .needsPerson, bar: kept,
                action: .signIn)
        case _ where around.wait != nil:
            return UploadStatus(l10n("studio.upload.state.offline"), more: saved, symbol: "wifi.slash", bar: kept)
        case .waiting:
            return UploadStatus(
                l10n("studio.upload.state.waiting"),
                more: saved ?? (around.isSlow ? l10n("studio.upload.state.oneAtATime") : nil), symbol: "hourglass", bar: kept)
        case .finishing:
            let isEncoding = job.preEncode == .running
            return UploadStatus(
                l10n(isEncoding ? "studio.upload.preEncode.waiting" : "studio.upload.state.finishing"), bar: .moving)
        case .preparing, .uploading: return moving
        }
    }

    private var moving: UploadStatus {
        let slow = around.isSlow ? l10n("studio.upload.state.slow") : nil
        if job.state == .preparing, !hasSaved { return UploadStatus(l10n("studio.upload.state.preparing"), bar: .moving) }
        if around.isGoingOn, hasSaved {
            return UploadStatus(l10n("studio.upload.state.goingOn", percent), more: slow, bar: .moving)
        }
        if let left = around.left {
            let line = l10n("studio.upload.state.uploading", percent, UploadStatus.text(left, l10n))
            return UploadStatus(line, more: slow, bar: .moving)
        }
        return UploadStatus(l10n("studio.upload.state.uploaded", percent), more: slow, bar: .moving)
    }

    private var failed: UploadStatus {
        let key = job.failure ?? "studio.upload.error.invalid"
        let reason = l10n(key)
        switch key {
        case UploadQueue.fileGoneKey:
            return UploadStatus(
                reason, more: l10n(around.isWrongFile ? "studio.upload.error.gone.same" : "studio.upload.error.gone.do"),
                symbol: "doc.questionmark", tone: .ended,
                action: .chooseVideo)
        case UploadQueue.tooLargeKey:
            return UploadStatus(
                reason, more: l10n("studio.upload.error.large.do"), symbol: "doc.questionmark", tone: .ended,
                action: job.ticket == nil ? .chooseVideo : nil)
        case UploadQueue.deletedKey: return UploadStatus(reason, symbol: "trash", tone: .ended)
        case UploadQueue.limitKey:
            let left = job.retryAt?.timeIntervalSince(around.now) ?? 0
            return UploadStatus(
                reason, more: left > 0 ? UploadStatus.again(in: left, l10n) : nil, symbol: "clock", tone: .ended,
                action: .tryAgain)
        default: return UploadStatus(reason, symbol: "exclamationmark.circle", tone: .ended, action: .tryAgain)
        }
    }

    private var paused: UploadStatus {
        switch job.failure {
        case UploadQueue.termsRequiredKey:
            return UploadStatus(
                l10n("studio.upload.state.waitingForTerms"), more: saved, symbol: "info.circle", tone: .needsPerson, bar: kept,
                action: around.isTermsGateOpen ? .readTerms : nil)
        case UploadQueue.accountStateKey:
            return UploadStatus(
                l10n("studio.upload.error.account"), more: saved, symbol: "exclamationmark.circle", tone: .ended, bar: kept)
        case UploadQueue.heldKey: return UploadStatus(l10n(UploadQueue.heldKey), more: saved, symbol: "pause", bar: kept)
        default:
            let line = hasSaved ? l10n("studio.upload.state.pausedSaved", percent) : l10n("studio.upload.state.paused")
            guard hasSaved, let day = job.finishBy.flatMap(UploadDay.init),
                (0...UploadDay.toldBefore).contains(day.daysLeft(from: around.now))
            else {
                return UploadStatus(line, symbol: "pause", bar: kept)
            }
            return UploadStatus(
                l10n("studio.upload.state.expires", day.text(l10n)), more: line, symbol: "clock",
                tone: .needsPerson, bar: kept)
        }
    }
}

extension UploadQueue {
    func status(of job: UploadJob, isSignedOut: Bool, isTermsGateOpen: Bool = false, _ l10n: L10n) -> UploadStatus {
        UploadStatus(
            job,
            UploadStatus.Around(
                wait: line.waits[job.id], left: line.timeLeft[job.id], isSlow: line.isSlow,
                isGoingOn: line.goingOn.contains(job.id), isWrongFile: line.wrongFile.contains(job.id), isSignedOut: isSignedOut,
                isTermsGateOpen: isTermsGateOpen, outcome: outcomes[job.id]), l10n)
    }
}

extension StudioSession {
    func uploadStatus(_ job: UploadJob, _ l10n: L10n) -> UploadStatus {
        uploads.status(
            of: job, isSignedOut: accounts.contains { $0.id == job.accountID && $0.needsReauth },
            isTermsGateOpen: needsCreatorTerms, l10n)
    }
}

/// The bar of an upload. It stands for what is saved, so it never goes back.
struct UploadBar: View {
    let fraction: Double
    let bar: UploadStatus.Bar

    var body: some View {
        if bar != .none {
            ProgressView(value: fraction)
                .progressViewStyle(.linear)
                .tint(bar == .moving ? Fanous.accent : Fanous.textSecondary)
        }
    }
}

/// The words under it: the state with its picture, and what is saved.
struct UploadStatusText: View {
    let status: UploadStatus
    var role = FanousTextRole.caption
    /// Grows with the text, or a large icon would touch the words.
    @ScaledMetric(relativeTo: .caption) private var iconWidth = 20.0

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: FanousScale.spacingSm) {
            if let symbol = status.symbol {
                Image(systemName: symbol).fanousFont(role).foregroundStyle(color).frame(width: iconWidth).accessibilityHidden(
                    true)
            }
            VStack(alignment: .leading, spacing: FanousScale.spacingXxs) {
                Text(status.line).foregroundStyle(color)
                if let more = status.more { Text(more).foregroundStyle(Fanous.textSecondary) }
            }
            .fanousFont(role)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var color: FanousRole {
        switch status.tone {
        case .plain: Fanous.textPrimary
        // The gold of the page's other buttons: readable on light themes too.
        case .needsPerson: Fanous.link
        case .ended: Fanous.errorText
        case .done: Fanous.successText
        }
    }
}
