import AUNCoreBridge
import AUNStudioWidgets
import AppIntents
import SwiftUI
import WidgetKit

struct StudioWidgetEntry: TimelineEntry {
    let date: Date
    let need: WidgetNeed
    let snapshot: WidgetSnapshot?
}

extension WidgetSnapshot {
    /// What the app left; the sample numbers in the simulator's Debug build, which has no shared folder, so a widget can be
    /// looked at on a real Home Screen there.
    fileprivate static func saved() -> WidgetSnapshot? {
        let store = WidgetSnapshotStore.shared()
        #if DEBUG && targetEnvironment(simulator)
            if store?.read() == nil { return WidgetSamples.snapshot() }
        #endif
        return store?.read()
    }
}

/// Draws what the app left. It has no sign-in and asks no server: the app reads new numbers and then reloads the widgets.
enum StudioWidgetTimeline {
    static func entry(_ need: WidgetNeed, preview: Bool) -> StudioWidgetEntry {
        if preview { return sample(need) }
        return StudioWidgetEntry(date: .now, need: need, snapshot: .saved())
    }

    static func sample(_ need: WidgetNeed) -> StudioWidgetEntry {
        StudioWidgetEntry(date: .now, need: WidgetNeed(kind: need.kind, period: need.period), snapshot: WidgetSamples.snapshot())
    }

    /// Now, and every moment at which the same numbers have to be shown differently: when they become old, at midnight,
    /// and when a stream starts or its state is no longer sure.
    static func timeline(_ need: WidgetNeed) -> Timeline<StudioWidgetEntry> {
        let snapshot = WidgetSnapshot.saved()
        let entries = WidgetMoments.dates(need, snapshot: snapshot, now: .now).map {
            StudioWidgetEntry(date: $0, need: need, snapshot: snapshot)
        }
        return Timeline(entries: entries, policy: .never)
    }
}

struct StudioPeriodProvider: AppIntentTimelineProvider {
    let kind: StudioWidgetKind

    func placeholder(in context: Context) -> StudioWidgetEntry { StudioWidgetTimeline.sample(WidgetNeed(kind: kind)) }

    func snapshot(for intent: StudioWidgetIntent, in context: Context) async -> StudioWidgetEntry {
        StudioWidgetTimeline.entry(WidgetNeed(kind: kind, intent: intent), preview: context.isPreview)
    }

    func timeline(for intent: StudioWidgetIntent, in context: Context) async -> Timeline<StudioWidgetEntry> {
        StudioWidgetTimeline.timeline(WidgetNeed(kind: kind, intent: intent))
    }
}

struct StudioChannelProvider: AppIntentTimelineProvider {
    let kind: StudioWidgetKind

    func placeholder(in context: Context) -> StudioWidgetEntry { StudioWidgetTimeline.sample(WidgetNeed(kind: kind)) }

    func snapshot(for intent: StudioChannelWidgetIntent, in context: Context) async -> StudioWidgetEntry {
        StudioWidgetTimeline.entry(WidgetNeed(kind: kind, intent: intent), preview: context.isPreview)
    }

    func timeline(for intent: StudioChannelWidgetIntent, in context: Context) async -> Timeline<StudioWidgetEntry> {
        StudioWidgetTimeline.timeline(WidgetNeed(kind: kind, intent: intent))
    }
}

struct StudioWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: StudioWidgetEntry

    var body: some View {
        StudioWidgetView(need: entry.need, size: WidgetSize(family), snapshot: entry.snapshot, now: entry.date) {
            WidgetSnapshotStore.shared()?.artURL($0)
        }
    }
}
