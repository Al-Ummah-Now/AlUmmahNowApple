import AUNCoreBridge
import AUNDesign
import SwiftUI

/// Under a failed upload's row in the content list: that its upload failed, in the warning style, and a compact
/// Upload again, so the title keeps the row's whole width. While its file is going back in, how far that is instead.
struct UploadAgainAction: View {
    @Environment(\.l10n) private var l10n
    let video: StudioVideo
    let session: StudioSession
    let open: () -> Void

    var body: some View {
        if let job = ReuploadModel.activeJob(for: video.id, accountID: session.account?.id, in: session.uploads.jobs),
            job.state != .failed
        {
            Button(action: open) {
                VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
                    Text(status(job))
                        .fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                    ProgressView(value: job.fraction).progressViewStyle(.linear).tint(Fanous.primary).accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(l10n("studio.reupload.action"))
            .accessibilityValue(status(job))
            .accessibilityIdentifier("upload-again-progress-\(video.id)")

        } else {
            // Side by side when they fit, the button under the notice when they do not (large text, narrow columns).
            ViewThatFits(in: .horizontal) {
                HStack(spacing: FanousScale.spacingSm) {
                    failed
                    Spacer(minLength: 0)
                    button
                }
                VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                    failed
                    button
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func status(_ job: UploadJob) -> String {
        switch job.state {
        case .paused: l10n("studio.upload.state.paused")
        case .waiting, .preparing: l10n("studio.reupload.preparing")
        default: l10n("studio.reupload.uploading", DisplayFormat.percent(job.fraction, l10n.language))
        }
    }

    /// The web's and Android's warning: the accent border over a 16% accent tint.
    private var failed: some View {
        // Not a Label: inside a list row a Label takes the row's icon layout and squeezes its title (AttentionChips).
        HStack(spacing: FanousScale.spacingXs) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Fanous.accent).accessibilityHidden(true)
            Text(l10n("studio.reupload.rowFailed")).foregroundStyle(Fanous.textPrimary).lineLimit(1)
        }
        .fanousFont(.caption)
        .fixedSize()
        .padding(.horizontal, FanousScale.spacingSm)
        .padding(.vertical, 4)
        .background(Capsule().fill(Fanous.accent.opacity(0.16)))
        .overlay(Capsule().strokeBorder(Fanous.accent, lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("upload-failed-\(video.id)")
    }

    private var button: some View {
        Button(action: open) { Label(l10n("studio.reupload.action"), systemImage: "arrow.up.circle") }
            .buttonStyle(FanousButtonStyle(.primary, textRole: .caption))
            .fixedSize()
            .accessibilityIdentifier("upload-again-\(video.id)")
    }
}

/// The Upload again sheet for one failed video of a channel.
struct ReuploadSheet: View {
    @Environment(\.l10n) private var l10n
    let video: StudioVideo
    let channelID: String
    let session: StudioSession

    var body: some View {
        if let account = session.account?.id {
            ReuploadView(
                session: session,
                model: ReuploadModel(
                    video: video, channelID: channelID, accountID: account, language: l10n.language,
                    queue: session.uploads)
            )
            #if os(macOS)
                .frame(minWidth: 560, minHeight: 520)
            #endif
        }
    }
}
