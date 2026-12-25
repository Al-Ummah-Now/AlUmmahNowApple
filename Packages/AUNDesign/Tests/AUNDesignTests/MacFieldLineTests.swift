#if os(macOS)
    import AppKit
    import SwiftUI
    import Testing

    @testable import AUNDesign

    /// SwiftUI sometimes gives a Mac field another font's line height. These tests make it do so.
    @MainActor @Suite(.serialized) struct MacFieldLineTests {
        /// Far too short, and far too tall.
        @Test(arguments: LineCentringTests.Case.all, [10.0, 60])
        func aWrongLineHeightMovesNoText(_ item: LineCentringTests.Case, _ wrong: Double) throws {
            guard #available(macOS 26.0, *) else { return }
            func field(_ text: String, _ prompt: String) -> some View {
                TextField(text: .constant(text), prompt: Text(verbatim: prompt).foregroundStyle(.white)) { EmptyView() }
                    .textFieldStyle(.plain).fanousFieldFont(.body).frame(width: 200)
            }
            // Two fields, so each has to find its own.
            func form(_ text: String, _ prompt: String) -> some View {
                VStack(spacing: 0) {
                    field(" ", " ").padding(.vertical, 8)
                    field(text, prompt).padding(.vertical, 8)
                }
            }
            let right = try #require(drawHosted(item) { shown in form(shown ? item.word : " ", " ") })
            try withLineHeight(wrong) {
                let typed = try #require(drawHosted(item) { shown in form(shown ? item.word : " ", " ") })
                let prompt = try #require(drawHosted(item) { shown in form("", shown ? item.word : " ") })
                #expect(typed.height == right.height, "typed: \(typed), \(right)")
                #expect(abs(typed.middle - typed.height * 3 / 4) <= 1.5, "typed: \(typed), \(right)")
                #expect(abs(prompt.middle - prompt.height * 3 / 4) <= 1.5, "placeholder: \(prompt), \(right)")
            }
        }

        /// Runs `body` while AppKit gives this line height for every font it is asked about.
        private func withLineHeight(_ height: Double, _ body: () throws -> Void) throws {
            let selector = #selector(NSLayoutManager.defaultLineHeight(for:))
            let method = try #require(class_getInstanceMethod(NSLayoutManager.self, selector))
            let fake: @convention(block) (NSLayoutManager, NSFont) -> CGFloat = { _, _ in height }
            let original = method_setImplementation(method, imp_implementationWithBlock(fake))
            defer { method_setImplementation(method, original) }
            try body()
        }
    }
#endif
