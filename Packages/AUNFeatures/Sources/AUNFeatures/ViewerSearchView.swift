import AUNCoreBridge
import AUNDesign
import SwiftUI

struct ViewerSearchView: View {
    @Environment(\.l10n) private var l10n
    @AppStorage("viewer.recentSearches") private var history = Data()
    @State private var text = ""
    @State private var submitted = ""
    @State private var kind = "all"
    @State private var suggestions: [ViewerSuggestion] = []
    @State private var results: [ViewerSearchItem] = []
    @State private var cursor: String?
    @State private var failed = false
    @State private var loading = false
    @State private var revision = 0
    let service: any ViewerSearching
    let environment: AppEnvironment
    let openVideo: (String) -> Void

    private var recent: [String] { (try? JSONDecoder().decode([String].self, from: history)) ?? [] }
    private var query: ViewerSearchQuery {
        var value = ViewerSearchQuery(text: submitted)
        if kind != "all" { value.type = kind == "short" ? "video" : kind }
        if ["short", "video"].contains(kind) { value.format = kind }
        value.cursor = cursor
        return value
    }

    var body: some View {
        List {
            if text.isEmpty && !recent.isEmpty {
                Section(l10n("viewer.search.recent")) {
                    ForEach(recent, id: \.self) { term in Button(term) { submit(term) } }
                    Button(l10n("viewer.search.clear")) { history = Data() }
                }
            } else if submitted.isEmpty {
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
            } else {
                Picker(l10n("viewer.search.type"), selection: $kind) {
                    ForEach(["all", "video", "short", "channel", "playlist"], id: \.self) {
                        Text(l10n("viewer.search." + $0)).tag($0)
                    }
                }
                .accessibilityIdentifier("viewer-search-results")
                .onChange(of: kind) { resetResults() }
                ViewerPosterGrid {
                    ForEach(results.filter { $0.type == "video" }, id: \.identity) { item in
                        if let video = item.video {
                            ViewerPosterButton(video: video.card(id: item.id)) { openVideo(item.id) }
                        }
                    }
                }
                ForEach(results.filter { $0.type != "video" }, id: \.identity) { item in
                    let title = item.displayTitle(l10n.language)
                    if let url = item.webURL(environment, language: l10n.language) {
                        #if os(tvOS)
                            NavigationLink(title) {
                                VStack {
                                    Text(title)
                                    if let qr = TVReportPage.qrImage(for: url.absoluteString) {
                                        Image(uiImage: qr).interpolation(.none).resizable().scaledToFit().frame(height: 400)
                                    }
                                    Text(verbatim: url.absoluteString)
                                }
                            }
                        #else
                            Link(title, destination: url)
                        #endif
                    }
                }
                if loading {
                    ProgressView()
                } else if failed {
                    Button(l10n("common.retry")) { revision += 1 }
                } else if results.isEmpty {
                    Text(l10n("viewer.search.empty")).foregroundStyle(Fanous.textSecondary)
                } else if cursor != nil {
                    Button(l10n("viewer.search.more")) { revision += 1 }
                }
            }
        }
        .overlay {
            if text.isEmpty && recent.isEmpty {
                EmptyStateView(title: l10n("viewer.search.prompt")).allowsHitTesting(false)
            }
        }
        .navigationTitle(l10n("viewer.search.title"))
        .searchable(text: $text, prompt: l10n("viewer.search.title"))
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
