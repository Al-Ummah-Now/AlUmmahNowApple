import AUNCoreBridge
import AUNDesign
import SwiftUI

struct UploadJobRow: View {
    @Environment(\.l10n) private var l10n
    let job: UploadJob
    let session: StudioSession
    private var queue: UploadQueue { session.uploads }
    @State private var needsSignIn = false
    let isTermsGateOpen: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
            HStack(alignment: .firstTextBaseline) {
                Text(job.title).fanousFont(.body).foregroundStyle(Fanous.textPrimary).lineLimit(2)
                Spacer(minLength: FanousScale.spacingSm)
                actions
            }
            ProgressView(value: job.fraction)
                .accessibilityLabel(l10n("studio.upload.progress", job.title))
                .accessibilityValue(DisplayFormat.percent(job.fraction, l10n.language))
            Text(status).fanousFont(.caption)
                .foregroundStyle(job.state == .failed ? Fanous.errorText : Fanous.textSecondary)
            invitations
            if let preEncode = job.preEncode { PreEncodeRow(job: job, state: preEncode, queue: queue) }
        }
        .accessibilityElement(children: .contain)
        .uploadSignInPrompt($needsSignIn, session: session)
        .accessibilityIdentifier("upload-job-\(job.index)")
    }

    @ViewBuilder private var invitations: some View {
        switch job.invitations {
        case .failed:
            HStack {
                note([l10n("studio.collab.field"), l10n("studio.collab.actionFailed")])
                Spacer(minLength: FanousScale.spacingSm)
                Button(l10n("common.retry")) { Task { await queue.inviteAgain(job.id) } }
                    .buttonStyle(.borderless).fanousFont(.caption)
                    .accessibilityIdentifier("upload-invite-again-\(job.index)")
            }
        case .sent(let refused) where !refused.isEmpty:
            note([l10n("studio.collab.states.refused")] + refused.map { DisplayFormat.isolate($0.displayName(l10n.language)) })
        case .sent, nil: EmptyView()
        }
    }

    private func note(_ parts: [String]) -> some View {
        Text(DisplayFormat.meta(parts, l10n.language)).fanousFont(.caption).foregroundStyle(Fanous.errorText)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("upload-invitations-\(job.index)")
    }

    static func isPausedForTerms(_ job: UploadJob) -> Bool {
        job.state == .paused && job.failure == UploadQueue.termsRequiredKey
    }

    static func pausedStatusKey(for job: UploadJob) -> String {
        if UploadQueue.isHeld(job) { return UploadQueue.heldKey }
        return isPausedForTerms(job) ? "studio.upload.state.waitingForTerms" : "studio.upload.state.paused"
    }

    static func showsResumeAction(for job: UploadJob, isTermsGateOpen: Bool) -> Bool {
        guard job.state == .paused || job.state == .failed else { return false }
        return !(isPausedForTerms(job) && isTermsGateOpen)
    }

    private var status: String {
        switch job.state {
        case .waiting: l10n("studio.upload.state.waiting")
        case .preparing: l10n("studio.upload.state.preparing")
        case .uploading:
            l10n(
                "studio.upload.state.uploading",
                DisplayFormat.percent(job.fraction, l10n.language))
        case .finishing:
            l10n(job.preEncode == .running ? "studio.upload.preEncode.waiting" : "studio.upload.state.finishing")
        case .paused: l10n(Self.pausedStatusKey(for: job))
        case .failed: l10n(job.failure ?? "studio.upload.error.generic")
        case .done:
            job.scheduleDate.map {
                l10n("studio.upload.state.scheduled", DisplayFormat.dateTime($0, l10n.language))
            } ?? l10n("studio.upload.state.done")
        }
    }

    @ViewBuilder private var actions: some View {
        HStack(spacing: FanousScale.spacingSm) {
            switch job.state {
            case .preparing, .uploading, .waiting:
                Button(l10n("studio.upload.pause")) { queue.pause(job.id) }
                    .accessibilityIdentifier("upload-pause-\(job.index)")
            case .paused, .failed:
                if Self.showsResumeAction(for: job, isTermsGateOpen: isTermsGateOpen) {
                    Button(l10n(job.state == .failed ? "common.retry" : "studio.upload.resume")) {
                        Task {
                            needsSignIn =
                                await !session.resumeUpload(job) && session.account?.id == job.accountID && !session.accountBusy
                        }
                    }
                    .accessibilityIdentifier("upload-resume-\(job.index)")
                }
                Button(l10n("studio.upload.remove")) { queue.remove(job.id) }
                    .accessibilityIdentifier("upload-remove-\(job.index)")
            case .finishing, .done:
                EmptyView()
            }
        }
        .buttonStyle(.borderless)
        .fanousFont(.caption)
    }
}
