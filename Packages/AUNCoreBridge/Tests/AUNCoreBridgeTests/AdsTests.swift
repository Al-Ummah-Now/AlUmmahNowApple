import Foundation
import Testing

@testable import AUNCoreBridge

/// The contract's own example (docs/features/ads.md in AlUmmahNow).
private func example() -> [String: Any] {
    [
        "id": "adc_0f3c5a7e9b1d4f6082a4c6e8f0b2d4f6", "sponsor": ["name": "Dalw Water Trust", "kind": "sponsor"],
        "paidBy": NSNull(), "headline": "Clean water for 12 villages this winter",
        "body": "Dalw drills and repairs wells, and publishes what each one cost.",
        "image": ["url": "https://images.example/ads/well.jpg", "alt": "A stone well under a wooden roof"],
        "link": ["url": "https://dalw.example/wells", "domain": "dalw.example"], "weight": 1,
        "startsAt": "2027-01-05T05:00:00.000Z", "endsAt": "2027-02-05T05:00:00.000Z",
    ]
}

private func changed(_ path: String, _ value: Any?) -> [String: Any] {
    var ad = example()
    let parts = path.split(separator: ".").map(String.init)
    if parts.count == 1 {
        ad[path] = value
    } else {
        var inner = ad[parts[0]] as? [String: Any] ?? [:]
        inner[parts[1]] = value
        ad[parts[0]] = inner
    }
    return ad
}

private func answer(_ ads: [[String: Any]], _ more: [String: Any] = [:]) -> Data {
    let whole = ["success": true, "version": 1, "ads": ads].merging(more) { $1 }
    return (try? JSONSerialization.data(withJSONObject: whole)) ?? Data()
}

private func count(_ ad: [String: Any]) -> Int { AdRules.read(answer([ad])).count }

@Suite struct AdReadingTests {
    @Test func theContractsExampleIsRead() throws {
        let ad = try #require(AdRules.read(answer([example()])).first)
        #expect(ad.id == "adc_0f3c5a7e9b1d4f6082a4c6e8f0b2d4f6")
        #expect(ad.sponsor == "Dalw Water Trust" && ad.kind == .sponsor && ad.paidBy == nil)
        #expect(ad.headline == "Clean water for 12 villages this winter")
        #expect(ad.body == "Dalw drills and repairs wells, and publishes what each one cost.")
        #expect(ad.imageURL.absoluteString == "https://images.example/ads/well.jpg")
        #expect(ad.imageAlt == "A stone well under a wooden roof")
        #expect(ad.link.absoluteString == "https://dalw.example/wells" && ad.domain == "dalw.example" && ad.weight == 1)
        #expect(ad.startsAt == Date(timeIntervalSince1970: 1_799_125_200))
        #expect(ad.endsAt == Date(timeIntervalSince1970: 1_801_803_600))
    }

    @Test func aFieldWeDoNotKnowLeavesThatAdOut() {
        for path in ["audience", "sponsor.note", "image.credit", "link.kind"] {
            #expect(count(changed(path, "x")) == 0, "\(path)")
        }
        #expect(AdRules.read(answer([changed("audience", "x"), example()])).count == 1)
        // Beside the ads it is ignored.
        #expect(AdRules.read(answer([example()], ["next": "x"])).count == 1)
    }

    @Test func aMissingOrWrongFieldLeavesThatAdOut() {
        for path in [
            "id", "sponsor", "sponsor.name", "sponsor.kind", "paidBy", "headline", "body", "image", "image.url", "image.alt",
            "link", "link.url", "link.domain", "weight", "startsAt", "endsAt",
        ] {
            #expect(count(changed(path, nil)) == 0, "\(path) is missing")
            #expect(count(changed(path, " ")) == 0, "\(path) is blank")
            #expect(count(changed(path, [1])) == 0, "\(path) is a list")
        }
        for weight: Any in [0, 4, 1.5, "1", true] { #expect(count(changed("weight", weight)) == 0, "\(weight)") }
        #expect(count(changed("sponsor.kind", "network")) == 0)
        #expect(count(changed("startsAt", "soon")) == 0)
        #expect(count(changed("body", NSNull())) == 1)
        #expect(count(changed("paidBy", "Suqya Foundation")) == 1)
        #expect(count(changed("sponsor.kind", "own")) == 1)
    }

    @Test func theLinkIsHTTPSAndGoesWhereItSays() {
        #expect(count(changed("link.domain", "other.example")) == 0)
        for url in ["http://dalw.example/wells", "javascript:alert(1)", "dalw.example", "https://dalw.example.evil.example/"] {
            #expect(count(changed("link.url", url)) == 0, "\(url)")
        }
        #expect(count(changed("image.url", "http://images.example/a.jpg")) == 0)
        #expect(count(changed("link.url", "https://www.dalw.example/a?b=%20c#d")) == 1)
    }

    @Test func anotherAnswerIsNoAds() {
        #expect(AdRules.read(answer([example()], ["version": 2])).isEmpty)
        #expect(AdRules.read(answer([example()], ["success": false])).isEmpty)
        #expect(AdRules.read(answer([], ["ads": ["a": 1]])).isEmpty)
        #expect(AdRules.read(answer([])).isEmpty)
        #expect(AdRules.read(Data("<html>".utf8)).isEmpty)
        #expect(AdRules.read(Data()).isEmpty)
        #expect(AdRules.read(answer(Array(repeating: example(), count: 12))).count == 10)
    }
}

@Suite struct AdPickTests {
    private let now = Date(timeIntervalSince1970: 1_000)

    private func ad(_ id: String, weight: Int = 1, from: TimeInterval = 0, to end: TimeInterval = 2_000) -> SponsorAd {
        var ad = FixtureAdsService.ad(language: .en)
        ad.id = id
        ad.weight = weight
        ad.startsAt = Date(timeIntervalSince1970: from)
        ad.endsAt = Date(timeIntervalSince1970: end)
        return ad
    }

    @Test func weightSaysHowOften() {
        let ads = [ad("a"), ad("b", weight: 3)]
        let picked = (0..<8).map { AdRules.pick(from: ads, hidden: [], now: now, random: { [at = Double($0) / 8] in at })?.id }
        #expect(picked == ["a", "a", "b", "b", "b", "b", "b", "b"])
        #expect(AdRules.pick(from: ads, hidden: [], now: now, random: { 0.999_999 })?.id == "b")
    }

    @Test func hiddenAndClosedAdsAreNeverPicked() {
        #expect(AdRules.pick(from: [ad("a")], hidden: ["a"], now: now) == nil)
        #expect(AdRules.pick(from: [ad("a"), ad("b")], hidden: ["a"], now: now, random: { 0 })?.id == "b")
        // It starts at `startsAt`, and `endsAt` is the first moment without it.
        #expect(AdRules.pick(from: [ad("a", from: 1_000)], hidden: [], now: now) != nil)
        #expect(AdRules.pick(from: [ad("a", from: 1_001)], hidden: [], now: now) == nil)
        #expect(AdRules.pick(from: [ad("a", to: 1_000)], hidden: [], now: now) == nil)
        #expect(AdRules.pick(from: [], hidden: [], now: now) == nil)
    }
}

/// An account whose token is whatever the test says.
private struct Account: AccountServicing {
    var active: StudioAccount? = StudioAccount(id: "u1")
    var token: Result<String?, CoreError>

    func accounts() async throws -> [StudioAccount] { active.map { [$0] } ?? [] }
    func activeAccount() async throws -> StudioAccount? { active }
    func beginSignIn(_ prompt: SignInPrompt) async throws -> SignInRequest { throw CoreError.forbidden }
    func completeSignIn(redirect: URL) async throws -> StudioAccount { throw CoreError.forbidden }
    func switchAccount(to id: String) async throws -> StudioAccount { throw CoreError.forbidden }
    func signOut(_ id: String) async throws { throw CoreError.forbidden }
    func setActiveChannel(_ channelID: String?) async throws { throw CoreError.forbidden }
    func accessToken() async throws -> String? { try token.get() }
}

/// A session whose standing and the clock change during a test, and what the server was asked.
private final class Scene: AuthSessionProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var held: [URLRequest] = []
    private var who = ViewerStanding.guest
    private var time = Date(timeIntervalSince1970: 1_000)

    var requests: [URLRequest] { lock.withLock { held } }
    var now: Date { lock.withLock { time } }
    func take(_ request: URLRequest) { lock.withLock { held.append(request) } }
    func become(_ standing: ViewerStanding) { lock.withLock { who = standing } }
    func wait(_ seconds: TimeInterval) { lock.withLock { time += seconds } }

    func accessToken() async throws -> String? { nil }
    func standing() async -> ViewerStanding { lock.withLock { who } }
}

@Suite struct NativeAdsServiceTests {
    private let base = URL(string: "https://videos.api.example")!

    private func service(_ scene: Scene, status: Int = 200, _ data: Data) -> NativeAdsService {
        let session = StubURLProtocol.session { request in
            scene.take(request)
            return (status, ["Set-Cookie": "who=1; Path=/"], data)
        }
        return NativeAdsService(baseURL: base, auth: scene, session: session, plain: session) { scene.now }
    }

    private func features(_ value: String) -> Data { Data("{\"version\":1,\"features\":{\"ads\":\(value)}}".utf8) }

    @Test func onlyAReadableTrueIsOn() async {
        #expect(await service(Scene(), features("true")).isOn())
        for data in [features("false"), features("\"true\""), features("1"), features("null"), Data("{}".utf8), Data("x".utf8)] {
            let service = service(Scene(), data)
            #expect(await !service.isOn())
            #expect(!service.wasOn)
        }
        #expect(await !service(Scene(), status: 500, features("true")).isOn())
    }

    @Test func theAccountAsksWithItsTokenAndAGuestWithout() async {
        let scene = Scene()
        let service = service(scene, features("true"))
        #expect(!service.wasOn)
        #expect(await service.isOn())
        #expect(service.wasOn)
        #expect(scene.requests.last?.value(forHTTPHeaderField: "Authorization") == nil)
        // Signed in: asked again, as that account.
        scene.become(.signedIn(token: "t1"))
        #expect(await service.isOn())
        #expect(scene.requests.count == 2)
        #expect(scene.requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer t1")
        #expect(scene.requests.last?.url?.path() == "/api/me/features")
        // The same account soon after: not asked again; later it is.
        _ = await service.isOn()
        #expect(scene.requests.count == 2)
        scene.wait(301)
        _ = await service.isOn()
        #expect(scene.requests.count == 3)
    }

    @Test func anAccountWithoutATokenGetsNoAdsAndAsksNothing() async {
        let scene = Scene()
        let service = service(scene, features("true"))
        #expect(await service.isOn())
        scene.become(.noToken)
        #expect(await !service.isOn())
        #expect(!service.wasOn)
        #expect(scene.requests.count == 1)
    }

    /// A "no" too, so a page does not ask each time it opens.
    @Test func aNoIsRememberedAsLongAsAYes() async {
        let scene = Scene()
        let service = service(scene, features("false"))
        for _ in 0..<3 { #expect(await !service.isOn()) }
        #expect(scene.requests.count == 1)
        scene.wait(301)
        _ = await service.isOn()
        #expect(scene.requests.count == 2)
    }

    /// A service with a center of its own; `during` runs while the server thinks, with the request's number.
    private func service(
        _ scene: Scene, _ center: NotificationCenter, _ during: @escaping @Sendable (Int) -> String
    ) -> NativeAdsService {
        let session = StubURLProtocol.session { request in
            scene.take(request)
            return (200, [:], Data("{\"version\":1,\"features\":{\"ads\":\(during(scene.requests.count))}}".utf8))
        }
        return NativeAdsService(baseURL: base, auth: scene, session: session, plain: session, center: center) { scene.now }
    }

    #if os(iOS) || os(macOS)
        @Test func leavingTheAppForgetsTheAnswer() async {
            #expect(!NativeAdsService.leaving.isEmpty)
            for name in NativeAdsService.leaving {
                let (scene, center) = (Scene(), NotificationCenter())
                // Became a paying member on the website meanwhile.
                let service = service(scene, center) { $0 == 1 ? "true" : "false" }
                #expect(await service.isOn())
                center.post(name: name, object: nil)
                #expect(!service.wasOn && !service.mayHave(.watch, hidden: []))
                #expect(await !service.isOn())
                #expect(scene.requests.count == 2)
            }
        }

        @Test func aCheckFromBeforeLeavingIsNotUsed() async {
            for name in NativeAdsService.leaving {
                let scene = Scene()
                let center = NotificationCenter()
                let service = service(scene, center) { number in
                    if number == 1 { center.post(name: name, object: nil) }
                    return number == 1 ? "true" : "false"
                }
                #expect(await !service.isOn())
                #expect(!service.wasOn && scene.requests.count == 2)
            }
        }
    #endif

    @Test func aCheckFromBeforeASignInIsNotUsed() async {
        let scene = Scene()
        let service = service(scene, NotificationCenter()) { number in
            if number == 1 { scene.become(.signedIn(token: "t1")) }
            return number == 1 ? "true" : "false"
        }
        #expect(await !service.isOn())
        #expect(!service.wasOn)
        #expect(await !service.isOn())
        #expect(scene.requests.count == 2)
    }

    @Test func nobodyWaitsForAListKnownToHaveNothing() async {
        let scene = Scene()
        let session = StubURLProtocol.session { request in
            let isList = request.url?.path() == "/api/v1/ads"
            return (200, [:], isList ? answer([]) : Data("{\"version\":1,\"features\":{\"ads\":true}}".utf8))
        }
        let service = NativeAdsService(baseURL: base, auth: scene, session: session, plain: session) { scene.now }
        #expect(!service.mayHave(.watch, hidden: []))
        _ = await service.isOn()
        #expect(service.mayHave(.watch, hidden: []))
        _ = await service.ads(.watch, platform: .ios, language: .en)
        #expect(!service.mayHave(.watch, hidden: []) && service.mayHave(.home, hidden: []))
        scene.wait(301)
        // The list is too old to know, and so is the yes: only with a new one a page waits again.
        #expect(!service.mayHave(.watch, hidden: []))
        _ = await service.isOn()
        #expect(service.mayHave(.watch, hidden: []))
    }

    @Test func aYesLastsFiveMinutes() async {
        let scene = Scene()
        let service = service(scene, features("true"))
        #expect(await service.isOn())
        scene.wait(299)
        #expect(service.wasOn && service.mayHave(.home, hidden: []))
        scene.wait(1)
        #expect(!service.wasOn && !service.mayHave(.home, hidden: []))
    }

    /// A card the person has seen goes only after a clear no.
    @Test func onlyAReadableAnswerIsClear() async {
        #expect(await service(Scene(), features("true")).check() == true)
        #expect(await service(Scene(), features("false")).check() == false)
        #expect(await service(Scene(), status: 500, features("false")).check() == nil)
        #expect(await service(Scene(), Data("no".utf8)).check() == nil)
        let scene = Scene()
        scene.become(.noToken)
        #expect(await service(scene, features("true")).check() == nil)
    }

    @Test func aVideoThatAllowsAdsIsKeptAMinute() async throws {
        var video = try #require(FixtureCatalogService.videos.first)
        let start = Date()
        for (allows, lasts) in [(true, 60), (false, 300)] as [(Bool, TimeInterval)] {
            video.adsAllowed = allows
            let cache = DetailCache()
            await cache.store(video, at: start)
            #expect(await cache.value(for: video.id, at: start + lasts - 1) != nil)
            #expect(await cache.value(for: video.id, at: start + lasts) == nil)
        }
    }

    @Test func aListWithOnlyHiddenAdsHasNothing() async {
        let scene = Scene()
        // January 11, 2027, while the contract's example runs.
        scene.wait(1_799_643_600)
        let session = StubURLProtocol.session { request in
            let isList = request.url?.path() == "/api/v1/ads"
            return (200, [:], isList ? answer([example()]) : Data("{\"version\":1,\"features\":{\"ads\":true}}".utf8))
        }
        let service = NativeAdsService(baseURL: base, auth: scene, session: session, plain: session) { scene.now }
        _ = await service.isOn()
        _ = await service.ads(.watch, platform: .ios, language: .en)
        #expect(service.mayHave(.watch, hidden: []))
        #expect(!service.mayHave(.watch, hidden: ["adc_0f3c5a7e9b1d4f6082a4c6e8f0b2d4f6"]))
    }

    @Test func anAccountIsNeverTakenForAGuest() async {
        func standing(_ account: Account) async -> ViewerStanding { await AccountAuthSession(accounts: account).standing() }
        #expect(await standing(Account(token: .success("t"))) == .signedIn(token: "t"))
        #expect(await standing(Account(token: .success(nil))) == .noToken)
        #expect(await standing(Account(token: .success(""))) == .noToken)
        // The refresh was refused, or there is no network: `accessToken` says nil for the first, as for a guest.
        #expect(await standing(Account(token: .failure(.signInRequired))) == .noToken)
        #expect(await standing(Account(token: .failure(.offline))) == .noToken)
        #expect(await standing(Account(active: nil, token: .success(nil))) == .guest)
        #expect(await GuestAuthSession().standing() == .guest)
    }

    @Test func askingSaysOnlyThePlaceThePlatformAndTheLanguage() async throws {
        let scene = Scene()
        scene.become(.signedIn(token: "secret"))
        let service = service(scene, answer([example()]))
        #expect(await service.ads(.watch, platform: .macos, language: .ar).count == 1)
        _ = await service.ads(.home, platform: .ios, language: .en)
        let first = try #require(scene.requests.first)
        #expect(first.url?.absoluteString == "https://videos.api.example/api/v1/ads?surface=watch&platform=macos&lang=ar")
        #expect(scene.requests.last?.url?.query() == "surface=home&platform=ios&lang=en")
        for request in scene.requests { expectPlain(request) }
    }

    private func expectPlain(_ request: URLRequest) {
        // The stub's own header aside, nothing but these.
        let names = Set((request.allHTTPHeaderFields ?? [:]).keys.map { $0.lowercased() })
            .subtracting(["x-stub-token", "content-length", "accept", "accept-encoding"])
        #expect(names.isSubset(of: ["accept-language", "user-agent", "content-type"]), "\(names)")
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "aun-apple")
        #expect(["en", "ar"].contains(request.value(forHTTPHeaderField: "Accept-Language")))
        #expect(!request.httpShouldHandleCookies)
    }

    @Test func anyFailureIsNoAds() async {
        #expect(await service(Scene(), status: 503, answer([example()])).ads(.home, platform: .ios, language: .en).isEmpty)
        #expect(await service(Scene(), status: 429, answer([example()])).ads(.home, platform: .ios, language: .en).isEmpty)
        let offline = StubURLProtocol.session { _ in throw URLError(.notConnectedToInternet) }
        let service = NativeAdsService(baseURL: base, auth: Scene(), session: offline, plain: offline)
        #expect(await service.ads(.home, platform: .ios, language: .en).isEmpty)
        #expect(await !service.isOn())
    }

    @Test func aCountHasExactlyFiveFieldsAndIsSentOnce() async throws {
        let scene = Scene()
        scene.become(.signedIn(token: "secret"))
        let service = service(scene, status: 500, Data())
        await service.count(AdCount(creative: "adc_1", surface: .watch, platform: .ios, language: .ar, event: .opened))
        #expect(scene.requests.count == 1)
        let request = try #require(scene.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://videos.api.example/api/v1/ads/count")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        expectPlain(request)
        let body = try JSONSerialization.jsonObject(with: StubURLProtocol.body(of: request)) as? [String: String]
        #expect(
            body == ["creative": "adc_1", "surface": "watch", "platform": "ios", "language": "ar", "event": "opened"])
    }

    @Test func thePlainSessionKeepsNothing() {
        let configuration = NativeAdsService.plainSession().configuration
        #expect(configuration.httpCookieStorage == nil && !configuration.httpShouldSetCookies)
        #expect(configuration.urlCredentialStorage == nil && configuration.urlCache == nil)
        #expect(configuration.requestCachePolicy == .reloadIgnoringLocalCacheData)
        #expect(!configuration.waitsForConnectivity && configuration.timeoutIntervalForResource == 5)
        #expect(configuration.httpAdditionalHeaders?.isEmpty ?? true)
    }

    @Test func onlyTheServersTrueAllowsAnAdOnAVideo() throws {
        func video(_ more: String) throws -> Video {
            try JSONDecoder().decode(Video.self, from: Data("{\"id\":\"v\",\"title\":\"t\",\"views\":1\(more)}".utf8))
        }
        #expect(try video(",\"adsAllowed\":true").adsAllowed)
        for more in ["", ",\"adsAllowed\":false", ",\"adsAllowed\":null", ",\"adsAllowed\":\"true\"", ",\"adsAllowed\":1"] {
            #expect(try !video(more).adsAllowed, "\(more)")
        }
    }

    @Test func onlyTheViewersOwnBridgeHasAds() {
        #expect(CoreBridge.fixtures().ads == nil)
        #expect(CoreBridge.temporaryNative(environment: .qa).ads != nil)
        #expect(!FixtureAdsService().wasOn)
    }
}
