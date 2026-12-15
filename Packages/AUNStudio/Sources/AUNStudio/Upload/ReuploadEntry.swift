import AUNCoreBridge
import AUNDesign
import SwiftUI

/// A failed upload's "Upload again" in the content list, or, while its file is going back into it, how far that is.
struct UploadAgainAction: View {
    @Environment(\.l10n) private var l10n
    let video: StudioVideo
    let session: StudioSession
    let open: () -> Void

    var body: some View {
        if let job = ReuploadModel.activeJob(for: video.id, in: session.uploads.jobs), job.state != .failed {
            VStack(alignment: .trailing, spacing: FanousScale.spacingXs) {
                Text(
                    job.isActive && job.state != .preparing
                        ? l10n("studio.reupload.uploading", DisplayFormat.percent(job.fraction, l10n.language))
                        : l10n("studio.reupload.preparing")
                )
                .fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                ProgressView(value: job.fraction).progressViewStyle(.linear).tint(Fanous.primary).frame(width: 120)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("upload-again-progress-\(video.id)")
            .onTapGesture(perform: open)
        } else {
            Button(l10n("studio.reupload.action"), action: open)
                .buttonStyle(FanousButtonStyle(.primary))
                .accessibilityIdentifier("upload-again-\(video.id)")
        }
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
