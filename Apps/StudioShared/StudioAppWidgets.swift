import AUNCoreBridge
import AUNStudio
import AUNStudioWidgets
import AUNWidgetParts
import WidgetKit

/// Studio's side of its widgets, in the iPhone, iPad and Mac app.
@MainActor
enum StudioAppWidgets {
    static func updater(session: StudioSession, fixtures: Bool, defaults: UserDefaults) -> StudioWidgetUpdater? {
        if fixtures {
            // Fixture numbers never reach the real widgets.
            let folder = URL.temporaryDirectory.appending(path: "fixture-widgets", directoryHint: .isDirectory)
            return StudioWidgetUpdater(
                session: session, store: WidgetSnapshotStore(folder: folder),
                system: .init(needs: { [WidgetNeed(kind: .overview)] }, reload: {}, wake: { _ in }), defaults: defaults)
        }
        return StudioWidgetUpdater(
            session: session, store: .shared(),
            system: .init(
                needs: { Set(await WidgetSystem.placed().compactMap(need)) }, reload: WidgetSystem.reload,
                wake: WidgetSystem.wake), defaults: defaults)
    }

    private static func need(_ widget: WidgetInfo) -> WidgetNeed? {
        guard let kind = StudioWidgetKind(rawValue: widget.kind) else { return nil }
        if kind.hasPeriod {
            return widget.widgetConfigurationIntent(of: StudioWidgetIntent.self).map { WidgetNeed(kind: kind, intent: $0) }
                ?? WidgetNeed(kind: kind)
        }
        return widget.widgetConfigurationIntent(of: StudioChannelWidgetIntent.self).map { WidgetNeed(kind: kind, intent: $0) }
            ?? WidgetNeed(kind: kind)
    }
}
