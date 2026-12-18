import UIKit
import XCTest

/// Captures the Diagnostics row from the presented system menu or Accounts form on the CI iPhone.
@MainActor
enum DiagnosticsSnapshot {
    struct Configuration {
        let language: String
        let theme: String
        let enabled: Bool
    }

    static func launch(_ configuration: Configuration) throws -> XCUIApplication {
        let language = configuration.language
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Diagnostics references use the CI iPhone")
        let app = XCUIApplication()
        app.launchArguments = [
            "-AUNUseFixtures", "YES", "-AUNFixtureSignedIn", "YES", "-AUNLanguage", language, "-AUNTheme", configuration.theme,
            "-AUNTelemetryEnabled", configuration.enabled ? "YES" : "NO", "-AUNSiteTheme", "fawanees",
            "-AppleLanguages", "(\(language))", "-AppleLocale", language, "-ApplePersistenceIgnoreState", "YES",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryL",
        ]
        app.launch()
        return app
    }

    static func capture(
        _ control: XCUIElement, app: XCUIApplication, configuration: Configuration, test: XCTestCase,
        referenceVariant: String = "", file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let label = title(configuration.language)
        XCTAssertTrue(control.waitForExistence(timeout: 10), file: file, line: line)
        XCTAssertTrue(control.isHittable, file: file, line: line)
        XCTAssertEqual(control.label, label, file: file, line: line)
        XCTAssertEqual(control.value as? String, configuration.enabled ? "1" : "0", file: file, line: line)

        let section = app.descendants(matching: .any)["\(control.identifier)-section"].firstMatch
        XCTAssertTrue(section.exists, file: file, line: line)
        XCTAssertTrue(app.staticTexts["\(control.identifier)-description"].isHittable, file: file, line: line)
        let name = "diagnostics-\(configuration.language)-\(configuration.theme)\(configuration.enabled ? "-on" : "")"
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        test.add(attachment)

        let actual = try normalized(section.screenshot().image, file: file, line: line)
        let directory = URL(fileURLWithPath: String(describing: file)).deletingLastPathComponent()
            .appendingPathComponent("__Snapshots__/DiagnosticsSnapshotTests", isDirectory: true)
        let reference = directory.appendingPathComponent(name + referenceVariant + ".png")
        let recording = ProcessInfo.processInfo.environment["AUN_RECORD_DIAGNOSTICS"] == "1"
        if recording || !FileManager.default.fileExists(atPath: reference.path) {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try XCTUnwrap(actual.pngData(), file: file, line: line).write(to: reference)
            if !recording { XCTFail("Recorded Diagnostics reference at \(reference.path)", file: file, line: line) }
            return
        }

        let expected = try XCTUnwrap(UIImage(contentsOfFile: reference.path)?.cgImage, file: file, line: line)
        let captured = try XCTUnwrap(actual.cgImage, file: file, line: line)
        guard captured.width == expected.width, captured.height == expected.height else {
            XCTFail("Diagnostics reference has a different canvas size", file: file, line: line)
            return
        }
        let first = try XCTUnwrap(pixels(captured), file: file, line: line)
        let second = try XCTUnwrap(pixels(expected), file: file, line: line)
        if configuration.enabled, configuration.theme == "dark" {
            // A solid white switch can slip through the whole-section difference threshold.
            let amberPixels = stride(from: 0, to: first.count, by: 4).filter { index in
                first[index] == 0xFB && first[index + 1] == 0xC6 && first[index + 2] == 0x61 && first[index + 3] == 0xFF
            }.count
            XCTAssertGreaterThan(amberPixels, 1_000, "\(name) is missing the Fawanees amber switch track", file: file, line: line)
        }
        var visible = 0
        var changed = 0
        for index in stride(from: 0, to: first.count, by: 4) where first[index + 3] != 0 || second[index + 3] != 0 {
            visible += 1
            if (index..<(index + 4)).contains(where: { abs(Int(first[$0]) - Int(second[$0])) > 12 }) {
                changed += 1
            }
        }
        XCTAssertGreaterThan(visible, 0, file: file, line: line)
        let difference = Double(changed) / Double(visible)
        XCTAssertLessThanOrEqual(difference, 0.05, "\(name) changed by \(difference * 100)%", file: file, line: line)
    }

    /// Keeps UIKit's fractional accessibility bounds from changing the reference dimensions.
    private static func normalized(_ image: UIImage, file: StaticString, line: UInt) throws -> UIImage {
        let image = try XCTUnwrap(image.cgImage, file: file, line: line)
        let canvas = CGSize(width: 1206, height: 680)
        XCTAssertLessThanOrEqual(image.width, Int(canvas.width), file: file, line: line)
        XCTAssertLessThanOrEqual(image.height, Int(canvas.height), file: file, line: line)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let x = (Int(canvas.width) - image.width) / 2
        return UIGraphicsImageRenderer(size: canvas, format: format).image { _ in
            UIImage(cgImage: image).draw(at: CGPoint(x: x, y: 0))
        }
    }

    private static func pixels(_ image: CGImage) -> [UInt8]? {
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer in
            guard
                let context = CGContext(
                    data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                    bytesPerRow: image.width * 4, space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                )
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        return drawn ? bytes : nil
    }

    private static func title(_ language: String) -> String {
        language == "ar" ? "التشخيص وتقارير الأعطال" : "Diagnostics & crash reports"
    }

    static func control(_ app: XCUIApplication, identifier: String) -> XCUIElement {
        app.switches[identifier].firstMatch
    }
}
