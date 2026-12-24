import AUNCoreBridge
import AUNDesign
import Foundation
import Testing

@testable import AUNStudio

/// Dashboard tiles open the videos they count, and a failed video says why and what to do next.
@MainActor
@Suite(.timeLimit(.minutes(2)))
struct DashboardLinksTests {
    private let channel = "fixture-channel"

    private func settle(_ model: ContentModel) async throws {
        try await Task.sleep(for: .milliseconds(50))
        for _ in 0..<200 where model.state != .loaded && model.state != .failed { try await Task.sleep(for: .milliseconds(10)) }
    }

    private func signedIn() async -> StudioSession {
        let session = StudioSession(
            services: .fixtures(signedIn: true), authenticator: FixtureWebAuthenticator(),
            defaults: UserDefaults(suiteName: "dashboard-links-\(UUID().uuidString)")!)
        await session.start()
        return session
    }

    @Test(arguments: StudioStatus.allCases) func aTileOpensItsStatusOnce(_ status: StudioStatus) async throws {
        let (session, window) = (await signedIn(), StudioWindowState())
        let serial = window.linkSerial
        await window.openContent(.status(status), of: channel, in: session)
        #expect(window.linkedSection == .content)
        #expect(window.linkSerial == serial + 1)
        #expect(window.takeContent(for: "other") == nil, "another channel's page leaves it alone")
        #expect(window.takeContent(for: channel)?.list == .status(status))
        #expect(window.takeContent(for: channel) == nil)
    }

    @Test func anotherLinkReplacesTheTiles() async throws {
        let (session, window) = (await signedIn(), StudioWindowState())
        await window.openContent(.status(.failed), of: channel, in: session)
        await window.open(StudioLink(section: .content), in: session)
        #expect(window.takeContent(for: channel) == nil)
    }

    /// The tile counted every failed video, so a filter or a search left on the page never hides them.
    @Test func theListOpensWithoutWhatWasSetBefore() async throws {
        let model = ContentModel(channelID: channel, services: .fixtures(signedIn: true))
        model.reload()
        try await settle(model)
        model.filters.visibility = .private
        model.searchText = "khut"
        model.show(.status(.drafts))
        try await settle(model)
        #expect(model.list == .status(.drafts))
        #expect(model.filters == VideoFilters())
        #expect(model.searchText.isEmpty)
        #expect(model.items.map(\.id) == ["fixture-content-9"])
    }

    /// A tile at 0 opens its empty list, which says so in the status's own words.
    @Test(arguments: [AppLanguage.en, .ar]) func everyEmptyListHasItsOwnWords(_ language: AppLanguage) async throws {
        let model = ContentModel(channelID: channel, services: .fixtures(signedIn: true))
        model.show(.status(.failed))
        try await settle(model)
        #expect(model.items.isEmpty)
        #expect(model.state == .loaded)
        let words = StudioStatus.allCases.map { L10n(language)("studio.content.empty.\($0.rawValue)") }
        #expect(Set(words).count == StudioStatus.allCases.count)
        #expect(!words.contains { $0.hasPrefix("⟦") })
    }

    @Test(arguments: [AppLanguage.en, .ar]) func everyReasonHasWords(_ language: AppLanguage) {
        let l10n = L10n(language)
        for reason in StudioVideo.failureReasons {
            #expect(!l10n("studio.failure.reason.\(reason)").hasPrefix("⟦"), "\(reason)")
        }
        let unknown = StudioVideo(
            id: "v", title: "T", studioStatus: .failed, failureKind: "upload", failureRecovery: "process_again",
            failureReason: "a_reason_of_next_year")
        #expect(FailureText.reason(unknown, l10n) == l10n("studio.failure.reason.unknown"))
        let published = StudioVideo(id: "v", title: "T", failureReason: "stalled")
        #expect(FailureText.reason(published, l10n) == nil, "only a failed video says why")
    }

    @Test func processAgainSendsTheVideoAndSaysSo() async throws {
        let services = StudioServices.fixtures(signedIn: true)
        try await services.studio.reportUploadFailure(
            videoID: "fixture-content-1", reason: "x", channelID: channel, accountID: nil)
        let model = ContentModel(channelID: channel, services: services)
        model.show(.status(.failed))
        try await settle(model)
        var video = try #require(model.items.first)
        #expect(video.failureRetry == nil, "its file has to be sent again")
        video.failureRecovery = "process_again"
        #expect(video.failureRetry == .processAgain)
        await model.retry(video)
        #expect(model.message?.key == "studio.failure.queued")
        try await settle(model)
        #expect(model.items.isEmpty, "it is processing now")
    }

    @Test func onlyRolesThatMayRetryAreOffered() {
        let model = ContentModel(channelID: channel, services: .fixtures(signedIn: true))
        let processing = StudioVideo(
            id: "v", title: "T", studioStatus: .failed, failureKind: "upload", failureRecovery: "process_again")
        let publishing = StudioVideo(id: "v", title: "T", studioStatus: .failed, failureKind: "publish")
        #expect(model.retryOffered(processing) == .processAgain)
        #expect(model.retryOffered(publishing) == .publishAgain)
        model.canUpload = { false }
        model.canPublish = { false }
        #expect(model.retryOffered(processing) == nil)
        #expect(model.retryOffered(publishing) == nil)
    }
}
