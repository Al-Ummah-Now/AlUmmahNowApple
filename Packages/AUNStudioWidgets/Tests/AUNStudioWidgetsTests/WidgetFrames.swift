import AUNCoreBridge
import AUNDesign
import AUNWidgetFrames
import SwiftUI
import WidgetKit
import XCTest

@testable import AUNStudioWidgets
@testable import AUNWidgetParts

/// Pictures of every widget for review (scripts/screenshots.sh studio-widgets); skipped in normal test runs. Each is an
/// attachment `widgetframe__<folder>__<name>`, which scripts/file-widget-frames.py files.
@MainActor
final class WidgetFrames: XCTestCase {
    /// scripts/screenshots.sh makes one pass per language.
    private let languages: [AppLanguage] = {
        let asked = ProcessInfo.processInfo.environment["AUN_SCREENSHOT_LANGUAGES"]?.split(separator: ",").map(String.init)
        return AppLanguage.allCases.filter { asked?.contains($0.rawValue) ?? true }
    }()
    #if os(macOS)
        private let platform = "mac"
        private let scale: CGFloat = 2
    #else
        private let platform = "ios"
        private let scale: CGFloat = 3
    #endif

    override func setUp() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AUN_SCREENSHOTS"] == "1", "rendered by scripts/screenshots.sh")
    }

    private func keep(_ view: some View, _ folder: String, _ name: String, scale: CGFloat? = nil) throws {
        let png = try FrameImage.render(view, scale: scale ?? self.scale)
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = "widgetframe__\(platform)-\(folder)__\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private var themes: [(name: String, dark: Bool)] { [("dark", true), ("light", false)] }

    func testInPlace() throws {
        let data = try FrameData()
        for language in languages {
            for theme in themes {
                let snapshot = data.snapshot(language)
                let two = data.snapshot(language, several: true)
                let arabic = language == .ar
                #if os(macOS)
                    try keep(
                        ComposedScene(size: FrameDesktop.size, arabic: arabic) {
                            FrameDesktop(data: snapshot, store: data.store, dark: theme.dark)
                        }, "1-in-place", "composed-desktop-\(language.rawValue)-\(theme.name)")
                    try keep(
                        ComposedScene(size: FrameDesktop.size, arabic: arabic) {
                            FrameDesktop(data: two, store: data.store, dark: theme.dark)
                        }, "1-in-place", "composed-desktop-two-channels-\(language.rawValue)-\(theme.name)")
                #else
                    for page in 0..<2 {
                        try keep(
                            ComposedScene(size: FramePhone.size, arabic: arabic) {
                                FramePhone(data: snapshot, store: data.store, dark: theme.dark, page: page)
                            }, "1-in-place", "composed-home-\(page + 1)-\(language.rawValue)-\(theme.name)")
                    }
                    try keep(
                        ComposedScene(size: FramePhone.size, arabic: arabic) {
                            FramePhone(data: two, store: data.store, dark: theme.dark, page: 2)
                        }, "1-in-place", "composed-home-two-channels-\(language.rawValue)-\(theme.name)")
                #endif
            }
            #if os(iOS)
                try keep(
                    ComposedScene(size: CGSize(width: 440, height: 520), arabic: language == .ar) {
                        FrameLockScreen(data: data.snapshot(language), store: data.store)
                    }, "1-in-place", "composed-lock-\(language.rawValue)")
                try keep(
                    ComposedScene(size: CGSize(width: 440, height: 520), arabic: language == .ar) {
                        FrameLockScreen(data: data.snapshot(language, several: true), store: data.store)
                    }, "1-in-place", "composed-lock-two-channels-\(language.rawValue)")
            #endif
        }
    }

    func testEveryWidget() throws {
        let data = try FrameData()
        for language in languages {
            for theme in themes {
                let snapshot = data.snapshot(language)
                for kind in StudioWidgetKind.allCases {
                    for size in kind.sizes where !size.isAccessory {
                        try keep(
                            FramedWidget(
                                need: WidgetNeed(kind: kind), size: size, snapshot: snapshot, box: size.box(), dark: theme.dark,
                                store: data.store), "2-each-widget",
                            "\(kind.name)-\(size.rawValue)-\(language.rawValue)-\(theme.name)")
                    }
                }
                try keep(
                    sheet(snapshot, data.store, dark: theme.dark), "2-each-widget", "all-\(language.rawValue)-\(theme.name)",
                    scale: 2)
            }
        }
    }

    /// Every widget of a channel with a long name, once there are several.
    func testSeveralChannels() throws {
        let data = try FrameData()
        for language in languages {
            let two = data.snapshot(language, several: true)
            for theme in themes {
                try keep(
                    sheet(two, data.store, dark: theme.dark, channel: FrameData.second), "2-each-widget",
                    "all-long-name-\(language.rawValue)-\(theme.name)", scale: 2)
            }
            try keep(
                sheet(two, data.store, dark: true, small: true, channel: FrameData.second), "3-fits",
                "smallest-iphone-long-name-\(language.rawValue)", scale: 2)
        }
    }

    /// The smallest iPhone's boxes, every period, every site theme, and larger text.
    func testTightFits() throws {
        let data = try FrameData()
        for language in languages {
            let snapshot = data.snapshot(language)
            try keep(
                sheet(snapshot, data.store, dark: true, small: true), "3-fits", "smallest-iphone-\(language.rawValue)", scale: 2)
            for period in [AnalyticsRange.days7, .days90] {
                try keep(
                    sheet(snapshot, data.store, dark: true, period: period), "3-fits",
                    "\(period.rawValue)-days-\(language.rawValue)",
                    scale: 2)
            }
            #if os(iOS)
                // A Mac has no text size setting for widgets.
                try keep(
                    sheet(snapshot, data.store, dark: true).dynamicTypeSize(.accessibility1), "3-fits",
                    "large-text-\(language.rawValue)", scale: 2)
                try keep(
                    sheet(data.snapshot(language, several: true), data.store, dark: true, small: true, channel: FrameData.second)
                        .dynamicTypeSize(.xxxLarge), "3-fits", "larger-text-smallest-iphone-\(language.rawValue)", scale: 2)
            #endif
            for theme in FanousThemeID.allCases where theme != .lantern {
                for mode in themes {
                    try keep(
                        sheet(data.snapshot(language, theme: theme), data.store, dark: mode.dark), "3-fits",
                        "theme-\(theme.rawValue)-\(language.rawValue)-\(mode.name)", scale: 2)
                }
            }
        }
    }

    /// The ground by itself and close up, and the pattern in place of a missing thumbnail.
    func testBackground() throws {
        let data = try FrameData()
        for language in languages {
            var bare = data.snapshot(language)
            bare.channels[0].latest?.video?.art = nil
            for index in 0..<5 { bare.channels[0].top[AnalyticsRange.days28.rawValue]?.videos[index].art = nil }
            for theme in themes {
                let name = "\(language.rawValue)-\(theme.name)"
                let look = WidgetLook(language: language, theme: FanousTheme(.lantern, dark: theme.dark))
                for size in [WidgetSize.small, .medium, .large] {
                    let ground = WidgetGround(kind: size == .large ? .overview : .views, size: size).modifier(look)
                        .frame(width: size.box().width, height: size.box().height)
                        .containerShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    try keep(ground, "6-background", "ground-\(size.rawValue)-\(name)", scale: 4)
                }
                let sheet = VStack(alignment: .leading, spacing: 18) {
                    ForEach([StudioWidgetKind.latest, .topVideos], id: \.self) { kind in
                        HStack(alignment: .top, spacing: 18) {
                            ForEach([WidgetSize.medium, .large], id: \.self) { size in
                                FramedWidget(
                                    need: WidgetNeed(kind: kind), size: size, snapshot: bare, box: size.box(), dark: theme.dark,
                                    store: data.store)
                            }
                        }
                    }
                }
                try keep(
                    sheet.padding(24).background(theme.dark ? Color(white: 0.12) : Color(white: 0.8)), "6-background",
                    "no-thumbnail-\(name)", scale: 2)
            }
        }
    }

    /// Where the pattern is left out: the rendering modes in which the system recolours a widget, and the settings for a
    /// plainer screen. The recolouring itself is imitated: only the system does it.
    func testPlainModes() throws {
        let data = try FrameData()
        for language in languages {
            let snapshot = data.snapshot(language)
            func row(dark: Bool) -> some View {
                HStack(alignment: .top, spacing: 18) {
                    ForEach([WidgetSize.small, .medium, .large], id: \.self) { size in
                        FramedWidget(
                            need: WidgetNeed(kind: .views), size: size, snapshot: snapshot, box: size.box(), dark: dark,
                            store: data.store)
                    }
                }
                .padding(24)
            }
            for theme in themes {
                let name = "\(language.rawValue)-\(theme.name)"
                let ground = theme.dark ? Color(white: 0.12) : Color(white: 0.8)
                for (mode, words) in [(WidgetRenderingMode.accented, "tinted"), (.vibrant, "vibrant")] {
                    let recoloured = row(dark: theme.dark).environment(\.widgetRenderingMode, mode).grayscale(1)
                    try keep(
                        recoloured.colorMultiply(mode == .accented ? Color(red: 0.7, green: 0.85, blue: 1) : .white)
                            .background(ground), "7-plain", "imitated-\(words)-\(name)", scale: 2)
                }
                try keep(
                    row(dark: theme.dark).environment(\._colorSchemeContrast, .increased).background(ground), "7-plain",
                    "increased-contrast-\(name)", scale: 2)
                try keep(
                    row(dark: theme.dark).environment(\._accessibilityReduceTransparency, true).background(ground), "7-plain",
                    "reduced-transparency-\(name)", scale: 2)
            }
        }
    }

    func testStates() throws {
        let data = try FrameData()
        for language in languages {
            for theme in themes {
                let states = states(data, language)
                let sheet = VStack(alignment: .leading, spacing: 16) {
                    ForEach(states.indices, id: \.self) { index in
                        HStack(alignment: .top, spacing: 16) {
                            Text(verbatim: states[index].name).font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(theme.dark ? .white : .black).frame(width: 130, alignment: .leading)
                            ForEach([WidgetSize.small, .medium], id: \.self) { size in
                                if states[index].need.kind.sizes.contains(size) {
                                    FramedWidget(
                                        need: states[index].need, size: size, snapshot: states[index].snapshot, box: size.box(),
                                        dark: theme.dark, store: data.store, now: states[index].now)
                                }
                            }
                        }
                    }
                }
                .padding(24).background(theme.dark ? Color(white: 0.12) : Color(white: 0.8))
                try keep(sheet, "4-states", "states-\(language.rawValue)-\(theme.name)", scale: 2)
            }
        }
    }

    @MainActor private struct StateFrame {
        var name: String
        var need: WidgetNeed
        var snapshot: WidgetSnapshot?
        var now: Date = FrameData.now
    }

    private func states(_ data: FrameData, _ language: AppLanguage) -> [StateFrame] {
        let full = data.snapshot(language)
        func changed(_ change: (inout WidgetSnapshot) -> Void) -> WidgetSnapshot {
            var copy = full
            change(&copy)
            return copy
        }
        let views = WidgetNeed(kind: .views)
        var two = data.snapshot(language, several: true)
        two.channels[1].canSeeNumbers = false
        let later = FrameData.now.addingTimeInterval(26 * 3600)
        return [
            StateFrame(name: "Old numbers", need: views, snapshot: full, now: later),
            StateFrame(name: "Old overview", need: WidgetNeed(kind: .overview), snapshot: full, now: later),
            StateFrame(
                name: "Old, two channels", need: WidgetNeed(kind: .views, channelID: FrameData.second),
                snapshot: data.snapshot(language, several: true), now: later),
            StateFrame(
                name: "No access to one", need: WidgetNeed(kind: .views, channelID: FrameData.second), snapshot: two),
            StateFrame(
                name: "Signed out", need: views,
                snapshot: changed {
                    $0.status = .signedOut; $0.channels = []
                }),
            StateFrame(name: "Not loaded yet", need: views, snapshot: changed { $0.channels[0].days = nil }),
            StateFrame(name: "No access", need: views, snapshot: changed { $0.channels[0].canSeeNumbers = false }),
            StateFrame(name: "Channel removed", need: WidgetNeed(kind: .views, channelID: "gone"), snapshot: full),
            StateFrame(name: "No channel", need: views, snapshot: changed { $0.channels = [] }),
            StateFrame(name: "No videos", need: views, snapshot: changed { $0.channels[0].days?.videos = 0 }),
            StateFrame(name: "Next stream", need: WidgetNeed(kind: .live), snapshot: data.snapshot(language, onAir: false)),
            StateFrame(
                name: "No stream", need: WidgetNeed(kind: .live),
                snapshot: changed { $0.channels[0].live = WidgetLive(readAt: FrameData.now) }),
            StateFrame(name: "Live, not sure", need: WidgetNeed(kind: .live), snapshot: full, now: FrameData.now + 40 * 60),
        ]
    }

    /// Every widget and size on one sheet.
    private func sheet(
        _ snapshot: WidgetSnapshot, _ store: WidgetSnapshotStore, dark: Bool, small: Bool = false,
        period: AnalyticsRange = .days28, channel: String? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(StudioWidgetKind.allCases, id: \.self) { kind in
                HStack(alignment: .top, spacing: 18) {
                    ForEach(kind.sizes.filter { !$0.isAccessory }, id: \.self) { size in
                        FramedWidget(
                            need: WidgetNeed(kind: kind, channelID: channel, period: period), size: size, snapshot: snapshot,
                            box: size.box(small: small),
                            dark: dark, store: store)
                    }
                }
            }
        }
        .padding(24).background(dark ? Color(white: 0.12) : Color(white: 0.8))
    }
}
