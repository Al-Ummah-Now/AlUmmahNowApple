import AUNCoreBridge
import AUNDesign
import SwiftUI
import XCTest

@testable import AUNStudioWidgets

/// The made-up channel of the review pictures, with thumbnails drawn here.
@MainActor
struct FrameData {
    let store: WidgetSnapshotStore
    private let art: [String]

    init() throws {
        store = WidgetSnapshotStore(folder: .temporaryDirectory.appending(path: "widget-frames"))
        var names: [String] = []
        for index in 0..<5 {
            let renderer = ImageRenderer(content: FrameThumbnail(index: index).frame(width: 640, height: 360))
            let image = try XCTUnwrap(renderer.cgImage)
            XCTAssertTrue(try store.saveArt(FrameImage.png(image), name: "frame-\(index).jpg"))
            names.append("frame-\(index).jpg")
        }
        art = names
    }

    private static let titles: [AppLanguage: [String]] = [
        .en: [
            "Planting olive trees in spring", "A morning walk by the river", "How we bake bread at home",
            "Stars over the desert", "Repairing an old wooden boat",
        ],
        .ar: [
            "زراعة الزيتون في الربيع", "نزهة صباحية على النهر", "كيف نخبز الخبز في البيت", "نجوم فوق الصحراء",
            "إصلاح قارب خشبي قديم",
        ],
    ]

    static let now = ISO8601DateFormatter().date(from: "2026-12-23T14:24:00Z")!

    func snapshot(_ language: AppLanguage, theme: FanousThemeID = .lantern, onAir: Bool = true) -> WidgetSnapshot {
        var snapshot = WidgetSamples.snapshot(language: language, themeID: theme.rawValue, onAir: onAir, now: Self.now)
        let titles = Self.titles[language] ?? []
        snapshot.channels[0].name = language == .ar ? "حديقة الصباح" : "Morning Garden"
        for period in WidgetNeed.periods {
            for index in titles.indices {
                snapshot.channels[0].top[period.rawValue]?.videos[index].title = titles[index]
                snapshot.channels[0].top[period.rawValue]?.videos[index].art = art[index]
            }
        }
        snapshot.channels[0].latest?.video?.title = titles[1]
        snapshot.channels[0].latest?.video?.art = art[1]
        let stream = language == .ar ? "أسئلة وأجوبة من الحديقة" : "Questions from the garden"
        snapshot.channels[0].live?.onAir?.title = stream
        for index in 0..<3 { snapshot.channels[0].live?.upcoming[index].title = stream }
        return snapshot
    }
}

/// A picture nobody could take for a real video's.
private struct FrameThumbnail: View {
    let index: Int

    var body: some View {
        let hue = [0.33, 0.55, 0.09, 0.68, 0.48][index % 5]
        ZStack {
            LinearGradient(
                colors: [
                    Color(hue: hue, saturation: 0.45, brightness: 0.85), Color(hue: hue, saturation: 0.75, brightness: 0.35),
                ],
                startPoint: .top, endPoint: .bottom)
            Circle().fill(.white.opacity(0.75)).frame(width: 90).offset(x: CGFloat(index * 70 - 140), y: -70)
            Ellipse().fill(Color(hue: hue, saturation: 0.7, brightness: 0.28)).frame(width: 760, height: 260).offset(
                x: -90, y: 170)
            Ellipse().fill(Color(hue: hue, saturation: 0.75, brightness: 0.2)).frame(width: 700, height: 220).offset(
                x: 190, y: 190)
        }
        .clipped()
    }
}

@MainActor
enum FrameImage {
    static func png(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        let target = try XCTUnwrap(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(target, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(target))
        return data as Data
    }

    static func render(_ view: some View, scale: CGFloat) throws -> Data {
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        return try png(try XCTUnwrap(renderer.cgImage))
    }
}

/// A widget as the system frames it: its own ground and margins in the given box.
struct FramedWidget: View {
    let need: WidgetNeed
    let size: WidgetSize
    let snapshot: WidgetSnapshot?
    let box: CGSize
    let dark: Bool
    let store: WidgetSnapshotStore
    var now = FrameData.now

    var body: some View {
        let theme = FanousTheme(snapshot.flatMap { FanousThemeID(rawValue: $0.themeID) } ?? .fallback, dark: dark)
        let look = WidgetLook(language: snapshot?.language ?? .en, theme: theme)
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        StudioWidgetView(need: need, size: size, snapshot: snapshot, now: now) { [store] in store.artURL($0) }
            .padding(size.isAccessory ? 0 : 16)
            .frame(width: box.width, height: box.height)
            .background { if !size.isAccessory { WidgetGround().modifier(look) } }
            .containerShape(shape)
            .clipShape(size.isAccessory ? AnyShape(Rectangle()) : AnyShape(shape))
            .environment(\.colorScheme, dark ? .dark : .light)
            .environment(\.hasWidgetLinks, false)
    }
}

extension WidgetSize {
    /// The largest iPhone's and the Mac's boxes, and the smallest iPhone's.
    func box(small: Bool = false) -> CGSize {
        switch self {
        case .small: CGSize(width: small ? 148 : 170, height: small ? 148 : 170)
        case .medium: CGSize(width: small ? 321 : 364, height: small ? 148 : 170)
        case .large: CGSize(width: small ? 321 : 364, height: small ? 324 : 382)
        case .circular: CGSize(width: 76, height: 76)
        case .rectangular: CGSize(width: 172, height: 76)
        case .inline: CGSize(width: 257, height: 26)
        }
    }
}
