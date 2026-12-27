import XCTest

#if os(macOS)
    import AppKit
    import CoreGraphics
#endif

/// App Store screenshots from the UI tests (`make screenshots`, scripts/screenshots.sh). They run only when the script
/// sets `AUN_SCREENSHOTS=1`, on fixture data (`-AUNUseFixtures YES`): never a QA or production account.
/// Each one is a kept attachment named `store_<language>_<theme>_<NN>_<name>`, which the script files into the fastlane
/// `deliver` layout.
enum StoreScreenshot {
    private static var environment: [String: String] { ProcessInfo.processInfo.environment }

    static var enabled: Bool { environment["AUN_SCREENSHOTS"] == "1" }

    /// `AUN_REVIEW_SHOTS=1` adds review-only frames of the lower part of long screens (not for the store listing).
    static var reviewShots: Bool { environment["AUN_REVIEW_SHOTS"] == "1" }

    /// `AUN_SCREENSHOT_LANGUAGES` (default `en,ar`).
    static var languages: [String] { list("AUN_SCREENSHOT_LANGUAGES", default: ["en", "ar"]) }

    /// `AUN_SCREENSHOT_THEMES` (default `dark`).
    static var themes: [String] { list("AUN_SCREENSHOT_THEMES", default: ["dark"]) }

    private static func list(_ key: String, default value: [String]) -> [String] {
        let items = (environment[key] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        return items.filter { !$0.isEmpty }.isEmpty ? value : items.filter { !$0.isEmpty }
    }

    /// Launches the app on fixtures in a language and theme.
    @MainActor
    static func launch(_ language: String, _ theme: String, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["TZ"] = "UTC"
        app.launchArguments =
            [
                "-AUNUseFixtures", "YES", "-AUNFixturePlayable", "YES", "-AUNLanguage", language, "-AUNTheme", theme,
                "-ApplePersistenceIgnoreState", "YES", "-AUNHideScrollIndicators", "YES",
                // The system's own text for this app (Mac window and menu names from InfoPlist.strings) in the same
                // language; scripts/screenshots.sh also switches the simulator's language for the status bar.
                "-AppleLanguages", "(\(language))",
                "-AppleLocale", language == "ar" ? "ar_SA@calendar=gregorian;numbers=arab" : "en_US",
            ] + extra
        app.launch()
        return app
    }

    #if os(macOS)
        /// The Mac viewer's window height at which Home ends below the first Trending row, never through a card.
        static let viewerHomeHeight: CGFloat = 634

        /// The height that holds the hero and both Trending rows whole (cards to 872, the next heading at about 897).
        static let viewerTrendingHeight: CGFloat = 882

        /// The watch window's height that ends between the second and third Up next cards.
        static let viewerWatchHeight: CGFloat = 922

        /// Whether the front window opened at `height` points (`-AUNWindowHeight`): a window that reopened at another
        /// height would move every frame edge.
        @MainActor
        static func frontWindow(_ app: XCUIApplication, isTall height: CGFloat) -> Bool {
            abs(app.windows.firstMatch.frame.height - height) < 1
        }
    #endif

    #if os(iOS)
        /// Home scrolled so that the last title drawn on a card's art is whole above the bottom edge: the second
        /// Trending card's above the iPhone's floating tab bar, the third row's on iPad.
        static var viewerHomeScroll: [String] {
            ["-AUNScrollTo", UIDevice.current.userInterfaceIdiom == .pad ? "home-hero+38" : "home-hero+204"]
        }
    #endif

    /// The first card of the Trending rail, whichever fixture video leads it.
    @MainActor
    static func firstTrendingCard(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "video-card-trending-")).firstMatch
    }

    /// Which screenshot: language, theme, position in the store listing and screen name.
    struct Shot {
        let language: String
        let theme: String
        let index: Int
        let name: String
    }

    /// Saves the screen (the app's front window on the Mac) as a kept attachment. Without `checksEdges` the frame is about
    /// one part of the screen, and the page may run past its edges.
    @MainActor
    static func capture(
        _ app: XCUIApplication, _ test: XCTestCase, _ shot: Shot, windowWithMenu: Bool = false,
        edgeAttempts: Int = 3, adjustEdges: ((Int, FrameEdges.Reading) -> Void)? = nil, wholeScreen: Bool = false,
        checksEdges: Bool = true
    ) {
        let name = "\(shot.language)_\(shot.theme)_\(String(format: "%02d", shot.index))_\(shot.name)"
        let attachment: XCTAttachment
        let edges: FrameEdges.Reading
        #if os(macOS)
            if windowWithMenu {
                pause(0.5)
                guard let png = menuWindowScreenshot(app) else {
                    XCTFail("The open menu could not be captured with the full Mac window")
                    return
                }
                attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
                edges = FrameEdges.read(app)
            } else {
                let checked =
                    checksEdges
                    ? edgeCheckedScreenshot(app, edgeAttempts, adjustEdges, wholeScreen: wholeScreen)
                    : (screenshot: settledScreenshot(app, wholeScreen: wholeScreen), edges: FrameEdges.Reading())
                attachment = XCTAttachment(screenshot: checked.screenshot)
                edges = checked.edges
            }
        #else
            let checked =
                checksEdges
                ? edgeCheckedScreenshot(app, edgeAttempts, adjustEdges, wholeScreen: wholeScreen)
                : (screenshot: settledScreenshot(app, wholeScreen: wholeScreen), edges: FrameEdges.Reading())
            attachment = XCTAttachment(screenshot: checked.screenshot)
            edges = checked.edges
        #endif
        attachment.name = "store_\(name)"
        attachment.lifetime = .keepAlways
        test.add(attachment)
        // Text cut by an edge: kept as its own attachment, which scripts/file-screenshots.py reports and fails the run
        // on once every frame is filed (a failing test here would lose the frames: the script retries, then stops).
        if !edges.cuts.isEmpty || reviewShots {
            let report = XCTAttachment(string: (edges.cuts.map { "CUT \($0)" } + edges.layout).joined(separator: "\n"))
            report.name = "\(edges.cuts.isEmpty ? "layout" : "fold")_\(name)"
            report.lifetime = .keepAlways
            test.add(report)
        }
    }

    /// The screen once two frames half a second apart are identical. Images and fonts settle after the first frame, the
    /// tab bar's selection lens finishes its spring and a Mac card redraws around a table that opened, each at its own
    /// pace on a loaded runner: a fixed wait caught the lens still raised in some frames. At most about 15 s.
    @MainActor
    private static func settledScreenshot(_ app: XCUIApplication, wholeScreen: Bool = false) -> XCUIScreenshot {
        pause(1.5)
        var last = screenshot(app, wholeScreen: wholeScreen)
        for _ in 0..<20 {
            pause(0.5)
            let next = screenshot(app, wholeScreen: wholeScreen)
            if next.pngRepresentation == last.pngRepresentation { return next }
            last = next
        }
        return last
    }

    @MainActor
    /// `wholeScreen` on the Mac: a menu that opens past the window's edge, which the window's own picture cuts off.
    private static func screenshot(_ app: XCUIApplication, wholeScreen: Bool = false) -> XCUIScreenshot {
        #if os(macOS)
            return wholeScreen ? XCUIScreen.main.screenshot() : app.windows.firstMatch.screenshot()
        #else
            return XCUIScreen.main.screenshot()
        #endif
    }

    /// The settled screen and its edge reading, after `adjustEdges` has had up to `attempts` tries to clear content cut by an edge.
    @MainActor
    private static func edgeCheckedScreenshot(
        _ app: XCUIApplication, _ attempts: Int, _ adjustEdges: ((Int, FrameEdges.Reading) -> Void)?,
        wholeScreen: Bool = false
    ) -> (screenshot: XCUIScreenshot, edges: FrameEdges.Reading) {
        var screenshot = settledScreenshot(app, wholeScreen: wholeScreen)
        var edges = FrameEdges.read(app)
        guard let adjustEdges else { return (screenshot, edges) }
        for attempt in 0..<attempts where !edges.cuts.isEmpty {
            adjustEdges(attempt, edges)
            screenshot = settledScreenshot(app, wholeScreen: wholeScreen)
            edges = FrameEdges.read(app)
        }
        return (screenshot, edges)
    }

    #if os(macOS)
        /// Native menus float outside the app window's screenshot. Keep their visible bounds and the entire
        /// app window while leaving the rest of the desktop transparent.
        @MainActor
        private static func menuWindowScreenshot(_ app: XCUIApplication) -> Data? {
            let window = app.windows.firstMatch.frame
            let desktop = CGDisplayBounds(CGMainDisplayID())
            let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
            func bounds(_ info: [String: Any]) -> CGRect {
                guard let dictionary = info[kCGWindowBounds as String] as? [String: Any] else { return .zero }
                return CGRect(dictionaryRepresentation: dictionary as CFDictionary) ?? .zero
            }
            guard let base = windows.firstIndex(where: { bounds($0) == window }),
                let owner = windows[base][kCGWindowOwnerPID as String] as? Int
            else { return nil }
            let menus = windows[..<base].filter {
                $0[kCGWindowOwnerPID as String] as? Int == owner
                    && ($0[kCGWindowLayer as String] as? Int ?? 0) > 0
                    && bounds($0).width > 20 && bounds($0).height > 20
            }.map(bounds)
            guard !menus.isEmpty else { return nil }
            let visibleMenus = menus.map { $0.intersection(desktop) }.filter { !$0.isEmpty }
            let frame = visibleMenus.reduce(window) { $0.union($1) }
            let screen = XCUIScreen.main.screenshot().image
            var screenBounds = CGRect(origin: .zero, size: screen.size)
            guard let pixels = screen.cgImage(forProposedRect: &screenBounds, context: nil, hints: nil) else { return nil }
            let scale = CGFloat(pixels.width) / desktop.width
            guard
                let context = CGContext(
                    data: nil, width: Int(frame.width * scale), height: Int(frame.height * scale),
                    bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                )
            else { return nil }
            var windowBounds = CGRect(origin: .zero, size: window.size)
            let windowImage = app.windows.firstMatch.screenshot().image
            guard let windowPixels = windowImage.cgImage(forProposedRect: &windowBounds, context: nil, hints: nil) else {
                return nil
            }
            context.draw(
                windowPixels,
                in: CGRect(
                    x: (window.minX - frame.minX) * scale, y: (frame.maxY - window.maxY) * scale,
                    width: window.width * scale, height: window.height * scale))
            for rect in visibleMenus {
                let source = CGRect(
                    x: (rect.minX - desktop.minX) * scale, y: (rect.minY - desktop.minY) * scale,
                    width: rect.width * scale, height: rect.height * scale)
                guard let piece = pixels.cropping(to: source) else { continue }
                context.draw(
                    piece,
                    in: CGRect(
                        x: (rect.minX - frame.minX) * scale, y: (frame.maxY - rect.maxY) * scale,
                        width: source.width, height: source.height))
            }
            return context.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
        }
    #endif

    /// XCTest's own waiter: spinning the run loop by hand stalled XCUITest on CI (the app "failed to terminate"). CI's
    /// held clock only ever steps back, so a pause can run long, never short.
    private static func pause(_ seconds: TimeInterval) {
        _ = XCTWaiter().wait(for: [XCTestExpectation(description: "settle")], timeout: seconds)
    }
}
