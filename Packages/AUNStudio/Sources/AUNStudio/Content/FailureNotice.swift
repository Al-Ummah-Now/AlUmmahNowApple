import AUNCoreBridge
import AUNDesign
import SwiftUI

/// A failed video's words, the web's own.
enum FailureText {
    /// Why it failed; nil for a video that did not, or when the server gave no reason. A reason this app does not know
    /// is said as the general one.
    static func reason(_ video: StudioVideo, _ l10n: L10n) -> String? {
        guard video.studioStatus == .failed else { return nil }
        // The server keeps no reason for a scheduled publish that failed, only that it did.
        if video.failureKind == "publish" { return l10n("studio.failure.publish") }
        guard let code = video.failureReason else { return nil }
        return l10n("studio.failure.reason.\(StudioVideo.failureReasons.contains(code) ? code : "unknown")")
    }

    static func outcomeKey(_ outcome: ReprocessOutcome) -> String {
        switch outcome {
        case .queued: "studio.failure.queued"
        case .cooldown: "studio.failure.cooldown"
        case .teamReview: "studio.failure.teamReview"
        case .uploadAgain, .skipped: "studio.failure.notEligible"
        case .unavailable: "studio.error.reprocess"
        }
    }
}

/// Why a video failed, and Process again or Try publishing again where that fixes it. Nothing for other videos.
struct FailureNotice: View {
    @Environment(\.l10n) private var l10n
    let model: ContentModel
    let video: StudioVideo
    /// The editor closes, so the list shows what came of it.
    var onRetry: () -> Void = {}

    var body: some View {
        if let reason = FailureText.reason(video, l10n) {
            Text(reason).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("failure-reason-\(video.id)")
        }
        if let retry = model.retryOffered(video) {
            Button {
                onRetry()
                Task { await model.retry(video) }
            } label: {
                Label(
                    l10n(retry == .processAgain ? "studio.failure.processAgain" : "studio.failure.publishAgain"),
                    systemImage: "arrow.clockwise")
            }
            .buttonStyle(FanousButtonStyle(.primary, textRole: .caption))
            .disabled(model.retrying.contains(video.id))
            .accessibilityIdentifier("retry-\(video.id)")
            // The card's action at its trailing end (owner rule), as Upload again.
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}
