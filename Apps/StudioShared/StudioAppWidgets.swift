import AUNCoreBridge
import AUNDesign
import AUNStudio
import AUNStudioWidgets
import WidgetKit

#if os(iOS)
    import BackgroundTasks
#endif

/// Studio's side of its widgets, in the iPhone, iPad and Mac app.
@MainActor
enum StudioAppWidgets {
    /// The name iOS wakes Studio under (`BGTaskSchedulerPermittedIdentifiers`).
    static let wakeID = "\(Bundle.main.bundleIdentifier ?? "studio").widgets"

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
            system: .init(needs: placed, reload: { WidgetCenter.shared.reloadAllTimelines() }, wake: wake), defaults: defaults)
    }

    /// The widgets this person placed, so the app reads only what they show.
    private static func placed() async -> Set<WidgetNeed> {
        let widgets: [WidgetInfo] = await withCheckedContinuation { continuation in
            WidgetCenter.shared.getCurrentConfigurations { result in continuation.resume(returning: (try? result.get()) ?? []) }
        }
        return Set(widgets.compactMap(need))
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

    /// iOS picks the moment, at `date` or later. A Mac app is not woken: it reads while it runs.
    private static func wake(at date: Date?) {
        #if os(iOS)
            guard let date else { return BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: wakeID) }
            let request = BGAppRefreshTaskRequest(identifier: wakeID)
            request.earliestBeginDate = date
            do {
                try BGTaskScheduler.shared.submit(request)
            } catch {
                AUNLog.studio.error("Asking for a background refresh failed: \(error)")
            }
        #endif
    }
}
