#if os(iOS)
    import AUNDesign
    import SwiftUI
    import Testing
    import UIKit

    @testable import AUNCoreBridge
    @testable import AUNStudio

    /// The box grows with its text. While all of it has room, it shows from its first line.
    @MainActor @Suite(.serialized) struct TagBoxFirstLineTests {
        private let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        private static let tooLong = "This is far too long for a single tag and so it stays in the box"

        /// The text view of a tag field in a form, with tags before it.
        private func box(_ language: AppLanguage) async throws -> UITextView {
            let model = TagFieldModel(tags: ["fiqh", "Prayer", "Zakat"])
            let form = Form { TagField(model: model, label: "Tags", identifier: "tags") }
                .environment(\.l10n, L10n(language))
                .environment(\.layoutDirection, language.isRTL ? .rightToLeft : .leftToRight)
            window.rootViewController = UIHostingController(rootView: form)
            window.isHidden = false
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(300))
            return try #require(textView(in: window))
        }

        private func textView(in view: UIView) -> UITextView? {
            if let found = view as? UITextView { return found }
            for part in view.subviews { if let found = textView(in: part) { return found } }
            return nil
        }

        private func type(_ text: String, in box: UITextView) async throws {
            for letter in text {
                box.insertText(String(letter))
                try await Task.sleep(for: .milliseconds(10))
            }
            try await Task.sleep(for: .milliseconds(500))
        }

        @Test(arguments: [AppLanguage.en, .ar]) func aGrownBoxShowsItsFirstLine(_ language: AppLanguage) async throws {
            let box = try await box(language)
            let line = box.bounds.height
            try await type(Self.tooLong, in: box)
            #expect(box.text == Self.tooLong)
            #expect(box.bounds.height > line * 1.5, "it has grown: \(box.bounds.height), one line \(line)")
            #expect(box.contentOffset.y == -box.adjustedContentInset.top)

            // Where the scrolling to the caret, begun at one line, left the text in the grown box.
            box.setContentOffset(CGPoint(x: 0, y: line / 2), animated: false)
            try await Task.sleep(for: .milliseconds(300))
            #expect(box.contentOffset.y == -box.adjustedContentInset.top)
        }

        /// With more lines than it shows, it still scrolls.
        @Test func aFullBoxScrolls() async throws {
            let box = try await box(.en)
            try await type(Array(repeating: Self.tooLong, count: 5).joined(separator: " "), in: box)
            #expect(box.contentSize.height > box.bounds.height + 1)
            box.setContentOffset(CGPoint(x: 0, y: 10), animated: false)
            try await Task.sleep(for: .milliseconds(300))
            #expect(box.contentOffset.y == 10)
        }
    }
#endif
