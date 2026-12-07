import AUNCoreBridge
import AUNDesign
import Testing

@testable import AUNStudio

@Suite struct StudioNavigationHistoryTests {
    private enum Screen: Equatable, Sendable {
        case home, content, upload, analytics, deleted, editor
    }

    @Test func startsAtInitialWithEmptyStacks() {
        var history = StudioNavigationHistory<Screen>(.home)
        #expect(history.current == .home)
        #expect(history.count == 1)
        #expect(history.capacity == 50)
        #expect(!history.canGoBack)
        #expect(!history.canGoForward)
        #expect(history.goBack() == nil)
        #expect(history.goForward() == nil)
        #expect(history.current == .home)
    }

    @Test func deduplicatesConsecutiveVisitsWithoutClearingForwardStack() {
        var history = StudioNavigationHistory<Screen>(.home)
        history.visit(.home)
        #expect(history.count == 1)
        #expect(!history.canGoBack)

        history.visit(.content)
        history.visit(.content)
        history.visit(.analytics)
        #expect(history.count == 3)
        #expect(history.current == .analytics)

        #expect(history.goBack() == .content)
        #expect(history.canGoForward)

        // Revisiting the already-active screen is a no-op and preserves forward history.
        history.visit(.content)
        #expect(history.current == .content)
        #expect(history.canGoForward)
        #expect(history.goForward() == .analytics)
    }

    @Test func navigatesBackAndForwardAcrossSteps() {
        var history = StudioNavigationHistory<Screen>(.home)
        history.visit(.content)
        history.visit(.upload)
        history.visit(.editor)

        #expect(history.canGoBack)
        #expect(!history.canGoForward)

        #expect(history.goBack() == .upload)
        #expect(history.goBack() == .content)
        #expect(history.goBack() == .home)
        #expect(!history.canGoBack)
        #expect(history.goBack() == nil)

        #expect(history.canGoForward)
        #expect(history.goForward() == .content)
        #expect(history.goForward() == .upload)
        #expect(history.goForward() == .editor)
        #expect(!history.canGoForward)
        #expect(history.goForward() == nil)
    }

    @Test func newVisitTruncatesForwardStack() {
        var history = StudioNavigationHistory<Screen>(.home)
        history.visit(.content)
        history.visit(.upload)
        history.visit(.analytics)

        #expect(history.goBack() == .upload)
        #expect(history.goBack() == .content)
        #expect(history.canGoForward)

        history.visit(.editor)
        #expect(history.current == .editor)
        #expect(!history.canGoForward)
        #expect(history.goForward() == nil)
        #expect(history.goBack() == .content)
        #expect(history.goBack() == .home)
        #expect(history.goBack() == nil)
    }

    @Test func skipsHiddenSectionsBackAndForward() {
        var history = StudioNavigationHistory<Screen>(.home)
        history.visit(.analytics)
        history.visit(.upload)
        history.visit(.editor)

        let visible: Set<Screen> = [.home, .editor]
        #expect(history.canGoBack(isVisible: visible.contains))
        #expect(history.goBack(isVisible: visible.contains) == .home)
        #expect(!history.canGoBack(isVisible: visible.contains))
        #expect(history.goBack(isVisible: visible.contains) == nil)

        #expect(history.canGoForward(isVisible: visible.contains))
        #expect(history.goForward(isVisible: visible.contains) == .editor)
        #expect(!history.canGoForward(isVisible: visible.contains))
        #expect(history.goForward(isVisible: visible.contains) == nil)
    }

    @Test func returnsNilWhenAllEntriesInDirectionAreHidden() {
        var history = StudioNavigationHistory<Screen>(.analytics)
        history.visit(.upload)
        history.visit(.content)

        let onlyContent: Set<Screen> = [.content]
        #expect(history.canGoBack)
        #expect(!history.canGoBack(isVisible: onlyContent.contains))
        #expect(history.goBack(isVisible: onlyContent.contains) == nil)
        #expect(history.current == .content)

        // When a hidden section becomes visible again, it is reachable again.
        let withAnalytics: Set<Screen> = [.content, .analytics]
        #expect(history.canGoBack(isVisible: withAnalytics.contains))
        #expect(history.goBack(isVisible: withAnalytics.contains) == .analytics)
    }

    @Test func skipsHiddenInterveningSectionThatWouldLandOnCurrentScreen() {
        var history = StudioNavigationHistory<Screen>(.home)
        history.visit(.analytics)
        history.visit(.home)

        // With analytics hidden, going back from home must not produce a no-op back to home.
        let withoutAnalytics: Set<Screen> = [.home]
        #expect(!history.canGoBack(isVisible: withoutAnalytics.contains))
        #expect(history.goBack(isVisible: withoutAnalytics.contains) == nil)

        // When an earlier distinct visible screen exists before the duplicate, jump past both.
        var deeper = StudioNavigationHistory<Screen>(.content)
        deeper.visit(.home)
        deeper.visit(.analytics)
        deeper.visit(.home)
        let visible: Set<Screen> = [.content, .home]
        #expect(deeper.canGoBack(isVisible: visible.contains))
        #expect(deeper.goBack(isVisible: visible.contains) == .content)
        #expect(deeper.goForward(isVisible: visible.contains) == .home)
        #expect(!deeper.canGoForward(isVisible: visible.contains))
    }

    @Test func replaceCurrentCollapsesAdjacentDuplicates() {
        var initial = StudioNavigationHistory<Screen>(.home)
        initial.replaceCurrent(.content)
        #expect(initial.current == .content)
        #expect(initial.count == 1)
        #expect(!initial.canGoBack)

        var collapseBack = StudioNavigationHistory<Screen>(.home)
        collapseBack.visit(.analytics)
        collapseBack.replaceCurrent(.home)
        #expect(collapseBack.current == .home)
        #expect(collapseBack.count == 1)
        #expect(!collapseBack.canGoBack)

        var collapseBoth = StudioNavigationHistory<Screen>(.home)
        collapseBoth.visit(.analytics)
        collapseBoth.visit(.home)
        #expect(collapseBoth.goBack() == .analytics)
        collapseBoth.replaceCurrent(.home)
        #expect(collapseBoth.current == .home)
        #expect(collapseBoth.count == 1)
        #expect(!collapseBoth.canGoBack)
        #expect(!collapseBoth.canGoForward)

        var preserveForward = StudioNavigationHistory<Screen>(.home)
        preserveForward.visit(.analytics)
        preserveForward.visit(.upload)
        #expect(preserveForward.goBack() == .analytics)
        preserveForward.replaceCurrent(.home)
        #expect(preserveForward.current == .home)
        #expect(!preserveForward.canGoBack)
        #expect(preserveForward.canGoForward)
        #expect(preserveForward.goForward() == .upload)
    }

    @Test func resetDropsBackAndForwardHistory() {
        var history = StudioNavigationHistory<Screen>(.home)
        history.visit(.content)
        history.visit(.upload)
        #expect(history.goBack() == .content)

        history.reset(.editor)
        #expect(history.current == .editor)
        #expect(history.count == 1)
        #expect(!history.canGoBack)
        #expect(!history.canGoForward)
    }

    @Test func capsHistoryAtConfiguredCapacity() {
        var history = StudioNavigationHistory<Int>(0, capacity: 3)
        for step in 1...5 {
            history.visit(step)
        }
        #expect(history.count == 3)
        #expect(history.current == 5)
        #expect(history.goBack() == 4)
        #expect(history.goBack() == 3)
        #expect(history.goBack() == nil)

        var defaultCapped = StudioNavigationHistory<Int>(0)
        for step in 1...80 {
            defaultCapped.visit(step)
        }
        #expect(defaultCapped.count == 50)
        #expect(defaultCapped.current == 80)
        var backCount = 0
        while defaultCapped.goBack() != nil {
            backCount += 1
        }
        #expect(backCount == 49)
        #expect(defaultCapped.current == 31)

        var minimumCap = StudioNavigationHistory<Int>(0, capacity: 0)
        #expect(minimumCap.capacity == 1)
        minimumCap.visit(1)
        #expect(minimumCap.count == 1)
        #expect(minimumCap.current == 1)
        #expect(!minimumCap.canGoBack)
    }

    @Test func navigationStringsExistInEnglishAndArabic() {
        for language in [AppLanguage.en, .ar] {
            let l10n = L10n(language)
            for key in ["studio.nav.back", "studio.nav.back.help", "studio.nav.forward", "studio.nav.forward.help"] {
                let value = l10n(key)
                #expect(!value.isEmpty)
                #expect(!value.hasPrefix("⟦"), "Missing \(language) localization for \(key)")
            }
        }
    }
}
