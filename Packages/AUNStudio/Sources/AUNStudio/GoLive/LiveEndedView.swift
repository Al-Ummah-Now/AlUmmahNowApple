import AUNCoreBridge
import AUNDesign
import SwiftUI

/// After the stream: its recording, and how it went.
struct LiveEndedContent: View {
    @Environment(\.l10n) private var l10n
    let session: StudioSession
    let model: LiveStudioModel

    var body: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
            Text(l10n("studio.live.ended.title")).fanousFont(.headline).foregroundStyle(Fanous.textPrimary)
                .accessibilityAddTraits(.isHeader)
            FanousCard {
                VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                    if let picture = model.stream?.thumbnailURL { ThumbnailImage(url: picture) }
                    Text(model.stream?.title ?? model.draft.title).fanousFont(.title).foregroundStyle(Fanous.textPrimary)
                    Text(l10n(model.isRecordingReady ? "studio.live.recording.ready" : "studio.live.recording.preparing"))
                        .fanousFont(.body).fontWeight(.semibold).foregroundStyle(Fanous.accent)
                        .accessibilityIdentifier("live-recording")
                    Text(
                        l10n(model.isRecordingReady ? "studio.live.recording.ready.body" : "studio.live.recording.preparing.body")
                    )
                    .fanousFont(.body).foregroundStyle(Fanous.textSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            FanousCard { LiveStats(items: stats).padding(.vertical, FanousScale.spacingXs) }
            if let stream = model.stream, model.isRecordingReady, session.shows(.collaborations),
                session.channel?.id == model.channelID, session.channel?.can("video.edit") == true
            {
                RecordingCollaborators(
                    streamID: stream.id, channelID: model.channelID, services: session.services, accountID: session.account?.id
                )
                .id(stream.id)
            }
        }
        .onChange(of: model.isRecordingReady) { _, ready in
            if ready { AccessibilityNotification.Announcement(l10n("studio.live.recording.ready")).post() }
        }
    }

    private var stats: [LiveStats.Item] {
        let language = l10n.language
        var items = [
            LiveStats.Item(
                id: "length", value: DisplayFormat.duration(model.elapsed(at: .now), language),
                label: l10n("studio.live.stat.length"))
        ]
        // Zero means that nobody counted, not that nobody watched.
        if model.peakViewers > 0 {
            items.append(
                .init(
                    id: "peak", value: DisplayFormat.count(model.peakViewers, language), label: l10n("studio.live.stat.peak")))
        }
        if let messages = model.messageCount {
            items.append(
                .init(id: "messages", value: DisplayFormat.count(messages, language), label: l10n("studio.live.stat.messages")))
        }
        return items
    }
}

struct LiveEndedButtons: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.openURL) private var openURL
    let session: StudioSession
    let channelID: String
    let done: () -> Void

    var body: some View {
        VStack(spacing: FanousScale.spacingMd) {
            if let channel = session.allChannels.first(where: { $0.id == channelID }),
                let url = StudioShareLinks.channel(channel, environment: session.environment, language: l10n.language)
            {
                Button {
                    openURL(url)
                } label: {
                    Text(l10n("studio.live.seeOnChannel")).frame(maxWidth: .infinity)
                }
                .buttonStyle(FanousButtonStyle(.primary, textRole: .body))
                .accessibilityIdentifier("live-see-channel")
            }
            Button(action: done) { Text(l10n("common.done")).frame(maxWidth: .infinity) }
                .buttonStyle(FanousButtonStyle(.secondary, textRole: .body))
                .accessibilityIdentifier("live-done")
        }
    }
}

/// The channel's live streams, newest first.
@MainActor @Observable
final class LiveStreamsModel {
    private(set) var streams: [StudioLiveStream] = []
    private(set) var hasFailed = false

    func load(_ service: any LiveStudioServicing, channelID: String) async {
        do {
            // A premiere is not a live stream: it is made and changed on the website.
            streams = try await service.liveStreams(channelID: channelID).filter { $0.kind == .live && $0.status != .cancelled }
            hasFailed = false
        } catch is CancellationError {
            return
        } catch {
            hasFailed = streams.isEmpty && (error as? CoreError)?.hidesEntryPoint != true
        }
    }
}

struct LiveStreamsCard: View {
    @Environment(\.l10n) private var l10n
    let model: LiveStreamsModel
    let retry: () -> Void
    let open: (StudioLiveStream) -> Void

    var body: some View {
        if model.hasFailed || !model.streams.isEmpty {
            FanousCard {
                VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                    Text(l10n("studio.live.streams")).fanousFont(.title).foregroundStyle(Fanous.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    if model.hasFailed {
                        Text(l10n("studio.live.streams.failed")).fanousFont(.label).foregroundStyle(Fanous.textSecondary)
                        Button(l10n("common.retry"), action: retry).buttonStyle(FanousButtonStyle(.secondary))
                    }
                    ForEach(model.streams) { stream in
                        Button {
                            open(stream)
                        } label: {
                            LiveStreamRow(stream: stream)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("live-stream-\(stream.id)")
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("live-streams")
        }
    }
}

private struct LiveStreamRow: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let stream: StudioLiveStream

    var body: some View {
        let layout =
            dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: FanousScale.spacingSm))
            : AnyLayout(HStackLayout(spacing: FanousScale.spacingMd))
        layout {
            ThumbnailImage(url: stream.thumbnailURL).frame(width: 104)
            VStack(alignment: .leading, spacing: FanousScale.spacingXxs) {
                Text(stream.title).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                Text(detail).fanousFont(.caption)
                    .foregroundStyle(stream.status == .live ? Fanous.errorText : Fanous.textSecondary)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        let language = l10n.language
        let hidden = stream.isPrivate ? l10n("visibility.private") : nil
        switch stream.status {
        case .live: return DisplayFormat.meta([l10n("live.now"), hidden], language)
        case .scheduled:
            guard let start = stream.scheduledStart else {
                return DisplayFormat.meta([l10n("studio.live.notStarted"), hidden], language)
            }
            let style = Date.FormatStyle.dateTime.month(.abbreviated).day().hour().minute()
            return DisplayFormat.meta([l10n("studio.live.starts", DisplayFormat.date(start, style, language)), hidden], language)
        case .ended, .cancelled:
            guard let end = stream.endedAt else {
                return DisplayFormat.meta([l10n("studio.live.ended.status"), hidden], language)
            }
            return DisplayFormat.meta([l10n("studio.live.endedOn", DisplayFormat.shortDay(end, language)), hidden], language)
        }
    }
}
