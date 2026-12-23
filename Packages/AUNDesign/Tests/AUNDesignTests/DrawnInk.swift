import AUNCoreBridge
import SwiftUI

@testable import AUNDesign

/// Where something is drawn in a view, in points from the view's top.
struct Drawn: CustomStringConvertible {
    let top: CGFloat
    let bottom: CGFloat
    /// The view's height.
    let height: CGFloat

    var middle: CGFloat { (top + bottom) / 2 }
    /// How far below the view's centre it is.
    var offCentre: CGFloat { middle - height / 2 }
    var description: String { "ink \(top)–\(bottom) in \(height), \(offCentre) below the centre" }

    static let scale: CGFloat = 4

    /// What differs between the view with the thing shown and the same view without it.
    init?(shown: CGImage?, hidden: CGImage?) {
        guard let shown, let hidden, shown.width == hidden.width, shown.height == hidden.height,
            let new = Self.pixels(shown), let old = Self.pixels(hidden)
        else { return nil }
        let row = shown.width * 4
        let rows = (0..<shown.height).filter { y in
            (y * row..<(y + 1) * row).contains { abs(Int(new[$0]) - Int(old[$0])) > 90 }
        }
        guard let first = rows.first, let last = rows.last else { return nil }
        top = CGFloat(first) / Self.scale
        bottom = CGFloat(last + 1) / Self.scale
        height = CGFloat(shown.height) / Self.scale
    }

    private static func pixels(_ image: CGImage) -> [UInt8]? {
        var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let drawn = data.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return context != nil
        }
        return drawn ? data : nil
    }
}

/// White on black in the case's theme and language, so text and icons stand out from any surface but their own.
@MainActor private func staged(_ item: LineCentringTests.Case, _ view: some View) -> some View {
    view
        .foregroundStyle(.white)
        .background(.black)
        .fanousTheme(item.theme, dark: true)
        .environment(\.l10n, L10n(item.language))
        .environment(\.locale, item.language.locale)
        .environment(\.layoutDirection, item.language.isRTL ? .rightToLeft : .leftToRight)
}

/// Draws a view with and without the thing to measure.
@MainActor func draw<Content: View>(
    _ item: LineCentringTests.Case, @ViewBuilder _ view: (_ shown: Bool) -> Content
) -> Drawn? {
    func image(_ shown: Bool) -> CGImage? {
        let renderer = ImageRenderer(content: staged(item, view(shown)))
        renderer.scale = Drawn.scale
        return renderer.cgImage
    }
    return Drawn(shown: image(true), hidden: image(false))
}

#if os(iOS)
    import UIKit

    /// The same for views the system draws (a text field), which `ImageRenderer` leaves out.
    @MainActor func drawHosted<Content: View>(
        _ item: LineCentringTests.Case, @ViewBuilder _ view: (_ shown: Bool) -> Content
    ) -> Drawn? {
        func image(_ shown: Bool) -> CGImage? {
            let host = UIHostingController(rootView: staged(item, view(shown)))
            host.safeAreaRegions = []
            let size = host.sizeThatFits(in: CGSize(width: 400, height: 400))
            // Clear of the status bar: a field scrolls its text out of a safe area taller than itself.
            let window = UIWindow(frame: CGRect(origin: CGPoint(x: 0, y: 300), size: size))
            window.rootViewController = host
            window.isHidden = false
            window.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            let format = UIGraphicsImageRendererFormat()
            format.scale = Drawn.scale
            return UIGraphicsImageRenderer(size: size, format: format)
                .image { context in host.view.layer.render(in: context.cgContext) }.cgImage
        }
        return Drawn(shown: image(true), hidden: image(false))
    }
#elseif os(macOS)
    import AppKit

    /// The same for views the system draws (a text field), which `ImageRenderer` leaves out.
    @MainActor func drawHosted<Content: View>(
        _ item: LineCentringTests.Case, @ViewBuilder _ view: (_ shown: Bool) -> Content
    ) -> Drawn? {
        func image(_ shown: Bool) -> CGImage? {
            let host = NSHostingView(rootView: staged(item, view(shown)))
            host.frame = CGRect(origin: .zero, size: host.fittingSize)
            let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            guard
                let bitmap = NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(host.frame.width * Drawn.scale),
                    pixelsHigh: Int(host.frame.height * Drawn.scale), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                    isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
            else { return nil }
            bitmap.size = host.frame.size
            host.cacheDisplay(in: host.bounds, to: bitmap)
            return bitmap.cgImage
        }
        return Drawn(shown: image(true), hidden: image(false))
    }
#endif
