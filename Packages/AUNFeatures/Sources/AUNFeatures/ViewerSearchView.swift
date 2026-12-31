import AUNCoreBridge
import AUNDesign
import SwiftUI

struct ViewerSearchView: View {
    @Environment(\.l10n) private var l10n
    @AppStorage("viewer.recentSearches") private var history = Data()
    @State private var text = ""
    @State private var submitted = ""
    @State private var kind = "all"
    @State private var filters = ViewerSearchQuery(text: "")
    @State private var showingFilters = false
    @State private var categories: [ViewerExplorePage.Category] = []
    @State private var suggestions: [ViewerSuggestion] = []
    @State private var results: [ViewerSearchItem] = []
    @State private var cursor: String?
    @State private var failed = false
    @State private var loading = false
    @State private var revision = 0
    let service: any ViewerSearching
    let environment: AppEnvironment
    /// Explore, first on the empty page of a phone, whose bar has no button for it.
    var openExplore: (() -> Void)?
    let openVideo: (String) -> Void

    @ViewBuilder private func collectionResult(_ item: ViewerSearchItem) -> some View {
        let title = item.displayTitle(l10n.language)
        let artwork = item.channel?.collectionArtwork ?? item.playlist?.collectionArtwork ?? item.post?.collectionArtwork
        let icon =
            item.type == "channel" ? "person.crop.circle" : item.type == "playlist" ? "list.bullet.rectangle" : "text.bubble"
        let poster = ViewerCollectionPoster(title: title, thumbnail: artwork, icon: icon, roundArtwork: item.type == "channel")
        if ["playlist", "channel"].contains(item.type), let collections = service as? any ViewerCollectionsServing {
            NavigationLink {
                ViewerCollectionView(
                    id: item.id, title: title, playlist: item.type == "playlist", service: collections, openVideo: openVideo)
            } label: {
                poster
            }
            .accessibilityIdentifier("search-\(item.type)-\(item.id)")
            #if os(tvOS)
                .buttonStyle(.card)
            #else
                .buttonStyle(.plain)
            #endif
        } else if let url = item.webURL(environment, language: l10n.language) {
            #if os(tvOS)
                NavigationLink {
                    VStack {
                        Text(title)
                        if let qr = TVReportPage.qrImage(for: url.absoluteString) {
                            Image(uiImage: qr).interpolation(.none).resizable().scaledToFit().frame(height: 400)
                        }
                        Text(verbatim: url.absoluteString)
                    }
                } label: {
                    poster
                }
                .buttonStyle(.card)
            #else
                Link(destination: url) { poster }.buttonStyle(.plain)
            #endif
        }
    }

    private var recent: [String] { (try? JSONDecoder().decode([String].self, from: history)) ?? [] }
    private var query: ViewerSearchQuery {
        var value = filters
        value.text = submitted
        if !["all", "video", "short"].contains(kind) { value.duration = nil }
        if kind != "all" { value.type = kind == "short" ? "video" : kind }
        if ["short", "video"].contains(kind) { value.format = kind }
        value.cursor = cursor
        return value
    }

    var body: some View {
        List {
            if text.isEmpty, let openExplore {
                Button(action: openExplore) {
                    Label(l10n("viewer.explore.title"), systemImage: "safari").foregroundStyle(Fanous.textPrimary)
                }
                .accessibilityIdentifier("search-explore")
                .fanousRows()
            }
            if text.isEmpty && !recent.isEmpty {
                Section(l10n("viewer.search.recent")) {
                    ForEach(recent, id: \.self) { term in Button(term) { submit(term) } }
                    Button(l10n("viewer.search.clear")) { history = Data() }
                }
                .fanousRows()
            } else if submitted.isEmpty {
                suggestionRows.fanousRows()
            } else {
                Group {
                    Picker(l10n("viewer.search.type"), selection: $kind) {
                        ForEach(["all", "video", "short", "channel", "playlist", "post"], id: \.self) {
                            Text(l10n("viewer.search." + $0)).tag($0)
                        }
                    }
                    .accessibilityIdentifier("viewer-search-results")
                    .onChange(of: kind) { resetResults() }
                    Button(l10n("viewer.filter.title")) { showingFilters = true }
                }
                .fanousRows()
                if !results.isEmpty { Section { resultCards.fanousCardsRow() } }
                resultsEnd.fanousRows()
            }
        }
        .fanousListPage()
        .onAppear {
            if submitted.isEmpty, UserDefaults.standard.bool(forKey: "AUNUseFixtures"),
                let term = UserDefaults.standard.string(forKey: "AUNReviewQuery")
            {
                submit(term)
            }
        }
        #if os(tvOS)
            .fullScreenCover(isPresented: $showingFilters) {
                ZStack {
                    Rectangle().fill(Fanous.background).ignoresSafeArea()
                    filterForm
                }
            }
        #else
            .sheet(isPresented: $showingFilters) { filterForm }
        #endif
        .onChange(of: filters) { resetResults() }
        .overlay {
            if text.isEmpty && recent.isEmpty {
                EmptyStateView(title: l10n("viewer.search.prompt")).allowsHitTesting(false)
            }
        }
        .navigationTitle(l10n("viewer.search.title"))
        #if os(iOS)
            // A page over the phone's bar: the field stands under the header, where the system would leave it out of sight.
            .contentMargins(.top, openExplore == nil ? nil : FanousScale.spacingMd, for: .scrollContent)
            .searchable(
                text: $text, placement: openExplore == nil ? .automatic : .navigationBarDrawer(displayMode: .always),
                prompt: l10n("viewer.search.title"))
        #else
            .searchable(text: $text, prompt: l10n("viewer.search.title"))
        #endif
        .autocorrectionDisabled()
        .onSubmit(of: .search) { submit(text) }
        .task(id: text) {
            guard submitted != text else { return }
            submitted = ""
            suggestions = []
            guard !text.isEmpty else { return }
            do {
                try await Task.sleep(for: .milliseconds(220))
                let found = try await service.suggestions(for: text)
                try Task.checkCancellation()
                suggestions = found
            } catch {}
        }
        // A new search with a category picked earlier: it may be gone since.
        .task(id: submitted) { if !submitted.isEmpty, filters.category != nil { await readCategories() } }
        .task(id: revision) {
            guard !submitted.isEmpty else { return }
            let request = query
            loading = true
            failed = false
            do {
                let page = try await service.search(request)
                try Task.checkCancellation()
                guard request == query else { return }
                var seen = Set(results.map(\.identity))
                results += page.results.filter { seen.insert($0.identity).inserted }
                cursor = page.nextCursor
            } catch {
                guard !Task.isCancelled else { return }
                failed = true
            }
            loading = false
        }
    }

    @ViewBuilder private var suggestionRows: some View {
        #if os(tvOS)
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button(l10n("viewer.search.run", text)) { submit(text) }
                    .accessibilityIdentifier("viewer-submit-search")
            }
        #endif
        ForEach(Array(suggestions.enumerated()), id: \.offset) { _, item in
            let title = item.titleLocalized?.value(for: l10n.language, fallback: item.text) ?? item.text
            Button(title) { submit(title) }
        }
    }

    private var resultCards: some View {
        ViewerPosterGrid {
            ForEach(results.filter { $0.type == "video" }, id: \.identity) { item in
                if let video = item.video {
                    ViewerPosterButton(video: video.card(id: item.id)) { openVideo(item.id) }
                }
            }
            ForEach(results.filter { $0.type != "video" }, id: \.identity) { item in
                collectionResult(item)
            }
        }
    }

    /// Under the results: the page is loading, failed, found nothing or has more.
    @ViewBuilder private var resultsEnd: some View {
        if loading {
            ProgressView()
        } else if failed {
            Button(l10n("common.retry")) { revision += 1 }
        } else if results.isEmpty {
            ViewerSearchNothingFound(
                query: submitted, service: service, openVideo: openVideo,
                clearFilters: isFiltered ? { clearFilters() } : nil)
        } else if cursor != nil {
            Button(l10n("viewer.search.more")) { revision += 1 }
        }
    }

    private var filterForm: some View {
        #if os(macOS)
            filterPage
                .formStyle(.grouped)
                .macSheetTitle(l10n("viewer.filter.title"))
                .macSheetFooter {
                    Button(l10n("viewer.filter.clear")) { filters = Self.noFilters }
                        .buttonStyle(FanousButtonStyle(.secondary))
                    Spacer(minLength: 0)
                    Button(l10n("viewer.filter.apply")) { showingFilters = false }
                        .buttonStyle(FanousButtonStyle(.primary))
                        .keyboardShortcut(.defaultAction)
                }
                .onExitCommand { showingFilters = false }
                .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
                .frame(width: 440, height: 390)
        #else
            NavigationStack {
                filterPage
                    .barTitle(l10n("viewer.filter.title"))
                    #if os(iOS)
                        .navigationBarTitleDisplayMode(.inline)
                    #endif
                    .fanousHeaderBar(title: l10n("viewer.filter.title"))
            }
        #endif
    }

    private var filterPage: some View {
        Form {
            #if os(tvOS)
                TVPageTitle(l10n("viewer.filter.title"))
            #endif
            Group {
                filterPicker("date", ["hour", "today", "week", "month", "year"], selection: $filters.date)
                if ["all", "video", "short"].contains(kind) {
                    filterPicker("duration", ["short", "medium", "long"], selection: $filters.duration)
                }
                filterPicker("language", ["en", "ar"], selection: $filters.language)
                if !categories.isEmpty {
                    choice(
                        "category",
                        categories.map { ($0.label.value(for: l10n.language, fallback: $0.value), Optional($0.value)) },
                        selection: $filters.category)
                }
                filterPicker("sort", ["relevance", "date", "popular"], selection: $filters.sort)
                Toggle(l10n("viewer.filter.verified"), isOn: $filters.verified)
                #if !os(macOS)
                    Button(l10n("viewer.filter.clear")) { filters = Self.noFilters }
                    Button(l10n("viewer.filter.apply")) { showingFilters = false }
                #endif
            }
            #if os(tvOS)
                .buttonStyle(TVRowButtonStyle(fullWidth: true, raised: true))
            #endif
            .fanousRows()
        }
        .fanousListPage()
        .task { await readCategories() }
    }

    /// What the server offers now: a picked category that is no longer there stops filtering. A failed read changes nothing.
    private func readCategories() async {
        guard let explore = service as? any ViewerExploring,
            let offered = try? await explore.explore(language: nil).categories, !Task.isCancelled
        else { return }
        categories = offered
        filters = filters.keeping(offered)
    }

    private func filterPicker(_ field: String, _ options: [String], selection: Binding<String?>) -> some View {
        choice(
            field,
            options.map { (l10n("viewer.filter." + field + "." + $0), $0 == "relevance" ? nil : Optional($0)) },
            selection: selection)
    }

    /// One filter. All of them but the order start with All.
    private func choice(_ field: String, _ options: [(title: String, value: String?)], selection: Binding<String?>) -> some View {
        let all: [(title: String, value: String?)] = field == "sort" ? [] : [(l10n("viewer.search.all"), nil)]
        let title = l10n("viewer.filter." + field)
        #if os(tvOS)
            return TVPickerRow(title, selection: selection, options: (all + options).map { .init($0.title, $0.value) })
        #else
            return Picker(title, selection: selection) {
                ForEach(all + options, id: \.value) { Text($0.title).tag($0.value) }
            }
        #endif
    }

    private static let noFilters = ViewerSearchQuery(text: "")
    private var isFiltered: Bool { kind != "all" || filters != Self.noFilters }

    /// Both start the search again when they change.
    private func clearFilters() {
        kind = "all"
        filters = Self.noFilters
    }

    private func submit(_ value: String) {
        let term = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return }
        history = (try? JSONEncoder().encode(Array(([term] + recent.filter { $0 != term }).prefix(12)))) ?? history
        submitted = term
        text = term
        resetResults()
    }

    private func resetResults() {
        results = []
        cursor = nil
        loading = true
        revision += 1
    }
}

extension ViewerSearchQuery {
    /// Without the category when it is not one of `offered`: its row would not show it.
    func keeping(_ offered: [ViewerExplorePage.Category]) -> Self {
        guard let category, !offered.contains(where: { $0.value == category }) else { return self }
        var query = self
        query.category = nil
        return query
    }
}

private extension ViewerSearchItem {
    var identity: String { type + "/" + id }

    func displayTitle(_ language: AppLanguage) -> String {
        let payload = type == "channel" ? channel : (video ?? playlist ?? post)
        let fallback = payload?.title ?? payload?.name ?? payload?.content ?? id
        return (payload?.titleLocalized ?? payload?.nameLocalized)?.value(for: language, fallback: fallback) ?? fallback
    }

    func webURL(_ environment: AppEnvironment, language: AppLanguage) -> URL? {
        guard ["channel", "playlist", "post"].contains(type), SafeInput.isSafePathSegment(id) else { return nil }
        return environment.webBaseURL.appending(path: language.rawValue)
            .appending(path: type == "channel" ? "channels" : type).appending(component: id)
    }
}
