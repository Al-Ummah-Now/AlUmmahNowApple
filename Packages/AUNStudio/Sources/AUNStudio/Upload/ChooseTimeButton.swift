import AUNDesign
import SwiftUI

/// "Choose a time": the publish time passed while the upload waited, so a new one is chosen right at its row.
struct ChooseTimeButton: View {
    @Environment(\.l10n) private var l10n
    let job: UploadJob
    let queue: UploadQueue
    @State private var isChoosing = false

    var body: some View {
        Button(l10n("studio.upload.chooseTime")) { isChoosing = true }
            .buttonStyle(FanousButtonStyle(.primary))
            .accessibilityIdentifier("upload-choose-time-\(job.index)")
            .sheet(isPresented: $isChoosing) { PublishTimeView(job: job, queue: queue) }
    }
}

struct PublishTimeView: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.dismiss) private var dismiss
    let job: UploadJob
    let queue: UploadQueue
    /// The time it opened with.
    @State private var offered: Date
    @State private var date: Date
    @State private var isSaving = false
    @State private var problem: String?

    init(job: UploadJob, queue: UploadQueue) {
        self.job = job
        self.queue = queue
        let offered = UploadComposer.earliestSchedule()
        _offered = State(initialValue: offered)
        _date = State(initialValue: offered)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker(
                        l10n("studio.upload.publishAt"), selection: $date,
                        in: Date().addingTimeInterval(UploadComposer.minimumLead)...
                    )
                    .dateFields(l10n)
                    .accessibilityIdentifier("upload-new-time")
                    if let problem {
                        Text(problem).fanousFont(.caption).foregroundStyle(Fanous.errorText)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("upload-new-time-problem")
                    }
                } header: {
                    Text(job.title).fanousSectionText()
                } footer: {
                    Text(l10n("studio.upload.scheduleHelp")).fanousSectionText()
                }
                .studioRows()
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .fanousPage()
            .navigationTitle(l10n("studio.upload.chooseTime"))
            .sheetActions(cancelIdentifier: "upload-new-time-cancel", hasDraft: date != offered, isSending: isSaving) {
                Button(l10n("studio.upload.schedule")) { Task { await save() } }
                    .disabled(isSaving)
                    .accessibilityIdentifier("upload-new-time-save")
            }
        }
        .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
        #if os(macOS)
            .frame(minWidth: 420, minHeight: 260)
        #endif
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        problem = await queue.choosePublishTime(date, for: job.id, l10n)
        if let problem {
            AccessibilityNotification.Announcement(problem).post()
        } else {
            dismiss()
        }
    }
}
