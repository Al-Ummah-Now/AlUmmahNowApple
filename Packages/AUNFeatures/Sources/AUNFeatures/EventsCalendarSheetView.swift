#if os(iOS) || os(macOS)
    import AUNCoreBridge
    import AUNDesign
    import SwiftUI

    /// Feature-gated online Event Calendar sheet (`E22-D7`: online events only, hidden when `eventCalendar` is off).
    public struct EventsCalendarSheetView: View {
        private struct FilterOption: Equatable {
            var id: String
            var kind: String?
            var eventType: String?
        }

        @Environment(\.l10n) private var l10n
        @Environment(\.dismiss) private var dismiss
        let environment: AppEnvironment
        let service: any EventsServicing

        @State private var events: [CalendarEvent] = []
        @State private var selectedFilterID: String = "all"
        @State private var loaded = false
        @State private var loadFailed = false

        private static let filters: [FilterOption] = [
            FilterOption(id: "all", kind: nil, eventType: nil),
            FilterOption(id: "live", kind: "live", eventType: nil),
            FilterOption(id: "premiere", kind: "premiere", eventType: nil),
            FilterOption(id: "jumuah", kind: nil, eventType: "jumuah"),
            FilterOption(id: "taraweeh", kind: nil, eventType: "taraweeh"),
            FilterOption(id: "conference", kind: nil, eventType: "conference"),
            FilterOption(id: "halqa", kind: nil, eventType: "halqa"),
        ]

        public init(environment: AppEnvironment, service: any EventsServicing) {
            self.environment = environment
            self.service = service
        }

        public var body: some View {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: FanousScale.spacingSm) {
                                ForEach(Self.filters, id: \.id) { option in
                                    let isSelected = selectedFilterID == option.id
                                    Button {
                                        selectedFilterID = option.id
                                        Task { await load(option: option) }
                                    } label: {
                                        Text(l10n("events.filter.\(option.id)"))
                                            .fanousFont(.caption)
                                            .fontWeight(isSelected ? .semibold : .regular)
                                            .foregroundStyle(isSelected ? Fanous.onPrimary : Fanous.textPrimary)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 8)
                                            .background(
                                                Capsule().fill(
                                                    isSelected
                                                        ? AnyShapeStyle(Fanous.primary)
                                                        : AnyShapeStyle(Color.secondary.opacity(0.15)))
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        if !loaded {
                            ThemeLoader()
                                .frame(maxWidth: .infinity)
                                .padding(FanousScale.spacingLg)
                        } else if loadFailed {
                            VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                                Text(l10n("common.error.load"))
                                    .fanousFont(.body)
                                    .foregroundStyle(Fanous.errorText)
                                Button(l10n("common.retry")) {
                                    let current = Self.filters.first { $0.id == selectedFilterID } ?? Self.filters[0]
                                    Task { await load(option: current) }
                                }
                                .fanousFont(.label)
                                .foregroundStyle(Fanous.link)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(FanousScale.spacingLg)
                            .fanousMaterial(.card) { .rounded($0.lg) }
                        } else if events.isEmpty {
                            Text(l10n("events.empty"))
                                .fanousFont(.body)
                                .foregroundStyle(Fanous.textSecondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(FanousScale.spacingLg)
                                .fanousMaterial(.card) { .rounded($0.lg) }
                        } else {
                            ForEach(events) { event in
                                eventCard(event)
                            }
                        }
                    }
                    .padding(FanousScale.spacingLg)
                }
                .fanousPage()
                .navigationTitle(l10n("events.title"))
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(l10n("common.done")) { dismiss() }
                    }
                }
            }
            .task { await load(option: Self.filters[0]) }
        }

        private func eventCard(_ event: CalendarEvent) -> some View {
            let cleanPath = event.watchPath.hasPrefix("/") ? event.watchPath : "/\(event.watchPath)"
            let fallback = environment.webBaseURL.appending(path: "/\(l10n.language.rawValue)\(cleanPath)")
            let shareURL =
                ShortLinks.shareURL(
                    for: .live(event.streamId), siteOrigin: environment.apiBaseURL, fallback: fallback,
                    language: l10n.language, isPrivate: false) ?? fallback
            return VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(event.status == "live" ? l10n("events.liveNow") : l10n("events.upcoming"))
                        .fanousFont(.caption)
                        .fontWeight(.bold)
                        .foregroundStyle(Fanous.link)
                    if event.kind == "premiere" {
                        Text(l10n("events.premiere"))
                            .fanousFont(.caption)
                            .foregroundStyle(Fanous.textSecondary)
                    }
                    Spacer(minLength: 0)
                    ShareLink(item: shareURL) {
                        Image(systemName: "square.and.arrow.up")
                            .foregroundStyle(Fanous.link)
                            .accessibilityLabel(l10n("common.share"))
                    }
                }
                Text(event.title)
                    .fanousFont(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(Fanous.textPrimary)
                Text(eventMetadata(event))
                    .fanousFont(.caption)
                    .foregroundStyle(Fanous.textSecondary)
            }
            .padding(FanousScale.spacingLg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fanousMaterial(.card) { .rounded($0.lg) }
            .accessibilityIdentifier("event-card-\(event.streamId)")
        }

        private func eventMetadata(_ event: CalendarEvent) -> String {
            let dateText = (event.scheduledStartAt ?? event.startedAt)
                .flatMap { try? Date($0, strategy: .iso8601) }
                .map { DisplayFormat.dateTime($0, l10n.language) }
            return DisplayFormat.meta([event.displayChannelName(l10n.language), dateText], l10n.language)
        }

        private func load(option: FilterOption) async {
            loaded = false
            loadFailed = false
            do {
                events = try await service.upcomingEvents(kind: option.kind, eventType: option.eventType)
            } catch {
                loadFailed = true
            }
            loaded = true
        }
    }
#endif
