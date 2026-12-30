import AUNCoreBridge
import AUNDesign
import SwiftUI

struct UploadJobRow: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.dynamicTypeSize) private var typeSize
    let job: UploadJob
    let session: StudioSession
    private var queue: UploadQueue { session.uploads }
    @Environment(StudioWindowState.self) private var window: StudioWindowState?
    @State private var needsSignIn = false
    @State private var isOpening = false
    /// Why the video's editor did not open.
    @State private var editFailure: String?
    let isTermsGateOpen: Bool
    /// Brings the Terms at the top of the page into view.
    var readTerms: () -> Void = {}

    var body: some View {
        let status = session.uploadStatus(job, l10n)
        // The largest text puts the name, the words and the buttons under each other, so nothing is cut.
        let isStacked = typeSize.isAccessibilitySize
        VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
            if isStacked {
                title(status)
            } else {
                HStack(alignment: .firstTextBaseline) {
                    title(status)
                    Spacer(minLength: FanousScale.spacingSm)
                    actions(status)
                }
            }
            UploadBar(fraction: job.fraction, bar: status.bar).accessibilityHidden(true)
            UploadStatusText(status: status).accessibilityHidden(true)
            if let editFailure {
                note([l10n(editFailure)]).accessibilityIdentifier("upload-edit-failure-\(job.index)")
            }
            invitations
            if let preEncode = job.preEncode { PreEncodeRow(job: job, state: preEncode, queue: queue) }
            if isStacked { actions(status) }
            if let action = status.action {
                mainButton(action).frame(maxWidth: .infinity, alignment: isStacked ? .leading : .trailing)
            }
        }
        .padding(.vertical, FanousScale.spacingXxs)
        .accessibilityElement(children: .contain)
        .uploadSignInPrompt($needsSignIn, session: session)
        .accessibilityIdentifier("upload-job-\(job.index)")
    }

    @ViewBuilder private var invitations: some View {
        switch job.invitations {
        case .failed:
            HStack {
                note([l10n("studio.collab.field"), l10n("studio.collab.actionFailed")])
                    .accessibilityIdentifier("upload-invitations-\(job.index)")
                Spacer(minLength: FanousScale.spacingSm)
                Button(l10n("common.retry")) { Task { await queue.inviteAgain(job.id) } }
                    .buttonStyle(.borderless).fanousFont(.caption)
                    .accessibilityIdentifier("upload-invite-again-\(job.index)")
            }
        case .sent(let refused) where !refused.isEmpty:
            note([l10n("studio.collab.states.refused")] + refused.map { DisplayFormat.isolate($0.displayName(l10n.language)) })
                .accessibilityIdentifier("upload-invitations-\(job.index)")
        case .sent, nil: EmptyView()
        }
    }

    private func note(_ parts: [String]) -> some View {
        Text(DisplayFormat.meta(parts, l10n.language)).fanousFont(.caption).foregroundStyle(Fanous.errorText)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Reads the name, the state and what is saved as one. A new percentage is not read aloud by itself.
    private func title(_ status: UploadStatus) -> some View {
        Text(job.title).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
            .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
            .accessibilityLabel(job.title)
            .accessibilityValue([status.line, status.more].compactMap(\.self).joined(separator: " "))
            .accessibilityIdentifier("upload-state-\(job.index)")
    }

    static func isPausedForTerms(_ job: UploadJob) -> Bool {
        job.state == .paused && job.failure == UploadQueue.termsRequiredKey
    }

    static func showsResumeAction(for job: UploadJob, isTermsGateOpen: Bool) -> Bool {
        guard job.state == .paused, job.failure != UploadQueue.accountStateKey else { return false }
        return !(isPausedForTerms(job) && isTermsGateOpen)
    }

    @ViewBuilder private func actions(_ status: UploadStatus) -> some View {
        HStack(spacing: typeSize.isAccessibilitySize ? FanousScale.spacingXl : FanousScale.spacingMd) {
            switch job.state {
            case .preparing, .uploading, .waiting:
                if status.action == .signIn {
                    removeButton
                } else {
                    Button(l10n("studio.upload.pause")) { queue.pause(job.id) }
                        .accessibilityIdentifier("upload-pause-\(job.index)")
                }
            case .paused, .failed:
                if Self.showsResumeAction(for: job, isTermsGateOpen: isTermsGateOpen) {
                    Button(l10n("studio.upload.resume"), action: resume)
                        .accessibilityIdentifier("upload-resume-\(job.index)")
                }
                removeButton
            case .done:
                if queue.offersEdit(job, in: session.channels) { editButton }
                if job.needsPublishTime { removeButton }
            case .finishing: EmptyView()
            }
        }
        .buttonStyle(.borderless)
        .fanousFont(.label)
        .fixedSize()
    }

    private var removeButton: some View {
        Button(l10n("studio.upload.remove")) { queue.remove(job.id) }
            .accessibilityIdentifier("upload-remove-\(job.index)")
    }

    private var editButton: some View {
        Button(l10n("studio.upload.editVideo"), action: editVideo)
            .disabled(isOpening)
            .accessibilityLabel(l10n("studio.upload.editNamed", job.title))
            .accessibilityIdentifier("upload-edit-\(job.index)")
    }

    /// Its editor, on the Content page, unless the video was deleted meanwhile; then its row says so.
    private func editVideo() {
        guard let window, let videoID = job.videoID else { return }
        isOpening = true
        editFailure = nil
        Task {
            defer { isOpening = false }
            do {
                guard try await queue.ask(job) != .deleted else { return }
                if await !window.openEditor(of: videoID, in: session) { editFailure = "studio.error.generic" }
            } catch {
                editFailure = StudioFailure.message(error)?.key ?? "studio.error.generic"
            }
        }
    }

    @ViewBuilder private func mainButton(_ action: UploadStatus.Action) -> some View {
        switch action {
        case .signIn:
            Button(l10n("studio.upload.signIn")) { Task { await session.signIn() } }
                .buttonStyle(FanousButtonStyle(.primary))
                .disabled(session.accountBusy)
                .accessibilityIdentifier("upload-sign-in-\(job.index)")
        case .chooseVideo: ChooseVideoButton(job: job, queue: queue)
        case .chooseTime: ChooseTimeButton(job: job, queue: queue)
        case .tryAgain:
            Button(l10n("common.retry"), action: resume)
                .buttonStyle(FanousButtonStyle(.primary))
                .accessibilityIdentifier("upload-resume-\(job.index)")
        case .readTerms:
            Button(l10n("studio.upload.readTerms"), action: readTerms)
                .buttonStyle(FanousButtonStyle(.primary))
                .accessibilityIdentifier("upload-terms-\(job.index)")
        }
    }

    private func resume() {
        Task {
            needsSignIn = await !session.resumeUpload(job) && session.account?.id == job.accountID && !session.accountBusy
        }
    }
}
