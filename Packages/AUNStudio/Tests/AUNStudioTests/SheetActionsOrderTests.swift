#if os(iOS)
    import AUNCoreBridge
    import AUNDesign
    import SwiftUI
    import Testing
    import UIKit

    @testable import AUNStudio

    /// VoiceOver reads a sheet's page first, then Cancel, and the action last: in the order the hosted sheet hands it its
    /// elements, which a UI test's own list of elements does not follow.
    @MainActor @Suite(.serialized) struct SheetActionsOrderTests {
        private let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))

        init() { Self.startAccessibility() }

        /// SwiftUI makes its elements only while something reads the screen; this is what a UI test switches on, too.
        private static func startAccessibility() {
            guard let library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW),
                let symbol = dlsym(library, "_AXSSetAutomationEnabled")
            else { return }
            unsafeBitCast(symbol, to: (@convention(c) (Int32) -> Void).self)(1)
        }

        private func labels(_ page: some View) async throws -> [String] {
            window.rootViewController = UIHostingController(rootView: page)
            window.isHidden = false
            window.layoutIfNeeded()
            try await Task.sleep(for: .seconds(1))
            return ScreenReaderOrder.elements(in: window).compactMap(\.accessibilityLabel)
        }

        @Test(arguments: [AppLanguage.en, .ar]) func theActionIsReadLast(_ language: AppLanguage) async throws {
            let l10n = L10n(language)
            let page = NavigationStack {
                Form {
                    Text(verbatim: "First on the page")
                    Button(String("Last on the page")) {}
                }
                .navigationTitle(Text(verbatim: "Title"))
                .sheetActions(cancelIdentifier: "cancel") { Button(l10n("studio.edit.save")) {} }
            }
            .environment(\.l10n, l10n)
            .environment(\.layoutDirection, language.isRTL ? .rightToLeft : .leftToRight)
            let read = try await labels(page)
            let first = try #require(read.firstIndex(of: "First on the page"), "\(read)")
            let last = try #require(read.firstIndex(of: "Last on the page"), "\(read)")
            #expect(first < last)
            #expect(last < read.count - 2)
            #expect(Array(read.suffix(2)) == [l10n("common.cancel"), l10n("studio.edit.save")], "\(read)")
        }

        /// Cancel asks before it throws away what was typed. With nothing typed, or while it is being sent, it asks nothing.
        /// The page is the window's own: without an app around the tests a sheet shows no content. That a pull does not close
        /// a form with something in it, and that Cancel closes one, is in `ViewerDraftQuestionTests`.
        @Test(arguments: [(AppLanguage.en, true, false), (.ar, true, false), (.en, false, false), (.en, true, true)])
        func cancelAsksOnlyBeforeADraftIsLost(_ language: AppLanguage, _ hasDraft: Bool, _ isSending: Bool) async throws {
            let l10n = L10n(language)
            let page = NavigationStack {
                Form { Text(verbatim: "A form") }
                    .sheetActions(cancelIdentifier: "cancel", hasDraft: hasDraft, isSending: isSending) {
                        Button(String("Save")) {}
                    }
            }
            .environment(\.l10n, l10n)
            _ = try await labels(page)
            let cancel = ScreenReaderOrder.elements(in: window).first { $0.accessibilityLabel == l10n("common.cancel") }
            #expect(try #require(cancel).accessibilityActivate())
            let host = try #require(window.rootViewController)
            func question() -> UIAlertController? { host.presentedViewController as? UIAlertController }
            guard hasDraft, !isSending else {
                try await Task.sleep(for: .seconds(1))
                #expect(host.presentedViewController == nil)
                return
            }
            for _ in 0..<50 where question() == nil { try await Task.sleep(for: .milliseconds(100)) }
            let asked = try #require(question())
            #expect(asked.title == l10n("common.discard.title"))
            #expect(asked.message == l10n("common.discard.body"))
            #expect(Set(asked.actions.map(\.title)) == [l10n("common.discard.keep"), l10n("common.discard")])
            #expect(asked.actions.first { $0.style == .cancel }?.title == l10n("common.discard.keep"))
            host.dismiss(animated: false)
        }
    }

    /// What a screen reader goes through, in its order: an element, else a container's own list, else the parts of a view.
    @MainActor enum ScreenReaderOrder {
        static func elements(in object: NSObject) -> [NSObject] {
            if object.isAccessibilityElement { return [object] }
            if object.accessibilityElementsHidden { return [] }
            if let listed = object.accessibilityElements as? [NSObject], !listed.isEmpty {
                return listed.flatMap(elements)
            }
            guard let view = object as? UIView, !view.isHidden, view.alpha > 0 else { return [] }
            return view.subviews.flatMap(elements)
        }
    }
#endif
