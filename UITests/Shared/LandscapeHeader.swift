#if os(iOS)
    import XCTest

    /// The site header with the device on its side (#283).
    @MainActor
    enum LandscapeHeader {
        /// Turns the device, keeps a picture and checks that the header's gold line reaches both edges of the screen, where
        /// an iPhone's safe area is inset.
        static func check(_ app: XCUIApplication, _ test: XCTestCase, name: String) throws {
            XCUIDevice.shared.orientation = .landscapeLeft
            defer { XCUIDevice.shared.orientation = .portrait }
            XCTAssertTrue(
                XCTWaiter().wait(
                    for: [
                        XCTNSPredicateExpectation(
                            predicate: NSPredicate { _, _ in app.frame.width > app.frame.height }, object: nil)
                    ], timeout: 10) == .completed)
            RunLoop.current.run(until: Date().addingTimeInterval(2))

            let shot = XCUIScreen.main.screenshot()
            let picture = XCTAttachment(screenshot: shot)
            picture.name = "landscape-header-\(name)"
            picture.lifetime = .keepAlways
            test.add(picture)

            // An iPad has no inset at its sides, and its sidebar has a header of its own: the picture is enough there.
            guard UIDevice.current.userInterfaceIdiom == .phone else { return }

            // Drawn upright: the screenshot keeps its pixels in portrait and only notes how it is turned.
            let upright = try XCTUnwrap(UIImage(data: shot.pngRepresentation))
            let format = UIGraphicsImageRendererFormat()
            format.scale = upright.scale
            let image = try XCTUnwrap(
                UIGraphicsImageRenderer(size: upright.size, format: format).image { _ in upright.draw(at: .zero) }.cgImage)
            XCTAssertGreaterThan(image.width, image.height)
            var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
            let context = try XCTUnwrap(
                CGContext(
                    data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8,
                    bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            /// How gold a pixel is: red over blue. Dark blue is under 0, cream about 14.
            func gold(_ x: Int, _ y: Int) -> Int {
                Int(pixels[(y * image.width + x) * 4]) - Int(pixels[(y * image.width + x) * 4 + 2])
            }
            // The first gold from the top, a third in: clear of the title and the buttons.
            let third = image.width / 3
            let line = try XCTUnwrap(
                (0..<image.height / 3).first { gold(third, $0) > 40 }, "\(name): no gold line under the header")
            let inside = gold(third, line)
            for x in [6, image.width - 7] {
                XCTAssertGreaterThan(gold(x, line), inside / 2, "\(name): the line stops before x \(x), row \(line)")
            }
        }
    }
#endif
