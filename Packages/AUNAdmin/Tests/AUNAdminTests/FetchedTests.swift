import AUNCoreBridge
import AUNDesign
import Foundation
import Testing

@testable import AUNAdmin

/// What a page shows while it reads, when that fails, and when the answer comes late.
@MainActor
struct FetchedTests {
    @Test func theLastGoodAnswerStaysWhenReadingFails() async {
        let source = Fetched<Int>()
        #expect(source.isOlder(than: 60))
        await source.load { 1 }
        #expect((source.value, source.failure, source.isLoading) == (1, nil, false))
        #expect(!source.isOlder(than: 60))
        await source.load { throw CoreError.offline }
        #expect((source.value, source.failure, source.isLoading) == (1, .offline, false))
        await source.load { 2 }
        #expect((source.value, source.failure) == (2, nil))
    }

    @Test func whatAPersonMayNoLongerSeeGoesAway() async {
        for (error, failure) in [
            (CoreError.forbidden, AdminFailure.forbidden), (CoreError.signInRequired, .signedOut),
        ] {
            let source = Fetched<Int>()
            var told: [AdminFailure] = []
            source.onFailure = { told.append($0) }
            await source.load { 1 }
            await source.load { throw error }
            #expect(source.value == nil)
            #expect(told == [failure])
        }
    }

    @Test func anAnswerToAnEarlierQuestionIsDropped() async {
        let source = Fetched<Int>()
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        let (started, start) = AsyncStream.makeStream(of: Void.self)
        let slow = Task {
            await source.load {
                start.yield()
                for await _ in gate { break }
                return 1
            }
        }
        for await _ in started { break }
        await source.load { 2 }
        open.yield()
        await slow.value
        #expect(source.value == 2)
    }

    @Test func leavingThePageIsNotAFailure() async {
        let source = Fetched<Int>()
        await source.load { throw CancellationError() }
        await source.load { throw URLError(.cancelled) }
        #expect((source.failure, source.isLoading) == (nil, false))
    }

    @Test func everyFailureHasItsWords() {
        for language in AppLanguage.allCases {
            let l10n = L10n(language)
            for name in ["offline", "forbidden", "failed", "unavailable"] {
                for key in ["admin.state.\(name)", "admin.state.\(name).message"] { #expect(!l10n(key).contains("⟦"), "\(key)") }
            }
        }
        #expect(AdminFailure(CoreError.http(status: 500)) == .server)
        #expect(AdminFailure(CoreError.decoding) == .server)
        #expect(AdminFailure(CoreError.featureOff) == .off)
    }

    /// A part of the site that is switched off says so, over no old numbers.
    @Test func whatIsSwitchedOffGoesAway() async {
        let source = Fetched<Int>()
        await source.load { 1 }
        await source.load { throw CoreError.featureOff }
        #expect((source.value, source.failure) == (nil, .off))
        for language in AppLanguage.allCases { #expect(L10n(language).found("admin.state.off.message") != nil) }
    }

    private func services(_ figures: SampleAdminFigures) -> AdminServices {
        let review = FixtureReviewService(role: .admin)
        return AdminServices(
            accounts: FixtureAccountService(), review: review, push: review, figures: figures,
            decisions: SampleAdminDecisions(), checks: SampleAdminChecks())
    }

    @Test func anotherKindOfFiguresNeverShowsTheOldOnes() async {
        let model = BoardModel(
            services: services(SampleAdminFigures()), language: .en, profile: nil, toasts: ToastCenter())
        await model.loadFigures()
        #expect(model.figures.value != nil)
        model.figure = model.figure == .users ? .visits : .users
        #expect(model.figures.value == nil)
    }

    /// An answer to another question is not shown under this one.
    @Test func theOldAnswerGoesWhenItIsAboutSomethingElse() async {
        let source = Fetched<Int>()
        await source.load { 1 }
        await source.load { throw CoreError.offline }
        #expect((source.value, source.failure) == (1, .offline))
        await source.load(keepsOld: false) { throw CoreError.offline }
        #expect((source.value, source.failure) == (nil, .offline))
    }

    /// The page waits for its figures, and says why there are none.
    @Test func theFirstPageHasNoCardsWithoutFigures() async {
        let model = BoardModel(
            services: services(SampleAdminFigures(failure: .offline)), language: .en, profile: nil, toasts: ToastCenter())
        await model.loadOverview()
        #expect(model.overviewCards.isEmpty)
        #expect(model.waiting.isEmpty)
        #expect(model.overview.failure == .offline)
    }
}
