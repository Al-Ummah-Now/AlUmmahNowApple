import AUNCoreBridge
import AUNDesign
import SwiftUI

/// The active account's uploads with progress and actions.
struct UploadQueueSection: View {
    @Environment(\.l10n) private var l10n
    let session: StudioSession
    var readTerms: () -> Void = {}

    var body: some View {
        let queue = session.uploads
        let accountID = session.account?.id ?? ""
        let jobs = queue.jobs.filter { $0.accountID == accountID }
        let hold = queue.uploadHold(for: accountID)
        if !jobs.isEmpty || hold != .off {
            #if os(iOS)
                if jobs.contains(where: { $0.state != .done }) { UploadSwipeNote(defaults: queue.holdDefaults) }
            #endif
            Section {
                // At the top, not under the list: with a long queue the controls stay in view with the note.
                holdControls(queue, accountID: accountID)
                if hold != .off {
                    Text(Self.holdNote(queue, accountID: accountID, l10n))
                        .fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                        .accessibilityIdentifier("upload-hold-note")
                }
                ForEach(jobs) { job in
                    UploadJobRow(job: job, session: session, isTermsGateOpen: session.needsCreatorTerms, readTerms: readTerms)
                }
            } header: {
                HStack {
                    FormHeader(l10n("studio.upload.queue"))
                    Spacer()
                    if jobs.contains(where: { $0.state == .done }) {
                        Button(l10n("studio.upload.clearDone")) { queue.clearFinished(for: accountID) }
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

    /// "Pause new uploads" ⇄ "Resume uploads", and "Pause everything now" (the same controls as web and desktop Studio):
    /// side by side, or below each other where large text leaves no room.
    private func holdControls(_ queue: UploadQueue, accountID: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: FanousScale.spacingLg) { holdButtons(queue, accountID: accountID) }
            VStack(alignment: .leading, spacing: FanousScale.spacingMd) { holdButtons(queue, accountID: accountID) }
        }
        .buttonStyle(.borderless)
        .labelStyle(HoldLabelStyle())
        .fanousFont(.caption)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func holdButtons(_ queue: UploadQueue, accountID: String) -> some View {
        let hold = queue.uploadHold(for: accountID)
        if hold == .off {
            Button(l10n("studio.upload.pauseNew"), systemImage: "pause.circle") { queue.pauseNewUploads(for: accountID) }
                .help(l10n("studio.upload.pauseNew.help"))
                .accessibilityHint(l10n("studio.upload.pauseNew.help"))
                .accessibilityIdentifier("upload-pause-new")
        } else {
            Button(l10n("studio.upload.resumeAll"), systemImage: "play.circle") { queue.resumeUploads(for: accountID) }
                .help(l10n("studio.upload.resumeAll.help"))
                .accessibilityHint(l10n("studio.upload.resumeAll.help"))
                .accessibilityIdentifier("upload-resume-all")
        }
        if hold != .everything {
            Button(l10n("studio.upload.pauseAll"), systemImage: "stop.circle") { queue.pauseEverythingNow(for: accountID) }
                .help(l10n("studio.upload.pauseAll.help"))
                .accessibilityHint(l10n("studio.upload.pauseAll.help"))
                .accessibilityIdentifier("upload-pause-all")
        }
    }

    /// While paused: what waits, and what still runs and will finish (or what happened to what ran).
    static func holdNote(_ queue: UploadQueue, accountID: String, _ l10n: L10n) -> String {
        if queue.uploadHold(for: accountID) == .everything { return l10n("studio.upload.hold.everything") }
        let note = l10n("studio.upload.hold.newWork")
        var running: [String] = []
        let uploads = queue.runningUploadCount(for: accountID)
        let encodes = queue.runningEncodeCount(for: accountID)
        if uploads > 0 { running.append(counted(uploads, "studio.upload.hold.uploads", l10n)) }
        if encodes > 0 { running.append(counted(encodes, "studio.upload.hold.encodes", l10n)) }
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

/// The icon right beside its words: a list otherwise gives icons a column of their own.
private struct HoldLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: FanousScale.spacingXs) {
            configuration.icon
            configuration.title.multilineTextAlignment(.leading)
        }
    }
}

#if os(iOS)
    /// What the system does not allow, said once and before it matters: an app that is swiped away sends nothing more.
    private struct UploadSwipeNote: View {
        @Environment(\.l10n) private var l10n
        @AppStorage private var isRead: Bool
        private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
        /// Rounder than the list cuts its rows, which would take the outline off the corners.
        private static let card = RoundedRectangle(cornerRadius: 30, style: .continuous)

        init(defaults: UserDefaults) {
            _isRead = AppStorage(wrappedValue: false, "AUNStudioUploadSwipeNoteRead", store: defaults)
        }

        var body: some View {
            if !isRead {
                Section {
                    VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                        HStack(alignment: .firstTextBaseline, spacing: FanousScale.spacingMd) {
                            Image(systemName: "info.circle").foregroundStyle(Fanous.link).accessibilityHidden(true)
                            Text(l10n(isPad ? "studio.upload.swipeNote.pad" : "studio.upload.swipeNote")).foregroundStyle(
                                Fanous.textPrimary
                            )
                            .fixedSize(horizontal: false, vertical: true)
                        }
                        .fanousFont(.label)
                        Button(l10n("studio.upload.gotIt")) { isRead = true }
                            .buttonStyle(.borderless).fanousFont(.label)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .accessibilityIdentifier("upload-swipe-note-read")
                    }
                    .padding(FanousScale.spacingLg)
                    .background(Fanous.surfaceRaised, in: Self.card)
                    .overlay(Self.card.strokeBorder(Fanous.accent, lineWidth: 1))
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("upload-swipe-note")
                }
            }
        }
    }
#endif
