#if os(iOS)
    import AUNCoreBridge
    import SwiftUI
    import Testing
    import UIKit

    @testable import AUNDesign

    /// The lists of open pages after another language is picked: none may stay in mirror writing.
    @MainActor @Suite(.serialized) struct UIKitListsTests {
        enum Place: CaseIterable { case page, sidebar, behindASheet, behindAPage, behindATab }

        @MainActor @Observable final class Screen {
            var language = AppLanguage.ar
            var covered = false
            var top = 0
        }

        struct Page: View {
            @Bindable var screen: Screen
            let place: Place

            var body: some View {
                Group {
                    switch place {
                    case .page: form
                    case .sidebar:
                        NavigationSplitView {
                            List { rows }
                        } detail: {
                            NavigationStack { form }
                        }
                    case .behindASheet: form.sheet(isPresented: $screen.covered) { form }
                    case .behindAPage:
                        NavigationStack { form.navigationDestination(isPresented: $screen.covered) { form } }
                    case .behindATab:
                        TabView(selection: $screen.top) {
                            form.tag(0).tabItem { Text(verbatim: "1") }
                            form.tag(1).tabItem { Text(verbatim: "2") }
                        }
                    }
                }
                .environment(\.layoutDirection, screen.language.isRTL ? .rightToLeft : .leftToRight)
            }

            private var form: some View { Form { rows } }

            private var rows: some View {
                ForEach(0..<40, id: \.self) { Text(verbatim: screen.language.isRTL ? "سطر \($0)" : "Row \($0)") }
            }
        }

        @Test(arguments: Place.allCases) func anOpenListIsNeverLeftMirrored(_ place: Place) async throws {
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 834, height: 1210))
            // UIKit's wide tab bar on iPad never ends its layout when a list under it is scrolled by code in a window without
            // an app around it, also with nothing of ours on the page.
            window.traitOverrides.horizontalSizeClass = place == .behindATab ? .compact : .regular
            let screen = Screen()
            UIKitLayoutDirection.match(.ar, in: [window])
            window.rootViewController = UIHostingController(rootView: Page(screen: screen, place: place))
            window.isHidden = false
            defer {
                window.isHidden = true
                UIKitLayoutDirection.match(.en, in: [window])
            }
            try await Task.sleep(for: .seconds(1))
            let first = try #require(Self.lists(in: window).last)
            screen.covered = true
            screen.top = 1
            try await Task.sleep(for: .seconds(1))
            let list = try #require(Self.lists(in: window).last)
            switch place {
            case .page, .sidebar: break
            case .behindASheet: #expect(window.rootViewController?.presentedViewController != nil)
            case .behindAPage, .behindATab: #expect(list !== first, "another list is in front")
            }
            list.contentOffset.y = 300
            // The page may still settle under its bar.
            try await Task.sleep(for: .seconds(1))
            let offset = list.contentOffset.y

            for language in [AppLanguage.en, .ar, .en] {
                screen.language = language
                UIKitLayoutDirection.match(language, in: [window])
                UIKitLists.turnSoon { [window] }
                try await Task.sleep(for: .seconds(2))
                #expect(!Self.lists(in: window).isEmpty)
                #expect(Self.mirrored(window) == 0, "\(place) in \(language)")
                #expect(abs(list.contentOffset.y - offset) < 1, "the list stays where it was scrolled to")
            }
            // The page behind comes back, with its rows.
            screen.covered = false
            screen.top = 0
            try await Task.sleep(for: .seconds(2))
            #expect(Self.lists(in: window).contains { $0 === first && !$0.visibleCells.isEmpty })
            #expect(Self.mirrored(window) == 0, "\(place), the page behind")
        }

        private static func lists(in view: UIView) -> [UICollectionView] {
            ((view as? UICollectionView).map { [$0] } ?? []) + view.subviews.flatMap(lists)
        }

        /// How many pictures and texts in the rows are drawn from right to left. Not the lists' scroll bars.
        private static func mirrored(_ window: UIWindow) -> Int {
            func count(_ layer: CALayer) -> Int {
                let start = layer.convert(CGPoint.zero, to: window.layer)
                let end = layer.convert(CGPoint(x: 1, y: 0), to: window.layer)
                let isMirrored = layer.contents != nil && !layer.isHidden && end.x < start.x
                return (isMirrored ? 1 : 0) + (layer.sublayers ?? []).map(count).reduce(0, +)
            }
            return lists(in: window).flatMap(\.visibleCells).map { count($0.layer) }.reduce(0, +)
        }
    }
#endif
