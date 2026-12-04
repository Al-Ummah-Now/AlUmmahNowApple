import AUNDesign
import SwiftUI

/// A file's pre-encoded renditions (D11): progress and Skip while running, then what happened.
struct PreEncodeRow: View {
    @Environment(\.l10n) private var l10n
    let job: UploadJob
    let state: UploadJob.PreEncodeState
    let queue: UploadQueue

    var body: some View {
        switch state {
        case .running:
            let fraction = job.preEncodeFraction ?? 0
            let percent = DisplayFormat.percent(fraction, l10n.language)
            VStack(alignment: .leading, spacing: FanousScale.spacingXxs) {
                HStack(alignment: .firstTextBaseline) {
                    Label(runningText(percent), systemImage: "cpu")
                        .fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                    Spacer(minLength: FanousScale.spacingSm)
                    Button(l10n("studio.upload.preEncode.skip")) { queue.skipPreEncode(job.id) }
                        .buttonStyle(.borderless).fanousFont(.caption)
                        .accessibilityIdentifier("upload-preencode-skip-\(job.index)")
                }
                ProgressView(value: fraction)
                    .tint(Fanous.accent)
                    .accessibilityLabel(l10n("studio.upload.preEncode.progress"))
                    .accessibilityValue(percent)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("upload-preencode-\(job.index)")
        case .ready, .skipped, .failed:
            let symbol = state == .ready ? "checkmark.circle" : "info.circle"
            Label(l10n("studio.upload.preEncode.\(state.rawValue)"), systemImage: symbol)
                .fanousFont(.caption)
                .foregroundStyle(state == .ready ? Fanous.successText : Fanous.textSecondary)
                .accessibilityIdentifier("upload-preencode-\(job.index)")
        }
    }

    private func runningText(_ percent: String) -> String {
        if let rung = job.preEncodeRung { return l10n("studio.upload.preEncode.encoding", rung, percent) }
        if (job.preEncodeFraction ?? 0) >= PreEncoder.encodeShare { return l10n("studio.upload.preEncode.sending", percent) }
        return l10n("studio.upload.preEncode.starting")
    }
}
