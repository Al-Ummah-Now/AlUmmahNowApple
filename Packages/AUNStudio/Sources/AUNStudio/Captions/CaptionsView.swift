import AUNCoreBridge
import AUNDesign
import SwiftUI

/// Paginated, filterable video list for the Captions sidebar so channels with >50 videos or unpublished videos can be reached.
@MainActor @Observable
final class CaptionsVideoListModel {
    static let statuses: [StudioStatus] = [.published, .scheduled, .drafts, .processing, .inReview]
    static let pageSize = 50

    let services: StudioServices
    let channelID: String
    let accountID: String?

    var status: StudioStatus = .published
    var search = ""
    var selected: StudioVideo.ID?
    private(set) var videos: [StudioVideo] = []
    private(set) var cursor: String?
    private(set) var failed = false
    private(set) var loaded = false
    private(set) var loadingMore = false
    private(set) var loadMoreFailed = false

    private var generation = 0

    init(services: StudioServices, channelID: String, accountID: String? = nil) {
        self.services = services
        self.channelID = channelID
        self.accountID = accountID
    }

    var loadKey: String { "\(status.rawValue)|\(search)" }

    func load(debounce: Bool = true) async {
        generation += 1
        let expected = generation
        cursor = nil
        loadingMore = false
        loadMoreFailed = false
        if debounce && !search.isEmpty { try? await Task.sleep(for: .milliseconds(300)) }
        guard !Task.isCancelled, generation == expected else { return }
        do {
            let page = try await services.studio.content(
                channelID: channelID, query: ContentQuery(status: status, text: search, limit: Self.pageSize), cursor: nil,
                accountID: accountID)
            guard !Task.isCancelled, generation == expected else { return }
            videos = page.items
            cursor = page.cursor
            if selected == nil || !videos.contains(where: { $0.id == selected }) {
                selected = videos.first?.id
            }
            failed = false
        } catch is CancellationError {
            return
        } catch let error as CoreError where error == .cancelled {
            return
        } catch {
            guard !Task.isCancelled, generation == expected else { return }
            AUNLog.studio.error("Captions videos failed: \(error)")
            failed = true
        }
        if generation == expected { loaded = true }
    }

    func loadMore() async {
        guard let nextCursor = cursor, !loadingMore else { return }
        let expected = generation
        loadingMore = true
        loadMoreFailed = false
        defer { if generation == expected { loadingMore = false } }
        do {
            let page = try await services.studio.content(
                channelID: channelID, query: ContentQuery(status: status, text: search, limit: Self.pageSize),
                cursor: nextCursor, accountID: accountID)
            guard !Task.isCancelled, generation == expected else { return }
            let seen = Set(videos.map(\.id))
            videos += page.items.filter { !seen.contains($0.id) }
            cursor = page.cursor
        } catch is CancellationError {
            return
        } catch let error as CoreError where error == .cancelled {
            return
        } catch {
            guard !Task.isCancelled, generation == expected else { return }
            AUNLog.studio.error("Captions load more failed: \(error)")
            loadMoreFailed = true
        }
    }
}

/// Captions: pick a video of the channel, then its versions, transcription, translation and the cue editor.
struct CaptionsView: View {
    @Environment(\.l10n) private var l10n
    let services: StudioServices
    let channelID: String
    @State private var list: CaptionsVideoListModel

    init(services: StudioServices, channelID: String, accountID: String? = nil) {
        self.services = services
        self.channelID = channelID
        _list = State(initialValue: CaptionsVideoListModel(services: services, channelID: channelID, accountID: accountID))
    }

    var body: some View {
        HStack(spacing: 0) {
            videoList.frame(width: 280)
            Divider()
            Group {
                if let video = list.videos.first(where: { $0.id == list.selected }) {
                    CaptionsPanel(services: services, channelID: channelID, video: video).id(video.id)
                } else {
                    EmptyStateView(title: l10n("studio.captions.pick"), message: l10n("studio.captions.pickMessage"))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .fanousPage()
        .navigationTitle(l10n("studio.captions.title"))
        .task(id: list.loadKey) { await list.load() }
    }

    private var videoList: some View {
        VStack(spacing: 0) {
            VStack(spacing: FanousScale.spacingSm) {
                TextField(l10n("studio.content.search"), text: $list.search)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("captions-search")
                Picker(l10n("studio.content.status"), selection: $list.status) {
                    ForEach(CaptionsVideoListModel.statuses, id: \.self) { status in
                        Text(l10n("studio.tab.\(status.rawValue)")).tag(status)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel(l10n("studio.content.status"))
                .accessibilityIdentifier("captions-status")
            }
            .padding(FanousScale.spacingMd)
            if list.failed && list.videos.isEmpty {
                ErrorStateView { Task { await list.load(debounce: false) } }
            } else if !list.loaded {
                ThemeLoader().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if list.videos.isEmpty {
                EmptyStateView(
                    title: l10n(list.status == .published ? "studio.captions.noVideos" : "studio.content.empty"),
                    message: "")
            } else {
                List(selection: $list.selected) {
                    ForEach(list.videos) { video in
                        VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
                            Text(video.displayTitle(l10n.language)).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                                .lineLimit(2)
                            if let duration = video.durationSeconds {
                                Text(DisplayFormat.duration(duration, l10n.language)).fanousFont(.caption)
                                    .foregroundStyle(Fanous.textSecondary)
                            }
                        }
                        .tag(video.id)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("captions-video-\(video.id)")
                    }
                    if list.cursor != nil {
                        HStack {
                            Spacer()
                            if list.loadingMore {
                                ProgressView().accessibilityLabel(l10n("common.loading"))
                            } else {
                                Button(l10n(list.loadMoreFailed ? "common.retry" : "studio.captions.loadMore")) {
                                    Task { await list.loadMore() }
                                }
                                .buttonStyle(FanousButtonStyle(.secondary))
                                .accessibilityIdentifier("captions-load-more")
                            }
                            Spacer()
                        }
                        .listRowBackground(Color.clear)
                    }
                }
                .scrollContentBackground(.hidden)
            }
        }
    }
}

/// The name of a language code in the app language (`videoLanguage.*`, else the system's name).
func languageName(_ code: String, _ l10n: L10n) -> String {
    let key = "videoLanguage.\(code)"
    let known = l10n(key)
    if !known.hasPrefix("⟦") { return known }
    return l10n.language.locale.localizedString(forLanguageCode: code) ?? code
}

/// One video's caption versions, what makes new ones, and the caption minutes. On iPhone and iPad it is a page of the
/// video's edit sheet; on the Mac it stands beside the video list.
struct CaptionsPanel: View {
    @Environment(\.l10n) private var l10n
    @State private var model: CaptionsModel
    @State private var editing: CaptionVersion?
    @State private var translating: CaptionVersion?
    @State private var onDevice = false
    @State private var language: String
    let video: StudioVideo

    init(services: StudioServices, channelID: String, video: StudioVideo) {
        self.video = video
        _model = State(
            initialValue: CaptionsModel(
                videoID: video.id, channelID: channelID, videoLanguage: video.language, services: services))
        _language = State(initialValue: video.language ?? "ar")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                Text(video.displayTitle(l10n.language)).fanousFont(.title).foregroundStyle(Fanous.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                switch model.load {
                case .loading: ThemeLoader().frame(maxWidth: .infinity, minHeight: 200)
                case .failed: ErrorStateView { Task { await model.refresh() } }
                case .loaded:
                    CaptionVersionsSection(model: model, editing: $editing, translating: $translating)
                    create
                }
            }
            .padding(FanousScale.spacingLg)
            .frame(maxWidth: 820, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: model.isWorking) { await model.poll() }
        .overlay(alignment: .bottom) { MessageBanner(message: $model.message) }
        #if os(iOS)
            .fullScreenCover(item: $editing) { editor($0) }
        #else
            .sheet(item: $editing) { editor($0) }
        #endif
        .sheet(isPresented: $onDevice) {
            OnDeviceTranscribeView(captions: model, language: language)
        }
        .sheet(item: $translating) { CaptionTranslateView(captions: model, source: $0) }
    }

    private func editor(_ version: CaptionVersion) -> some View {
        CaptionEditorView(
            model: CaptionEditorModel(
                videoID: model.videoID, channelID: model.channelID, version: version, services: model.services)
        ) {
            Task { await model.refresh() }
        }
    }

    // MARK: Create

    private var create: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
            Text(l10n("studio.captions.jobs.title")).fanousFont(.headline).foregroundStyle(Fanous.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(l10n("studio.captions.jobs.body")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
                Text(l10n("studio.captions.jobs.languageLabel")).fanousFont(.label).foregroundStyle(Fanous.textPrimary)
                    .accessibilityHidden(true)
                Picker(l10n("studio.captions.jobs.languageLabel"), selection: $language) {
                    ForEach(VideoLanguage.allCases, id: \.rawValue) {
                        Text(languageName($0.rawValue, l10n)).tag($0.rawValue)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .accessibilityLabel(l10n("studio.captions.jobs.languageLabel"))
                .accessibilityIdentifier("captions-language")
            }
            if let minutes = model.minutes { MinutesMeter(minutes: minutes) }
            // Side by side where they fit, else one under the other.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: FanousScale.spacingLg) { ways }
                VStack(alignment: .leading, spacing: FanousScale.spacingMd) { ways }
            }
        }
        .padding(FanousScale.spacingLg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fanousMaterial(.card) { .rounded($0.lg) }
    }

    @ViewBuilder private var ways: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
            Button(l10n("studio.captions.jobs.server")) { Task { await model.transcribe(language: language) } }
                .buttonStyle(FanousButtonStyle(.primary))
                .disabled(model.busy || !(model.minutes?.canStart ?? true) || model.minutes?.minutesNeeded == nil)
                .accessibilityIdentifier("captions-transcribe-server")
            if let note = costNote { way(note) }
        }
        if model.services.transcription?.isAvailable == true {
            VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
                Button(l10n("studio.captions.onDevice.action")) { onDevice = true }
                    .buttonStyle(FanousButtonStyle(.secondary))
                    .accessibilityIdentifier("captions-transcribe-device")
                way(l10n("studio.captions.onDevice.hint"))
            }
        }
        if model.canTranslate {
            VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
                Button(l10n("studio.captions.translate.action")) { translating = model.defaultSource }
                    .buttonStyle(FanousButtonStyle(.secondary))
                    .accessibilityIdentifier("captions-translate")
                way(l10n("studio.captions.translate.hint"))
            }
        }
    }

    private func way(_ note: String) -> some View {
        Text(note).fanousFont(.caption).foregroundStyle(Fanous.textSecondary).fixedSize(horizontal: false, vertical: true)
    }

    private var costNote: String? { model.minutes.flatMap { Self.costNote($0, l10n) } }

    /// What a run takes, or why it can't start; `nil` when nothing is left (the meter says so). A translation takes the
    /// video's length once per language.
    nonisolated static func costNote(_ minutes: CaptionMinutes, languages: Int = 1, _ l10n: L10n) -> String? {
        guard let needed = minutes.minutesNeeded.map({ $0 * Double(languages) }) else {
            return l10n("studio.captions.jobs.notReady")
        }
        if minutes.hasNoPlan { return l10n("studio.captions.jobs.noPlan") }
        if minutes.unlimited { return l10n("studio.captions.jobs.costUnlimited", l10n.minutes(needed, .caption)) }
        let remaining = minutes.remaining ?? 0
        if remaining <= 0 { return nil }
        if needed > remaining {
            return l10n(
                "studio.captions.jobs.costOver", l10n.minutes(needed, .used), l10n.minutes(remaining, .left),
                l10n.minutes(needed - remaining, .over))
        }
        return l10n("studio.captions.jobs.cost", l10n.minutes(needed, .of), l10n.minutes(remaining, .remaining))
    }
}

/// A number of caption minutes as the phrase its place in a sentence takes, so each count agrees with its own noun.
enum CaptionMinutesPhrase: String, CaseIterable {
    /// "11 caption minutes", «١١ دقيقة تفريغ», after a verb
    case caption
    /// "11 minutes", «دقيقتين», after a verb
    case used
    /// "11", «دقيقتان»: what is left
    case left
    /// "11 minutes", «بدقيقتين»: how far over
    case over
    /// "11", «دقيقتي تفريغ»: the part taken of what remains
    case of
    /// "11 remaining caption minutes", «دقيقتين متبقيتين لك»
    case remaining
    /// "+11 extra minutes", «دقيقتان إضافيتان», on its own line
    case extra
}

extension L10n {
    func minutes(_ value: Double, _ phrase: CaptionMinutesPhrase) -> String {
        let count = Int(value.rounded())
        return self(
            "studio.captions.jobs.minutes.\(phrase.rawValue).\(DisplayFormat.pluralCategory(count, language))",
            DisplayFormat.number(count, language))
    }
}

/// A version's state in a word or two.
struct CaptionStatusBadge: View {
    let text: String
    let emphasised: Bool

    var body: some View {
        Text(text)
            .fanousFont(.caption)
            .foregroundStyle(emphasised ? Fanous.successText : Fanous.textSecondary)
            .padding(.horizontal, FanousScale.spacingSm)
            .padding(.vertical, 2)
            .overlay(Capsule().stroke(emphasised ? Fanous.successText : Fanous.outline, lineWidth: 1))
    }
}

/// Caption minutes used this month, as the web meter words it.
struct MinutesMeter: View {
    @Environment(\.l10n) private var l10n
    let minutes: CaptionMinutes

    var body: some View {
        let format = { (value: Double) in DisplayFormat.number(value, l10n.language, fraction: 0...0) }
        let date = minutes.resetsAt.map { DisplayFormat.date($0, .dateTime.day().month(.wide), l10n.language) } ?? ""
        VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
            if minutes.unlimited {
                Text(l10n("studio.captions.jobs.meterUnlimited"))
            } else if let limit = minutes.monthLimit, !minutes.hasNoPlan {
                ProgressView(value: min(minutes.monthUsed, limit), total: max(limit, 1))
                    .accessibilityLabel(l10n("studio.captions.jobs.meterLabel"))
                if minutes.overdraft > 0 {
                    Text(
                        l10n(
                            "studio.captions.jobs.meterOver", format(minutes.monthUsed), format(limit),
                            format(minutes.overdraft)))
                } else {
                    Text(l10n("studio.captions.jobs.meter", format(minutes.monthUsed), format(limit), date))
                }
                if minutes.held > 0 { Text(l10n("studio.captions.jobs.meterHeld", l10n.minutes(minutes.held, .used))) }
                if minutes.packsRemaining > 0 { Text(l10n.minutes(minutes.packsRemaining, .extra)) }
                if let remaining = minutes.remaining, remaining <= 0 {
                    Text(
                        minutes.overdraft > 0
                            ? l10n("studio.captions.jobs.outOver", l10n.minutes(minutes.overdraft, .over), date)
                            : l10n("studio.captions.jobs.outUsed", date)
                    )
                    .foregroundStyle(Fanous.errorText)
                } else if minutes.warning {
                    Text(l10n("studio.captions.jobs.meterWarning"))
                }
            } else {
                Text(l10n("studio.captions.jobs.noPlan"))
            }
        }
        .fanousFont(.caption)
        .foregroundStyle(Fanous.textSecondary)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("captions-minutes")
    }
}
