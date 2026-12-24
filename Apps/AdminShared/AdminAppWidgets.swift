import AUNAdmin
import AUNAdminWidgets
import AUNWidgetParts
import WidgetKit

/// The Admin app's side of its widgets, on iPhone, iPad and the Mac.
@MainActor
enum AdminAppWidgets {
    /// Nil in a build without widgets, and while production keeps the review queue alone.
    static func updater(workspace: AdminWorkspace, fixtures: Bool) -> AdminWidgetUpdater? {
        guard workspace.desk.session.services.isWhole else { return nil }
        let brand = { workspace.desk.brand.id }
        let session = { workspace.desk.session }
        if fixtures {
            // Fixture numbers never reach the real widgets.
            let folder = URL.temporaryDirectory.appending(path: "fixture-admin-widgets", directoryHint: .isDirectory)
            return AdminWidgetUpdater(
                brand: brand, session: session, store: AdminWidgetStore(folder: WidgetFolder(url: folder)),
                system: .init(needs: { [AdminWidgetNeed(kind: .overview)] }, reload: {}, wake: { _ in }), defaults: .standard)
        }
        return AdminWidgetUpdater(
            brand: brand, session: session, store: .shared(),
            system: .init(
                needs: { Set(await WidgetSystem.placed().compactMap(need)) }, reload: WidgetSystem.reload,
                wake: WidgetSystem.wake), defaults: .standard)
    }

    private static func need(_ widget: WidgetInfo) -> AdminWidgetNeed? {
        guard let kind = AdminWidgetKind(rawValue: widget.kind) else { return nil }
        if kind == .overview {
            return widget.widgetConfigurationIntent(of: AdminOverviewIntent.self).map(AdminWidgetNeed.init(intent:))
                ?? AdminWidgetNeed(kind: kind)
        }
        return widget.widgetConfigurationIntent(of: AdminPeriodIntent.self).map { AdminWidgetNeed(kind: kind, intent: $0) }
            ?? AdminWidgetNeed(kind: kind)
    }
}
