import AUNCoreBridge
import AUNDesign
import SwiftUI

/// The channels and topics shown where a search found nothing: the first ones of what Explore loads.
struct ViewerSearchIdeas: Sendable {
    static let maxChannels = 6
    static let maxTopics = 8

    let channels: [ViewerExplorePage.Channel]
    let topics: [ViewerExplorePage.Category]

    init(_ page: ViewerExplorePage) {
        channels = Array(page.newChannels.prefix(Self.maxChannels))
        topics = Array(page.categories.prefix(Self.maxTopics))
    }

    /// Nil when they could not load: the page then shows nothing in their place.
    static func load(from service: any ViewerSearching) async -> ViewerSearchIdeas? {
        guard let explore = service as? any ViewerExploring else { return nil }
        do {
            return ViewerSearchIdeas(try await explore.explore(language: nil))
        } catch {
            if !Task.isCancelled { AUNLog.network.error("Explore did not load for an empty search: \(error)") }
            return nil
        }
    }
}

/// The rows of a search that finished and found nothing: what was searched, a way out of the filters, then channels and
/// topics to open. It loads them when it appears, and a new search removes it with them.
struct ViewerSearchNothingFound: View {
    @Environment(\.l10n) private var l10n
    @State private var ideas: ViewerSearchIdeas?
    @State private var announced = false
    let query: String
    let service: any ViewerSearching
    let openVideo: (String) -> Void
    /// Nil when no filter is on.
    let clearFilters: (() -> Void)?

    /// What was searched on one line, cut with an ellipsis when it is long; the sentence isolates it, so it keeps its
    /// own direction.
    static func shown(_ query: String, limit: Int = 40) -> String {
        let line = query.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard line.count > limit else { return line }
        return line.prefix(limit - 1).trimmingCharacters(in: .whitespaces) + "…"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
            Text(l10n("viewer.search.empty"))
                .emptyFont(.title, tv: .title3.weight(.bold)).foregroundStyle(Fanous.part(\.emptyTitle))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("viewer-search-empty")
            Text(l10n("viewer.search.empty.message", Self.shown(query)))
                .emptyFont(.body, tv: .body).foregroundStyle(Fanous.part(\.emptyBody))
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, FanousScale.spacingSm)
        // A list row appears again each time it scrolls back into view: say it and load them once.
        .onAppear {
            guard !announced else { return }
            announced = true
            AccessibilityNotification.Announcement(l10n("viewer.search.empty")).post()
        }
        .task { if ideas == nil { ideas = await ViewerSearchIdeas.load(from: service) } }
        if let clearFilters {
            Button(l10n("viewer.filter.clear"), action: clearFilters)
                .accessibilityIdentifier("viewer-search-clear-filters")
        }
        if let ideas {
            // Blocked channels stay out of what the app suggests.
            let channels = ideas.channels.filter { !ViewerBlockStore.shared.isChannelBlocked(id: $0.id, name: $0.name) }
            if !channels.isEmpty {
                Section(l10n("viewer.explore.channels")) {
                    ForEach(channels) { ExploreChannelRow(channel: $0, service: service, openVideo: openVideo) }
                }
            }
            if !ideas.topics.isEmpty {
                Section(l10n("viewer.explore.categories")) {
                    ForEach(ideas.topics, id: \.value) { ExploreTopicRow(topic: $0, service: service, openVideo: openVideo) }
                }
            }
        }
    }
}

extension View {
    /// The theme's text, or on Apple TV the system's ten-foot text, as the list rows and headings beside it.
    @ViewBuilder fileprivate func emptyFont(_ role: FanousTextRole, tv: Font) -> some View {
        #if os(tvOS)
            font(tv)
        #else
            fanousFont(role)
        #endif
    }
}
