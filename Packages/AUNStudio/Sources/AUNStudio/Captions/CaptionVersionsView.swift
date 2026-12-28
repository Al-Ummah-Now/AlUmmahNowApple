import AUNCoreBridge
import AUNDesign
import SwiftUI
import UniformTypeIdentifiers

#if os(macOS)
    import AppKit
#endif

/// A version's file for the save panel.
struct CaptionFile: FileDocument {
    static func type(_ format: CaptionFileFormat) -> UTType { UTType(filenameExtension: format.rawValue) ?? .plainText }
    static var readableContentTypes: [UTType] { CaptionFileFormat.allCases.map(type) }
    let data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct CaptionExport {
    let file: CaptionFile
    let format: CaptionFileFormat
    let name: String
}

/// How a version is named and described, in one place for the list, the editor and the translation sheet.
enum CaptionWords {
    /// "Version 3". A run the list does not have yet, and a draft of a server without versions, have no number.
    static func title(_ version: CaptionVersion, _ l10n: L10n) -> String {
        if version.isDraft { return l10n("studio.captions.version.draft") }
        if version.number < 1 { return l10n("studio.captions.version.new") }
        return l10n("studio.captions.version.title", DisplayFormat.number(version.number, l10n.language))
    }

    /// "Viewers see Version 3". The one draft an older server keeps in a language has no number to name.
    static func viewersSee(_ group: CaptionLanguageGroup, _ l10n: L10n) -> String {
        guard let published = group.published else { return l10n("studio.captions.viewersSeeNone") }
        if published.isDraft { return l10n("studio.captions.viewersSeeSome") }
        return l10n("studio.captions.viewersSee", title(published, l10n))
    }

    /// "Automatic transcription · 12 Nov 2026 at 3:20 PM", in local time.
    static func made(_ version: CaptionVersion, _ l10n: L10n) -> String {
        let kind = version.kind.map { l10n("studio.captions.kind.\($0.rawValue)") }
        let date = (version.createdAt ?? version.updatedAt).map {
            DisplayFormat.date($0, Date.FormatStyle(date: .abbreviated, time: .shortened), l10n.language)
        }
        return DisplayFormat.meta([kind, date], l10n.language)
    }

    /// "From Version 2 · Arabic", which stays after that version is deleted.
    static func source(_ version: CaptionVersion, _ l10n: L10n) -> String? {
        guard version.kind == .translate, let language = version.sourceLanguage else { return nil }
        guard let number = version.sourceNumber else {
            return l10n("studio.captions.version.fromLanguage", languageName(language, l10n))
        }
        return DisplayFormat.meta(
            [
                l10n("studio.captions.version.from", DisplayFormat.number(number, l10n.language)),
                languageName(language, l10n),
            ], l10n.language)
    }

    /// "Arabic · Version 3", where the language is not said beside it.
    static func titleWithLanguage(_ version: CaptionVersion, _ l10n: L10n) -> String {
        DisplayFormat.meta([languageName(version.language, l10n), title(version, l10n)], l10n.language)
    }

    /// What a run is doing now.
    static func step(_ job: CaptionJob?, _ l10n: L10n) -> String {
        guard let job else { return l10n("studio.captions.jobs.step.preparing") }
        if let progress = job.progress, progress.total > 0, [.transcribing, .translating].contains(job.status) {
            return l10n(
                "studio.captions.jobs.step.\(job.status.rawValue)", DisplayFormat.number(progress.done, l10n.language),
                DisplayFormat.number(progress.total, l10n.language))
        }
        return l10n(stepKey(job.status))
    }

    /// A run waiting for the site reads like any queued one: people are never told about site limits.
    static func stepKey(_ status: CaptionJob.Status) -> String {
        switch status {
        case .extracting: "studio.captions.jobs.step.extracting"
        case .transcribing: "studio.captions.jobs.step.transcribingStart"
        case .translating: "studio.captions.jobs.step.translatingStart"
        case .postprocessing: "studio.captions.jobs.step.postprocessing"
        default: "studio.captions.jobs.step.queued"
        }
    }
}

/// Every language of a video: what viewers see now, then its versions.
struct CaptionVersionsSection: View {
    @Environment(\.l10n) private var l10n
    let model: CaptionsModel
    @Binding var editing: CaptionVersion?
    @Binding var translating: CaptionVersion?
    @State private var expanded: Set<String> = []
    @State private var deleting: CaptionVersion?
    @State private var cancelling: CaptionJob?
    @State private var width = 0.0

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
            VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                Text(l10n("studio.captions.versionsTitle")).fanousFont(.headline).foregroundStyle(Fanous.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(l10n("studio.captions.versionsHint")).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(model.list.claims, id: \.language) { claim in
                Text(
                    claim.status == .queued
                        ? l10n("studio.captions.preparing", languageName(claim.language, l10n))
                        : l10n("studio.captions.claimFailed")
                )
                .fanousFont(.body).foregroundStyle(claim.status == .failed ? Fanous.errorText : Fanous.textSecondary)
            }
            if model.groups.isEmpty {
                Text(l10n("studio.captions.noVersions")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
                    .accessibilityIdentifier("captions-none")
            }
            ForEach(model.groups) { group in language(group) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: Double.self) {
            $0.size.width
        } action: {
            width = $0
        }
        .sheet(item: $deleting) { version in
            ConfirmSheet(
                title: l10n("studio.captions.deleteTitle", CaptionWords.title(version, l10n)),
                message: l10n(version.isDraft ? "studio.captions.deleteDraftBody" : "studio.captions.deleteBody"),
                actionTitle: l10n("studio.captions.delete")
            ) { Task { await model.delete(version) } }
        }
        .sheet(item: $cancelling) { job in
            let key = job.kind == .translate ? "studio.captions.translate" : "studio.captions.jobs"
            ConfirmSheet(
                title: l10n("\(key).cancelTitle"), message: l10n("studio.captions.jobs.cancelBody"),
                actionTitle: l10n("\(key).cancelConfirm")
            ) { Task { await model.cancel(job) } }
        }
        .fileExporter(
            isPresented: Binding(get: { model.export != nil }, set: { if !$0 { model.export = nil } }),
            document: model.export?.file, contentType: CaptionFile.type(model.export?.format ?? .vtt),
            defaultFilename: model.export?.name
        ) { result in
            if case .failure(let error) = result {
                AUNLog.studio.error("Saving a caption file failed: \(error)")
                model.message = ("studio.captions.downloadFailed", [])
            }
        }
    }

    private func language(_ group: CaptionLanguageGroup) -> some View {
        let all = expanded.contains(group.language)
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
                Text(languageName(group.language, l10n)).fanousFont(.title).foregroundStyle(Fanous.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                viewers(group)
            }
            .padding(FanousScale.spacingMd)
            ForEach(all ? group.versions : group.shortlist) { version in
                Divider()
                CaptionVersionRow(
                    model: model, version: version, wide: width >= 640, editing: $editing, translating: $translating,
                    deleting: $deleting,
                    cancelling: $cancelling
                )
                .padding(FanousScale.spacingMd)
            }
            if group.hasMore {
                Divider()
                Button(
                    all
                        ? l10n("studio.captions.showFewer")
                        : l10n("studio.captions.showAll", DisplayFormat.number(group.versions.count, l10n.language))
                ) {
                    if all { expanded.remove(group.language) } else { expanded.insert(group.language) }
                }
                .buttonStyle(FanousButtonStyle(.ghost))
                .padding(.vertical, FanousScale.spacingXs)
                .accessibilityIdentifier("captions-show-all-\(group.language)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fanousMaterial(.card) { .rounded($0.lg) }
        // A container of its own, or its identifier replaces the ones inside it.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("captions-language-\(group.language)")
    }

    private func viewers(_ group: CaptionLanguageGroup) -> some View {
        Label {
            Text(CaptionWords.viewersSee(group, l10n))
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: group.published == nil ? "eye.slash" : "eye").accessibilityHidden(true)
        }
        .fanousFont(.body)
        .foregroundStyle(group.published == nil ? Fanous.textSecondary : Fanous.successText)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("captions-viewers-\(group.language)")
    }
}

/// One version: what it is, how far it is, and what can be done with it.
private struct CaptionVersionRow: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.dynamicTypeSize) private var typeSize
    let model: CaptionsModel
    let version: CaptionVersion
    /// The actions stand beside the facts. The list decides for every row, so the buttons keep one place in all of them.
    let wide: Bool
    @Binding var editing: CaptionVersion?
    @Binding var translating: CaptionVersion?
    @Binding var deleting: CaptionVersion?
    @Binding var cancelling: CaptionJob?

    /// `ar-3`: the same in every test run, whatever the id.
    private var tag: String { "\(version.language)-\(version.number)" }

    var body: some View {
        let layout =
            wide && !typeSize.isAccessibilitySize
            ? AnyLayout(HStackLayout(alignment: .top, spacing: FanousScale.spacingMd))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: FanousScale.spacingMd))
        layout {
            facts.frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: FanousScale.spacingSm) { actions }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(
            CaptionWords.titleWithLanguage(version, l10n)
        )
        .accessibilityIdentifier("version-\(tag)")
    }

    // MARK: Facts

    private var facts: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
            HStack(spacing: FanousScale.spacingSm) {
                Text(CaptionWords.title(version, l10n)).fanousFont(.label).foregroundStyle(Fanous.textPrimary)
                if version.published {
                    CaptionStatusBadge(
                        text: l10n(
                            version.editedSincePublishing
                                ? "studio.captions.status.outdated" : "studio.captions.status.published"),
                        emphasised: !version.editedSincePublishing)
                } else if version.edited {
                    CaptionStatusBadge(text: l10n("studio.captions.status.edited"), emphasised: false)
                }
            }
            line(CaptionWords.made(version, l10n))
            if let source = CaptionWords.source(version, l10n) { line(source) }
            if let name = version.createdBy, !name.isEmpty { line(l10n("studio.captions.version.by", name)) }
            switch version.state {
            case .inProgress: progress
            case .failed:
                Text(l10n(CaptionsModel.failureKey(version, model.job(of: version)))).fanousFont(.body)
                    .foregroundStyle(Fanous.errorText).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("version-failure-\(tag)")
            case .ready:
                line(DisplayFormat.counted(version.cueCount, "studio.captions.cues", l10n))
                if version.linesNeedingReview > 0 {
                    toCheck(DisplayFormat.counted(version.linesNeedingReview, "studio.captions.linesToCheck", l10n))
                }
                if version.pendingQuran > 0 {
                    toCheck(DisplayFormat.counted(version.pendingQuran, "studio.captions.quranPending", l10n))
                }
            }
        }
    }

    private func line(_ text: String) -> some View {
        Text(text).fanousFont(.caption).foregroundStyle(Fanous.textSecondary).fixedSize(horizontal: false, vertical: true)
    }

    private func toCheck(_ text: String) -> some View {
        Text(text).fanousFont(.caption).foregroundStyle(Fanous.accent).fixedSize(horizontal: false, vertical: true)
    }

    private var progress: some View {
        let job = model.job(of: version)
        return VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
            Text(CaptionWords.step(job, l10n)).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                .accessibilityIdentifier("version-step-\(tag)")
            ProgressView(value: job?.progress.map { min(1, Double($0.done) / Double(max($0.total, 1))) })
                .progressViewStyle(.linear)
                .frame(maxWidth: 240)
                .accessibilityHidden(true)
        }
    }

    // MARK: Actions

    @ViewBuilder private var actions: some View {
        switch version.state {
        case .inProgress:
            // Its last step writes the version, which cannot be stopped.
            if let job = model.job(of: version), job.status != .postprocessing {
                Button(l10n("studio.captions.jobs.cancel")) { cancelling = job }
                    .buttonStyle(FanousButtonStyle(.secondary))
                    .disabled(model.busy)
                    .accessibilityIdentifier("job-cancel-\(job.id)")
            }
        case .failed:
            if model.canRetry(version) {
                Button(l10n("studio.captions.retry")) { Task { await model.retry(version) } }
                    .buttonStyle(FanousButtonStyle(.secondary))
                    .disabled(model.busy)
                    .accessibilityIdentifier("version-retry-\(tag)")
            }
            more
        case .ready:
            Button(l10n("studio.captions.open")) { editing = version }
                .buttonStyle(FanousButtonStyle(.secondary))
                .accessibilityIdentifier("version-open-\(tag)")
            if version.published, !version.editedSincePublishing {
                if !version.isDraft {
                    Button(l10n("studio.captions.unpublish")) { Task { await model.unpublish(version) } }
                        .buttonStyle(FanousButtonStyle(.secondary))
                        .disabled(model.busy)
                        .accessibilityIdentifier("version-unpublish-\(tag)")
                }
            } else {
                Button(l10n("studio.captions.publish")) { Task { await model.publish(version) } }
                    .buttonStyle(FanousButtonStyle(.primary))
                    .disabled(model.busy || version.cueCount == 0)
                    .accessibilityIdentifier("version-publish-\(tag)")
            }
            more
        }
    }

    private var more: some View {
        Menu {
            if version.state == .ready {
                if version.editedSincePublishing, !version.isDraft {
                    Button(l10n("studio.captions.unpublish"), systemImage: "eye.slash") {
                        Task { await model.unpublish(version) }
                    }
                }
                if model.offersTranslation(of: version) {
                    Button(l10n("studio.captions.translateFrom"), systemImage: "character.bubble") { translating = version }
                }
                ForEach(CaptionFileFormat.allCases, id: \.self) { format in
                    Button(
                        l10n("studio.captions.download", format.rawValue.uppercased()), systemImage: "arrow.down.circle"
                    ) { Task { await model.download(version, as: format) } }
                }
            }
            if !version.isDraft {
                Button(l10n("studio.captions.copyID"), systemImage: "doc.on.doc") {
                    copyCaptionVersionID(version.id)
                    model.message = ("studio.captions.idCopied", [])
                }
            }
            Divider()
            // The one viewers see is unpublished or replaced first.
            Button(
                l10n(version.published && !version.isDraft ? "studio.captions.deletePublished" : "studio.captions.delete"),
                systemImage: "trash", role: .destructive
            ) { deleting = version }
            .disabled(version.published && !version.isDraft)
        } label: {
            Image(systemName: "ellipsis").frame(minWidth: 24, minHeight: 24)
        }
        .menuIndicator(.hidden)
        .menuStyle(.button)
        .buttonStyle(FanousIconButtonStyle())
        .disabled(model.busy)
        .accessibilityLabel(l10n("studio.captions.more", CaptionWords.title(version, l10n)))
        .accessibilityIdentifier("version-more-\(tag)")
    }
}

private func copyCaptionVersionID(_ id: String) {
    #if os(iOS)
        UIPasteboard.general.string = id
    #elseif os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(id, forType: .string)
    #endif
}
