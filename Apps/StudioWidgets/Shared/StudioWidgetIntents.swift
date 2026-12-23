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

/// What a widget's channel can be: one of the signed-in person's, from what the app saved, or the one open in Studio.
struct WidgetChannelEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(
        name: LocalizedStringResource("widget.intent.channel", defaultValue: "Channel"))
    static let defaultQuery = WidgetChannelQuery()
    /// The channel open in Studio.
    static let openID = "open"

    let id: String
    /// Nil for the one open in Studio among several: the system reads that title in the language of its own sheet.
    let name: String?
    /// For the open one, which channel that is now.
    var detail: String?
    var picture: Data?

    var displayRepresentation: DisplayRepresentation {
        let title: LocalizedStringResource =
            name.map { "\($0)" } ?? LocalizedStringResource("widget.intent.channel.open", defaultValue: "The one open in Studio")
        let image =
            picture.map { DisplayRepresentation.Image(data: $0, displayStyle: .circular) }
            ?? DisplayRepresentation.Image(systemName: "person.crop.circle.fill")
        let subtitle: LocalizedStringResource? = detail.map { "\($0)" }
        return DisplayRepresentation(title: title, subtitle: subtitle, image: image)
    }

    /// Nil follows Studio.
    var channelID: String? { id == Self.openID ? nil : id }
}

struct WidgetChannelQuery: EntityQuery {
    /// With one channel there is nothing to pick: the list has only that one.
    func suggestedEntities() async throws -> [WidgetChannelEntity] {
        let snapshot = WidgetSnapshot.saved()
        let open = open(snapshot)
        guard let snapshot, snapshot.hasSeveralChannels else { return [open] }
        let store = WidgetSnapshotStore.shared()
        return [open]
            + snapshot.channels.filter { $0.canSeeNumbers || $0.canSeeLive }.map { channel in
                WidgetChannelEntity(
                    id: channel.id, name: channel.displayName(snapshot.language),
                    picture: channel.picture.flatMap { store?.artURL($0) }.flatMap { try? Data(contentsOf: $0) })
            }
    }

    /// A channel that is gone keeps its place under its ID: dropping it here would make the widget show another channel's
    /// numbers instead of saying that this one is gone.
    func entities(for identifiers: [String]) async throws -> [WidgetChannelEntity] {
        let known = try await suggestedEntities()
        return identifiers.map { id in known.first { $0.id == id } ?? WidgetChannelEntity(id: id, name: "–") }
    }

    func defaultResult() async -> WidgetChannelEntity? { open(.saved()) }

    private func open(_ snapshot: WidgetSnapshot?) -> WidgetChannelEntity {
        let language = snapshot?.language ?? .device()
        let channel = snapshot?.channel(nil)?.displayName(language)
        if let channel, snapshot?.hasSeveralChannels == false {
            return WidgetChannelEntity(id: WidgetChannelEntity.openID, name: channel)
        }
        return WidgetChannelEntity(id: WidgetChannelEntity.openID, name: nil, detail: channel)
    }
}

extension WidgetSnapshot {
    /// What the app left; the sample numbers of two channels in the simulator's Debug build, which has no shared folder, so
    /// widgets can be looked at on a real Home Screen there.
    static func saved() -> WidgetSnapshot? {
        let snapshot = WidgetSnapshotStore.shared()?.read()
        #if DEBUG && targetEnvironment(simulator)
            return snapshot ?? WidgetSamples.snapshot(several: true)
        #else
            return snapshot
        #endif
    }
}

extension WidgetNeed {
    init(kind: StudioWidgetKind, intent: StudioWidgetIntent) {
        self.init(kind: kind, channelID: intent.channel?.channelID, period: intent.period.range)
    }

    init(kind: StudioWidgetKind, intent: StudioChannelWidgetIntent) {
        self.init(kind: kind, channelID: intent.channel?.channelID)
    }
}
