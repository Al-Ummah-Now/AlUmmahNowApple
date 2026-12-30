#if os(iOS)
    import Testing
    import UIKit

    @testable import AUNDesign

    struct UIKitLayoutDirectionTests {
        /// The header of an open page turns with the language; an address field keeps its own direction.
        @MainActor @Test func theBarsOfAnOpenPageFollowLanguageChanges() {
            let window = UIWindow()
            let bar = UINavigationBar()
            let button = UIButton()
            let address = UITextField()
            address.semanticContentAttribute = .forceLeftToRight
            window.addSubview(bar)
            bar.addSubview(button)
            window.addSubview(address)
            defer { UIKitLayoutDirection.match(.en, in: [window]) }

            UIKitLayoutDirection.match(.ar, in: [window])
            #expect(bar.semanticContentAttribute == .forceRightToLeft)
            #expect(button.effectiveUserInterfaceLayoutDirection == .rightToLeft)
            #expect(address.semanticContentAttribute == .forceLeftToRight)

            UIKitLayoutDirection.match(.en, in: [window])
            #expect(bar.semanticContentAttribute == .forceLeftToRight)
            #expect(button.effectiveUserInterfaceLayoutDirection == .leftToRight)
        }
    }
#endif
