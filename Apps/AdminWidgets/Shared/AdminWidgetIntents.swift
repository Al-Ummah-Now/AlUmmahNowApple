import AUNAdminWidgets
import AppIntents

// Compiled into the Admin app and into its widget extension: the app reads which widgets are placed, and what for, from the
// same types. App Intents looks the strings up in the app's own Localizable.strings, which the build fills from AUNDesign's.

/// A widget with a period.
struct AdminPeriodIntent: WidgetConfigurationIntent {
    static let title = LocalizedStringResource("admin.widget.intent.title", defaultValue: "Admin widget")
    static let description = IntentDescription(
        LocalizedStringResource("admin.widget.intent.about", defaultValue: "The figures for the period you choose."))
    static let isDiscoverable = false

    @Parameter(title: LocalizedStringResource("admin.period", defaultValue: "Period"), default: .days30)
    var period: AdminWidgetPeriod
}

/// The overview, with the numbers to show.
struct AdminOverviewIntent: WidgetConfigurationIntent {
    static let title = LocalizedStringResource("admin.widget.intent.title", defaultValue: "Admin widget")
    static let description = IntentDescription(
        LocalizedStringResource("admin.widget.intent.about.overview", defaultValue: "Which numbers the overview shows."))
    static let isDiscoverable = false

    @Parameter(title: LocalizedStringResource("admin.widgets.presets", defaultValue: "The overview shows"), default: .all)
    var numbers: AdminOverviewNumbers
}

enum AdminWidgetPeriod: Int, AppEnum {
    case days7 = 7
    case days30 = 30
    case days90 = 90

    static let typeDisplayRepresentation = TypeDisplayRepresentation(
        name: LocalizedStringResource("admin.period", defaultValue: "Period"))
    static let caseDisplayRepresentations: [AdminWidgetPeriod: DisplayRepresentation] = [
        .days7: DisplayRepresentation(title: LocalizedStringResource("widget.intent.days7", defaultValue: "Last 7 days")),
        .days30: DisplayRepresentation(title: LocalizedStringResource("widget.intent.days30", defaultValue: "Last 30 days")),
        .days90: DisplayRepresentation(title: LocalizedStringResource("widget.intent.days90", defaultValue: "Last 90 days")),
    ]
}

/// `AdminWidgetPreset` under the names App Intents shows.
enum AdminOverviewNumbers: String, AppEnum {
    case all, critical, users, costs, analytics, minimal

    static let typeDisplayRepresentation = TypeDisplayRepresentation(
        name: LocalizedStringResource("admin.widgets.presets", defaultValue: "The overview shows"))
    static let caseDisplayRepresentations: [AdminOverviewNumbers: DisplayRepresentation] = [
        .all: DisplayRepresentation(title: LocalizedStringResource("admin.preset.all", defaultValue: "All")),
        .critical: DisplayRepresentation(title: LocalizedStringResource("admin.preset.critical", defaultValue: "Critical")),
        .users: DisplayRepresentation(title: LocalizedStringResource("admin.preset.users", defaultValue: "Users")),
        .costs: DisplayRepresentation(title: LocalizedStringResource("admin.preset.costs", defaultValue: "Costs")),
        .analytics: DisplayRepresentation(title: LocalizedStringResource("admin.preset.analytics", defaultValue: "Analytics")),
        .minimal: DisplayRepresentation(title: LocalizedStringResource("admin.preset.minimal", defaultValue: "Minimal")),
    ]
}

extension AdminWidgetNeed {
    init(kind: AdminWidgetKind, intent: AdminPeriodIntent) { self.init(kind: kind, period: intent.period.rawValue) }

    init(intent: AdminOverviewIntent) {
        self.init(kind: .overview, preset: AdminWidgetPreset(rawValue: intent.numbers.rawValue) ?? .all)
    }
}
