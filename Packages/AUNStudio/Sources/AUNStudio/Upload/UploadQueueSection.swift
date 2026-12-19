import AUNCoreBridge
import AUNDesign
import SwiftUI

/// The active account's uploads with progress and actions.
struct UploadQueueSection: View {
    @Environment(\.l10n) private var l10n
    let session: StudioSession

    var body: some View {
        let queue = session.uploads
        let jobs = queue.jobs.filter { $0.accountID == session.account?.id }
        if !jobs.isEmpty || queue.hold != .off {
            Section {
                // At the top, not under the list: with a long queue the controls stay in view with the note.
                holdControls(queue)
                if queue.hold != .off {
                    Text(Self.holdNote(queue, l10n)).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                        .accessibilityIdentifier("upload-hold-note")
                }
                ForEach(jobs) { job in
                    UploadJobRow(job: job, queue: queue, isTermsGateOpen: session.needsCreatorTerms)
                }
            } header: {
                HStack {
                    FormHeader(l10n("studio.upload.queue"))
                    Spacer()
                    if jobs.contains(where: { $0.state == .done }) {
                        Button(l10n("studio.upload.clearDone")) { queue.clearFinished() }
                            .buttonStyle(.borderless)
                            .accessibilityIdentifier("upload-clear-done")
                    }
                }
            } footer: {
                #if os(iOS)
                    Text(l10n("studio.upload.backgroundNote")).fanousSectionText()
                #endif
            }
        }
    }

    /// "Pause new uploads" ⇄ "Resume uploads", and "Pause everything now" (the same controls as web and desktop Studio).
    @ViewBuilder private func holdControls(_ queue: UploadQueue) -> some View {
        HStack(spacing: FanousScale.spacingSm) {
            if queue.hold == .off {
                Button(l10n("studio.upload.pauseNew"), systemImage: "pause.circle") { queue.pauseNewUploads() }
                    .help(l10n("studio.upload.pauseNew.help"))
                    .accessibilityHint(l10n("studio.upload.pauseNew.help"))
                    .accessibilityIdentifier("upload-pause-new")
            } else {
                Button(l10n("studio.upload.resumeAll"), systemImage: "play.circle") { queue.resumeUploads() }
                    .help(l10n("studio.upload.resumeAll.help"))
                    .accessibilityHint(l10n("studio.upload.resumeAll.help"))
                    .accessibilityIdentifier("upload-resume-all")
            }
            if queue.hold != .everything {
                Button(l10n("studio.upload.pauseAll"), systemImage: "stop.circle") { queue.pauseEverythingNow() }
                    .help(l10n("studio.upload.pauseAll.help"))
                    .accessibilityHint(l10n("studio.upload.pauseAll.help"))
                    .accessibilityIdentifier("upload-pause-all")
            }
            Spacer(minLength: 0)
        }
        .buttonStyle(.borderless)
        .fanousFont(.caption)
    }

    /// While paused: what waits, and what still runs and will finish (or what happened to what ran).
    static func holdNote(_ queue: UploadQueue, _ l10n: L10n) -> String {
        if queue.hold == .everything { return l10n("studio.upload.hold.everything") }
        let note = l10n("studio.upload.hold.newWork")
        var running: [String] = []
        if queue.runningUploadCount > 0 { running.append(counted(queue.runningUploadCount, "studio.upload.hold.uploads", l10n)) }
        if queue.runningEncodeCount > 0 { running.append(counted(queue.runningEncodeCount, "studio.upload.hold.encodes", l10n)) }
        switch running.count {
        case 0: return note
        case 1: return note + " " + l10n("studio.upload.hold.stillRunning", running[0])
        default:
            return note + " " + l10n("studio.upload.hold.stillRunning", l10n("studio.upload.hold.and", running[0], running[1]))
        }
    }

    private static func counted(_ count: Int, _ key: String, _ l10n: L10n) -> String {
        l10n("\(key).\(DisplayFormat.pluralCategory(count, l10n.language))", DisplayFormat.count(count, l10n.language))
    }
}
