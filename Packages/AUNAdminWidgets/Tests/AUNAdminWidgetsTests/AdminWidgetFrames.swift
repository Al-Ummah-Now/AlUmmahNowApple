import AUNCoreBridge
import AUNDesign
import AUNWidgetFrames
import AUNWidgetParts
import SwiftUI
import XCTest

@testable import AUNAdminWidgets

/// Pictures of every Admin widget for review (scripts/screenshots.sh admin-widgets-*); skipped in normal test runs. Each is an
/// attachment `widgetframe__<folder>__<name>`, which scripts/file-widget-frames.py files.
@MainActor
final class AdminWidgetFrames: XCTestCase {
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

    /// Both looks, `<name>-dark` and `<name>-light`.
    private func keep(_ view: some View, _ folder: String, _ name: String, scale: CGFloat? = nil) throws {
        for dark in [true, false] { try keep(view, folder, "\(name)-\(dark ? "dark" : "light")", scale: scale, dark: dark) }
    }

    private func keep(_ view: some View, _ folder: String, _ name: String, scale: CGFloat? = nil, dark: Bool) throws {
        let attachment = XCTAttachment(
            data: try FrameImage.render(view.environment(\.framesAreDark, dark), scale: scale ?? self.scale),
            uniformTypeIdentifier: "public.png")
        attachment.name = "widgetframe__\(platform)-\(folder)__\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func frame(
        _ kind: AdminWidgetKind, _ size: WidgetSize, _ language: AppLanguage, board: AdminSampleBoard.State = .usual,
        preset: AdminWidgetPreset = .all, period: Int = 30, small: Bool = false
    ) -> FramedAdminWidget {
        FramedAdminWidget(
            kind: kind, size: size, language: language, state: .ready(AdminFrames.figures(language, board)), preset: preset,
            period: period, box: size.box(small: small))
    }

    func testInPlace() throws {
        for language in languages {
            let arabic = language == .ar
            for board in [AdminSampleBoard.State.usual, .trouble] {
                let name = "\(board.rawValue)-\(language.rawValue)"
                #if os(macOS)
                    try keep(
                        ComposedScene(size: AdminDesktop.size, arabic: arabic) { AdminDesktop(language: language, board: board) },
                        "1-in-place", "composed-desktop-\(name)")
                #else
                    for page in 0..<2 {
                        try keep(
                            ComposedScene(size: AdminPhone.size, arabic: arabic) {
                                AdminPhone(language: language, board: board, page: page)
                            }, "1-in-place", "composed-home-\(page + 1)-\(name)")
                    }
                    try keep(
                        ComposedScene(size: CGSize(width: 440, height: 520), arabic: arabic) {
                            AdminLockScreen(language: language, board: board)
                        }, "1-in-place", "composed-lock-\(name)", dark: true)
                #endif
            }
        }
    }

    func testEveryWidget() throws {
        for language in languages {
            for kind in AdminWidgetKind.allCases {
                for size in kind.sizes where !size.isAccessory {
                    try keep(
                        frame(kind, size, language), "2-each-widget", "\(kind.rawValue)-\(size.rawValue)-\(language.rawValue)")
                }
            }
            try keep(sheet(AdminWidgetKind.allCases, language), "2-each-widget", "all-\(language.rawValue)", scale: 2)
            try keep(
                sheet(AdminWidgetKind.allCases, language, board: .trouble), "2-each-widget", "all-trouble-\(language.rawValue)",
                scale: 2)
            let presets = HStack(alignment: .top, spacing: 18) {
                ForEach(AdminWidgetPreset.allCases, id: \.self) { self.frame(.overview, .large, language, preset: $0) }
            }
            try keep(presets.padding(24).background(FrameWall()), "2-each-widget", "presets-\(language.rawValue)", scale: 2)
        }
    }

    /// The smallest iPhone's boxes, larger text and the other periods.
    func testTightFits() throws {
        for language in languages {
            try keep(
                sheet(AdminWidgetKind.allCases, language, small: true), "3-fits", "smallest-iphone-\(language.rawValue)", scale: 2
            )
            for period in [7, 90] {
                try keep(
                    sheet(AdminWidgetKind.allCases.filter(\.hasPeriod), language, period: period), "3-fits",
                    "\(period)-days-\(language.rawValue)", scale: 2)
            }
            #if os(iOS)
                try keep(
                    sheet(AdminWidgetKind.allCases, language).dynamicTypeSize(.accessibility1), "3-fits",
                    "large-text-\(language.rawValue)", scale: 2)
            #endif
        }
    }

    func testStates() throws {
        for language in languages {
            let usual = AdminFrames.figures(language, .usual)
            let states: [(String, AdminWidgetKind, AdminWidgetState, Date)] = [
                ("Never opened", .attention, .waiting, AdminFrames.now), ("Signed out", .costs, .signedOut, AdminFrames.now),
                ("No longer staff", .users, .notStaff, AdminFrames.now), ("Passkey needed", .visits, .passkey, AdminFrames.now),
                ("Not allowed to see it", .costs, .ready(AdminFrames.forbidden), AdminFrames.now),
                ("Not loaded", .jobs, .failed, AdminFrames.now),
                ("Over a day old", .health, .expired, AdminFrames.now),
                ("5 hours old", .visits, .ready(usual), AdminFrames.now + 5 * 3600),
                ("Nothing waits", .attention, .ready(AdminFrames.figures(language, .quiet)), AdminFrames.now),
                ("Nobody on air", .live, .ready(AdminFrames.figures(language, .quiet)), AdminFrames.now),
                ("No jobs", .jobs, .ready(AdminFrames.figures(language, .quiet)), AdminFrames.now),
            ]
            let sheet = VStack(alignment: .leading, spacing: 16) {
                ForEach(states.indices, id: \.self) { index in
                    let (name, kind, state, now) = states[index]
                    HStack(alignment: .center, spacing: 16) {
                        Text(verbatim: name).font(.system(size: 13, weight: .semibold)).foregroundStyle(FrameInk())
                            .frame(width: 130, alignment: .leading)
                        ForEach([WidgetSize.small, .medium], id: \.self) { size in
                            FramedAdminWidget(
                                kind: kind, size: size, language: language, state: state, box: size.box(), now: now)
                        }
                    }
                }
            }
            try keep(sheet.padding(24).background(FrameWall()), "4-states", "states-\(language.rawValue)", scale: 2)
        }
    }

    /// Every widget and size on one sheet, in two halves when they are many: an iPhone draws nothing over 8192 pixels high.
    private func sheet(
        _ kinds: [AdminWidgetKind], _ language: AppLanguage, board: AdminSampleBoard.State = .usual, period: Int = 30,
        small: Bool = false
    ) -> some View {
        let halves = kinds.count > 7 ? [kinds.prefix(kinds.count / 2 + 1), kinds.dropFirst(kinds.count / 2 + 1)] : [kinds[...]]
        return HStack(alignment: .top, spacing: 36) {
            ForEach(halves.indices, id: \.self) { half in
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(halves[half]) { kind in
                        HStack(alignment: .top, spacing: 18) {
                            ForEach(kind.sizes.filter { !$0.isAccessory }, id: \.self) { size in
                                self.frame(kind, size, language, board: board, period: period, small: small)
                            }
                        }
                    }
                }
            }
        }
        .padding(24).background(FrameWall())
    }
}

@MainActor
enum AdminFrames {
    static let now = ISO8601DateFormatter().date(from: "2026-12-24T09:41:45Z")!

    static func figures(_ language: AppLanguage, _ state: AdminSampleBoard.State) -> AdminFigures {
        AdminSampleBoard.figures(language, state: state, now: now)
    }

    /// What an account without a single permission gets.
    static let forbidden = AdminFigures(
        asOf: now, waiting: .forbidden, users: .forbidden, visits: .forbidden, views: .forbidden, costs: .forbidden,
        playback: .forbidden, newsletter: .forbidden, content: .forbidden, site: .forbidden, live: .forbidden, jobs: .forbidden)
}

extension EnvironmentValues {
    /// The look a picture is drawn in.
    @Entry var framesAreDark = true
}

/// What a sheet of widgets lies on.
private struct FrameWall: View {
    @Environment(\.framesAreDark) private var dark

    var body: some View { Color(white: dark ? 0.12 : 0.84) }
}

/// The names on a sheet.
private struct FrameInk: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> Color { environment.framesAreDark ? .white : .black }
}

/// A widget as the system frames it: its own ground and margins in the given box.
struct FramedAdminWidget: View {
    @Environment(\.framesAreDark) private var dark
    let kind: AdminWidgetKind
    let size: WidgetSize
    let language: AppLanguage
    let state: AdminWidgetState
    var preset = AdminWidgetPreset.all
    var period = 30
    let box: CGSize
    var now = AdminFrames.now

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        AdminWidgetView(kind: kind, size: size, period: period, preset: preset, state: state, language: language, now: now)
            .padding(size.isAccessory ? 0 : 16)
            .frame(width: box.width, height: box.height)
            .background {
                if !size.isAccessory {
                    AdminWidgetView.ground(size)
                        .modifier(WidgetLook(language: language, theme: FanousTheme(.fallback, dark: dark)))
                        .modifier(WidgetTextScale())
                }
            }
            .containerShape(shape)
            .clipShape(size.isAccessory ? AnyShape(Rectangle()) : AnyShape(shape))
            .environment(\.colorScheme, dark ? .dark : .light)
            .environment(\.hasWidgetLinks, false)
    }
}

/// Widgets of one made-up site, placed on a made-up screen.
@MainActor
private protocol AdminScreen: View {
    var language: AppLanguage { get }
    var board: AdminSampleBoard.State { get }
}

extension AdminScreen {
    fileprivate func widget(
        _ kind: AdminWidgetKind, _ size: WidgetSize, _ preset: AdminWidgetPreset = .all
    ) -> some View {
        FramedAdminWidget(
            kind: kind, size: size, language: language, state: .ready(AdminFrames.figures(language, board)), preset: preset,
            box: size.box())
    }

    fileprivate var clock: Text { Text(verbatim: language == .ar ? "٩:٤١" : "9:41") }
}

struct AdminPhone: AdminScreen {
    @Environment(\.framesAreDark) private var dark
    let language: AppLanguage
    let board: AdminSampleBoard.State
    let page: Int

    static let size = CGSize(width: 440, height: 956)

    var body: some View {
        ZStack(alignment: .top) {
            FrameWallpaper(dark: dark)
            VStack(spacing: 24) {
                clock.font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 52).padding(.top, 22).padding(.bottom, 6)
                if page == 0 {
                    widget(.attention, .large)
                    HStack(spacing: 24) {
                        widget(.health, .small); widget(.live, .small)
                    }
                    widget(.costs, .medium)
                } else {
                    widget(.overview, .medium, .critical)
                    HStack(spacing: 24) {
                        widget(.users, .small); widget(.jobs, .small)
                    }
                    widget(.visits, .large)
                }
                Spacer()
            }
            HStack(spacing: 28) {
                ForEach(0..<4, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color(hue: 0.5 + Double(index) * 0.12, saturation: 0.25, brightness: 0.45))
                        .frame(width: 66, height: 66)
                }
            }
            .padding(16).background(RoundedRectangle(cornerRadius: 34, style: .continuous).fill(.white.opacity(0.18)))
            .frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 18)
        }
    }
}

struct AdminLockScreen: AdminScreen {
    let language: AppLanguage
    let board: AdminSampleBoard.State

    var body: some View {
        ZStack(alignment: .top) {
            FrameWallpaper(dark: true)
            VStack(spacing: 8) {
                widget(.attention, .inline).padding(.top, 70)
                clock.font(.system(size: 96, weight: .semibold))
                HStack(spacing: 14) {
                    widget(.attention, .circular)
                    widget(.health, .circular)
                    widget(.visits, .rectangular)
                }
                HStack(spacing: 14) {
                    widget(.live, .rectangular)
                    widget(.jobs, .circular)
                    widget(.users, .circular)
                }
            }
            .foregroundStyle(.white)
        }
    }
}

struct AdminDesktop: AdminScreen {
    @Environment(\.framesAreDark) private var dark
    let language: AppLanguage
    let board: AdminSampleBoard.State

    static let size = CGSize(width: 1232, height: 740)

    var body: some View {
        ZStack(alignment: .topLeading) {
            FrameWallpaper(dark: dark)
            Rectangle().fill(.black.opacity(0.25)).frame(height: 28)
            HStack(alignment: .top, spacing: 20) {
                VStack(spacing: 20) {
                    widget(.attention, .large)
                    HStack(spacing: 24) {
                        widget(.health, .small); widget(.live, .small)
                    }
                }
                VStack(spacing: 20) {
                    widget(.costs, .large)
                    widget(.jobs, .medium)
                }
                VStack(spacing: 20) {
                    widget(.playback, .medium)
                    widget(.visits, .large)
                }
            }
            .padding(.top, 56).padding(.leading, 40)
        }
    }
}
