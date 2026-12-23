import AUNCoreBridge
import AUNDesign
import AUNStudioWidgets
import AppIntents

// Compiled into Studio and into its widget extension: the app reads which widgets are placed, and what for, from the same
// types. App Intents looks the strings up in the app's own Localizable.strings, which the build fills from AUNDesign's.

/// A widget with a channel and a period.
struct StudioWidgetIntent: WidgetConfigurationIntent {
    static let title = LocalizedStringResource("widget.intent.title", defaultValue: "Studio widget")
    static let description = IntentDescription(
        LocalizedStringResource("widget.intent.about", defaultValue: "Your channel’s numbers for the period you choose."))
    static let isDiscoverable = false

    /// None follows the channel open in Studio.
    @Parameter(title: LocalizedStringResource("widget.intent.channel", defaultValue: "Channel"))
    var channel: WidgetChannelEntity?

    @Parameter(title: LocalizedStringResource("widget.intent.period", defaultValue: "Period"), default: .days28)
    var period: WidgetPeriod
}

/// A widget with a channel only: the latest video and the live stream have no period.
struct StudioChannelWidgetIntent: WidgetConfigurationIntent {
    static let title = LocalizedStringResource("widget.intent.title", defaultValue: "Studio widget")
    static let description = IntentDescription(
        LocalizedStringResource("widget.intent.about.channel", defaultValue: "The channel this widget shows."))
    static let isDiscoverable = false

    @Parameter(title: LocalizedStringResource("widget.intent.channel", defaultValue: "Channel"))
    var channel: WidgetChannelEntity?
}

enum WidgetPeriod: Int, AppEnum {
    case days7 = 7
    case days28 = 28
    case days90 = 90

    static let typeDisplayRepresentation = TypeDisplayRepresentation(
        name: LocalizedStringResource("widget.intent.period", defaultValue: "Period"))
    static let caseDisplayRepresentations: [WidgetPeriod: DisplayRepresentation] = [
        .days7: DisplayRepresentation(title: LocalizedStringResource("widget.intent.days7", defaultValue: "Last 7 days")),
        .days28: DisplayRepresentation(title: LocalizedStringResource("widget.intent.days28", defaultValue: "Last 28 days")),
        .days90: DisplayRepresentation(title: LocalizedStringResource("widget.intent.days90", defaultValue: "Last 90 days")),
    ]

    var range: AnalyticsRange { AnalyticsRange(rawValue: rawValue) ?? .days28 }
}

/// One of the signed-in person's channels, from what the app saved.
struct WidgetChannelEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(
        name: LocalizedStringResource("widget.intent.channel", defaultValue: "Channel"))
    static let defaultQuery = WidgetChannelQuery()

    let id: String
    let name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct WidgetChannelQuery: EntityQuery {
    func suggestedEntities() async throws -> [WidgetChannelEntity] {
        guard let snapshot = WidgetSnapshotStore.shared()?.read() else { return [] }
        return snapshot.channels.map { WidgetChannelEntity(id: $0.id, name: $0.displayName(snapshot.language)) }
    }

    /// A channel that is gone keeps its place under its ID: dropping it here would make the widget show another channel's
    /// numbers instead of saying that this one is gone.
    func entities(for identifiers: [String]) async throws -> [WidgetChannelEntity] {
        let known = try await suggestedEntities()
        return identifiers.map { id in known.first { $0.id == id } ?? WidgetChannelEntity(id: id, name: "–") }
    }
}

extension WidgetNeed {
    init(kind: StudioWidgetKind, intent: StudioWidgetIntent) {
        self.init(kind: kind, channelID: intent.channel?.id, period: intent.period.range)
    }

    init(kind: StudioWidgetKind, intent: StudioChannelWidgetIntent) {
        self.init(kind: kind, channelID: intent.channel?.id)
    }
}
