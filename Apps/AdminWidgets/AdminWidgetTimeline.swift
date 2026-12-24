import AUNAdminWidgets
import AUNWidgetParts
import SwiftUI
import WidgetKit

struct AdminWidgetEntry: TimelineEntry {
    let date: Date
    let need: AdminWidgetNeed
    let snapshot: AdminWidgetSnapshot?

    static func sample(_ need: AdminWidgetNeed) -> AdminWidgetEntry {
        AdminWidgetEntry(date: .now, need: need, snapshot: .sample(AdminWidgetSnapshot.saved()?.language ?? .device()))
    }

    static func now(_ need: AdminWidgetNeed, preview: Bool) -> AdminWidgetEntry {
        preview ? sample(need) : AdminWidgetEntry(date: .now, need: need, snapshot: .saved())
    }

    /// Draws what the app left. It has no sign-in and asks no server: the app reads new numbers and then reloads the widgets.
    static func timeline(_ need: AdminWidgetNeed) -> Timeline<AdminWidgetEntry> {
        let snapshot = AdminWidgetSnapshot.saved()
        let entries = AdminWidgetSnapshot.moments(need, snapshot, now: .now).map {
            AdminWidgetEntry(date: $0, need: need, snapshot: snapshot)
        }
        return Timeline(entries: entries, policy: .never)
    }
}

extension AdminWidgetSnapshot {
    /// What the app left; the sample numbers in the simulator's Debug build, which has no shared folder, so widgets can be
    /// looked at on a real Home Screen there.
    static func saved() -> AdminWidgetSnapshot? {
        let snapshot = AdminWidgetStore.shared()?.read()
        #if DEBUG && targetEnvironment(simulator)
            return snapshot ?? .sample()
        #else
            return snapshot
        #endif
    }
}

/// A widget with nothing to choose.
struct AdminProvider: TimelineProvider {
    let kind: AdminWidgetKind

    func placeholder(in context: Context) -> AdminWidgetEntry { .sample(AdminWidgetNeed(kind: kind)) }

    func getSnapshot(in context: Context, completion: @escaping (AdminWidgetEntry) -> Void) {
        completion(.now(AdminWidgetNeed(kind: kind), preview: context.isPreview))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<AdminWidgetEntry>) -> Void) {
        completion(AdminWidgetEntry.timeline(AdminWidgetNeed(kind: kind)))
    }
}

struct AdminPeriodProvider: AppIntentTimelineProvider {
    let kind: AdminWidgetKind

    func placeholder(in context: Context) -> AdminWidgetEntry { .sample(AdminWidgetNeed(kind: kind)) }

    func snapshot(for intent: AdminPeriodIntent, in context: Context) async -> AdminWidgetEntry {
        .now(AdminWidgetNeed(kind: kind, intent: intent), preview: context.isPreview)
    }

    func timeline(for intent: AdminPeriodIntent, in context: Context) async -> Timeline<AdminWidgetEntry> {
        AdminWidgetEntry.timeline(AdminWidgetNeed(kind: kind, intent: intent))
    }
}

struct AdminOverviewProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> AdminWidgetEntry { .sample(AdminWidgetNeed(kind: .overview)) }

    func snapshot(for intent: AdminOverviewIntent, in context: Context) async -> AdminWidgetEntry {
        .now(AdminWidgetNeed(intent: intent), preview: context.isPreview)
    }

    func timeline(for intent: AdminOverviewIntent, in context: Context) async -> Timeline<AdminWidgetEntry> {
        AdminWidgetEntry.timeline(AdminWidgetNeed(intent: intent))
    }
}

struct AdminWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: AdminWidgetEntry

    var body: some View {
        AdminWidgetView(need: entry.need, size: WidgetSize(family), snapshot: entry.snapshot, now: entry.date)
    }
}
