import AUNWidgetParts
import ImageIO
import SwiftUI

/// A dusk or a day to stand in for the person's own wallpaper.
public struct FrameWallpaper: View {
    let dark: Bool

    public init(dark: Bool) { self.dark = dark }

    public var body: some View {
        Canvas { context, size in
            let sky =
                dark
                ? [
                    Color(red: 0.03, green: 0.06, blue: 0.14), Color(red: 0.2, green: 0.17, blue: 0.3),
                    Color(red: 0.5, green: 0.33, blue: 0.3),
                ]
                : [
                    Color(red: 0.55, green: 0.73, blue: 0.86), Color(red: 0.85, green: 0.88, blue: 0.88),
                    Color(red: 0.97, green: 0.85, blue: 0.7),
                ]
            context.fill(
                Path(CGRect(origin: .zero, size: size)),
                with: .linearGradient(Gradient(colors: sky), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height * 0.8)))
            for hill in 0..<4 {
                let base = size.height * (0.62 + 0.1 * CGFloat(hill))
                let path = Path { path in
                    path.move(to: CGPoint(x: 0, y: size.height))
                    for step in 0...60 {
                        let x = CGFloat(step) / 60
                        let y = base + sin(x * (3 + CGFloat(hill)) + CGFloat(hill) * 1.8) * size.height * 0.05
                        path.addLine(to: CGPoint(x: x * size.width, y: y))
                    }
                    path.addLine(to: CGPoint(x: size.width, y: size.height))
                }
                let depth = 0.32 - 0.07 * Double(hill)
                context.fill(
                    path,
                    with: .color(
                        dark
                            ? Color(red: depth * 0.8, green: depth * 0.62, blue: depth)
                            : Color(red: 0.4 + depth, green: 0.45 + depth, blue: 0.42 + depth * 0.7)))
            }
        }
    }
}

/// Real drawings of the widgets on a made-up screen. The strip under it says so: it is no photograph of a Home Screen.
public struct ComposedScene<Screen: View>: View {
    let size: CGSize
    let arabic: Bool
    let screen: Screen

    public init(size: CGSize, arabic: Bool, @ViewBuilder screen: () -> Screen) {
        self.size = size
        self.arabic = arabic
        self.screen = screen()
    }

    public var body: some View {
        VStack(spacing: 0) {
            screen.frame(width: size.width, height: size.height).clipped()
            Text(verbatim: "Composed picture: the widgets’ own drawings on a made-up screen, with made-up numbers")
                .font(.system(size: 11)).foregroundStyle(.white).frame(width: size.width, height: 26).background(.black)
        }
        .environment(\.layoutDirection, arabic ? .rightToLeft : .leftToRight)
    }
}

/// Draws a view into a PNG file's bytes.
@MainActor
public enum FrameImage {
    public enum Failure: Error { case notDrawn }

    public static func png(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else {
            throw Failure.notDrawn
        }
        CGImageDestinationAddImage(target, image, nil)
        guard CGImageDestinationFinalize(target) else { throw Failure.notDrawn }
        return data as Data
    }

    public static func render(_ view: some View, scale: CGFloat) throws -> Data {
        // A simulator short of memory now and then draws nothing; the second time it does.
        for _ in 0..<2 {
            let data: Data? = try autoreleasepool {
                let renderer = ImageRenderer(content: view)
                renderer.scale = scale
                return try renderer.cgImage.map(png)
            }
            if let data { return data }
        }
        throw Failure.notDrawn
    }
}

extension WidgetSize {
    /// The largest iPhone's and the Mac's boxes, and the smallest iPhone's.
    public func box(small: Bool = false) -> CGSize {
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
