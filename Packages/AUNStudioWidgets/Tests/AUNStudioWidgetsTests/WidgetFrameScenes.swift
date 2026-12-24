import AUNCoreBridge
import AUNDesign
import AUNWidgetFrames
import SwiftUI

@testable import AUNStudioWidgets
@testable import AUNWidgetParts

struct FramePhone: View {
    let data: WidgetSnapshot
    let store: WidgetSnapshotStore
    let dark: Bool
    let page: Int

    static let size = CGSize(width: 440, height: 956)

    var body: some View {
        ZStack(alignment: .top) {
            FrameWallpaper(dark: dark)
            VStack(spacing: 24) {
                Text(verbatim: data.language == .ar ? "٩:٤١" : "9:41").font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 52).padding(
                        .top, 22
                    )
                    .padding(.bottom, 6)
                if page == 0 {
                    widget(.overview, .medium)
                    HStack(spacing: 24) {
                        widget(.views, .small); widget(.subscribers, .small)
                    }
                    widget(.latest, .large)
                } else if page == 2 {
                    widget(.overview, .medium)
                    widget(.overview, .medium, FrameData.second)
                    HStack(spacing: 24) {
                        widget(.views, .small); widget(.views, .small, FrameData.second)
                    }
                    widget(.topVideos, .medium, FrameData.second)
                } else {
                    widget(.views, .large)
                    HStack(spacing: 24) {
                        widget(.watchTime, .small); widget(.live, .small)
                    }
                    widget(.topVideos, .medium)
                }
                Spacer()
            }
            HStack(spacing: 28) {
                ForEach(0..<4, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color(hue: 0.5 + Double(index) * 0.12, saturation: 0.25, brightness: dark ? 0.45 : 0.85))
                        .frame(width: 66, height: 66)
                }
            }
            .padding(16).background(RoundedRectangle(cornerRadius: 34, style: .continuous).fill(.white.opacity(0.18)))
            .frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 18)
        }
    }

    private func widget(_ kind: StudioWidgetKind, _ size: WidgetSize, _ channel: String? = nil) -> some View {
        FramedWidget(
            need: WidgetNeed(kind: kind, channelID: channel), size: size, snapshot: data, box: size.box(), dark: dark,
            store: store)
    }
}

struct FrameLockScreen: View {
    let data: WidgetSnapshot
    let store: WidgetSnapshotStore

    var body: some View {
        ZStack(alignment: .top) {
            FrameWallpaper(dark: true)
            VStack(spacing: 8) {
                widget(.views, .inline).padding(.top, 70)
                Text(verbatim: data.language == .ar ? "٩:٤١" : "9:41").font(.system(size: 96, weight: .semibold))
                HStack(spacing: 14) {
                    widget(.subscribers, .circular)
                    widget(.watchTime, .circular)
                    widget(.views, .rectangular)
                }
                if data.hasSeveralChannels {
                    HStack(spacing: 14) {
                        widget(.views, .rectangular, FrameData.second)
                        widget(.views, .circular)
                        widget(.views, .circular, FrameData.second)
                    }
                } else {
                    HStack(spacing: 14) {
                        widget(.live, .rectangular)
                        widget(.live, .circular)
                        widget(.views, .circular)
                    }
                }
            }
            .foregroundStyle(.white)
        }
    }

    private func widget(_ kind: StudioWidgetKind, _ size: WidgetSize, _ channel: String? = nil) -> some View {
        FramedWidget(
            need: WidgetNeed(kind: kind, channelID: channel), size: size, snapshot: data, box: size.box(), dark: true,
            store: store)
    }
}

struct FrameDesktop: View {
    let data: WidgetSnapshot
    let store: WidgetSnapshotStore
    let dark: Bool

    static let size = CGSize(width: 1232, height: 740)

    var body: some View {
        ZStack(alignment: .topLeading) {
            FrameWallpaper(dark: dark)
            Rectangle().fill(.black.opacity(0.25)).frame(height: 28)
            Group {
                if data.hasSeveralChannels { channels } else { one }
            }
            .padding(.top, 56).padding(.leading, 40)
        }
    }

    private var one: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(spacing: 20) {
                widget(.overview, .large)
                HStack(spacing: 24) {
                    widget(.live, .small); widget(.subscribers, .small)
                }
            }
            VStack(spacing: 20) {
                widget(.views, .large)
                widget(.watchTime, .medium)
            }
            VStack(spacing: 20) {
                widget(.latest, .medium)
                widget(.topVideos, .large)
            }
        }
    }

    /// The same widgets for two channels, side by side.
    private var channels: some View {
        HStack(alignment: .top, spacing: 20) {
            ForEach([String?.none, FrameData.second], id: \.self) { channel in
                VStack(spacing: 20) {
                    widget(.views, .large, channel)
                    HStack(spacing: 24) {
                        widget(.subscribers, .small, channel); widget(.watchTime, .small, channel)
                    }
                }
            }
            VStack(spacing: 20) {
                widget(.topVideos, .medium)
                widget(.topVideos, .medium, FrameData.second)
                widget(.latest, .medium, FrameData.second)
            }
        }
    }

    private func widget(_ kind: StudioWidgetKind, _ size: WidgetSize, _ channel: String? = nil) -> some View {
        FramedWidget(
            need: WidgetNeed(kind: kind, channelID: channel), size: size, snapshot: data, box: size.box(), dark: dark,
            store: store)
    }
}
