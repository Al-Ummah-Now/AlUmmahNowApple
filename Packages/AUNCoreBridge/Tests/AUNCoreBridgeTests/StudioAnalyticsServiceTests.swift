import Foundation
import Testing

@testable import AUNCoreBridge

/// The analytics calls Studio's widgets make besides the Analytics page's own.
struct StudioAnalyticsServiceTests {
    private let period = DateInterval(
        start: Date(timeIntervalSince1970: 1_796_860_800), end: Date(timeIntervalSince1970: 1_797_465_600))

    private func service(_ handler: @escaping StubURLProtocol.Handler) -> NativeStudioService {
        NativeStudioService(
            baseURL: URL(string: "https://videos.api.qa.alummahnow.net")!,
            accounts: FixtureAccountService(signedIn: [FixtureAccountService.creator]),
            session: StubURLProtocol.session(handler: handler))
    }

    private static func query(_ request: URLRequest) -> [String: String] {
        let items = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }) { first, _ in first }
    }

    @Test func theDaysAskForNoLifetimeTotals() async throws {
        let body = """
            {"totalViews":0,"totalVideos":4,"totalSubscribers":12,
             "recentMetrics":[{"date":"2026-12-10","views":7,"subscribers":1,"watchTime":90}],
             "traffic":{"totalViews":10,"countries":{"EG":6,"SA":3,"other":1},"devices":{"phone":10}}}
            """
        let stats = try await service { request in
            #expect(request.url?.path() == "/api/analytics/channels/c1")
            let query = Self.query(request)
            #expect(query["includeLifetime"] == "false")
            #expect(query["dateFrom"] == "2026-12-10T00:00:00Z")
            #expect(query["dateTo"] == "2026-12-17T00:00:00Z")
            return (200, [:], Data(body.utf8))
        }.channelDays(channelID: "c1", period: period, accountID: nil)
        #expect(stats.daily.map(\.views) == [7])
        #expect(stats.totalSubscribers == 12)
        let audience = try #require(stats.audience)
        let rows = AudienceStats.rows(audience.countries, totalViews: audience.totalViews, limit: 1)
        #expect(rows.map(\.key) == ["EG", "other"])
        #expect(rows.map(\.views) == [6, 4])
        #expect(rows[0].share == 0.6)
    }

    @Test func aServerWithoutTrafficSendsNoAudience() async throws {
        let stats = try await service { _ in (200, [:], Data(#"{"totalViews":5}"#.utf8)) }
            .channelDays(channelID: "c1", period: period, accountID: nil)
        #expect(stats.audience == nil)
    }

    @Test func topVideosAreThePeriods() async throws {
        let body = """
            {"success":true,"result":{"items":[
              {"videoId":"v1","title":"One","views":900,"rangeViews":40},
              {"videoId":"v2","title":"Two","views":950,"rangeViews":30}]}}
            """
        let videos = try await service { request in
            #expect(request.url?.path() == "/api/channels/c1/analytics/top-content")
            #expect(Self.query(request)["limit"] == "5")
            return (200, [:], Data(body.utf8))
        }.topVideos(channelID: "c1", period: period, limit: 5, accountID: nil)
        #expect(videos.map(\.videoID) == ["v1", "v2"])
        #expect(videos.map(\.periodViews) == [40, 30])
    }

    @Test func aRefusalIsForbidden() async {
        await #expect(throws: CoreError.forbidden) {
            try await service { _ in (403, [:], Data(#"{"success":false,"error":"x"}"#.utf8)) }
                .channelDays(channelID: "c1", period: period, accountID: nil)
        }
    }
}
