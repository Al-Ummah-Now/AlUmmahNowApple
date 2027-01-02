import Foundation
import os

#if os(iOS)
    import UIKit
#elseif os(macOS)
    import AppKit
#endif

// Our own ads: quiet cards on Home and the video page, placed by our team. No ad network, no SDK, no advertising
// identifier. The contract is docs/features/ads.md in AlUmmahNow; the rules here copy packages/shared-types/src/ads.ts.

/// The two places an ad can be.
public enum AdSurface: String, Codable, Sendable { case home, watch }

/// The apps that may ask for ads. Apple TV is not one of them.
public enum AdPlatform: String, Codable, Sendable {
    /// iPhone and iPad.
    case ios
    case macos

    /// Nil on Apple TV.
    public static var current: AdPlatform? {
        #if os(iOS)
            .ios
        #elseif os(macOS)
            .macos
        #else
            nil
        #endif
    }
}

/// One ad of `GET /api/v1/ads`: one language of one approved version.
public struct SponsorAd: Identifiable, Hashable, Sendable {
    /// `own`: our own apps and pages. They carry the same label.
    public enum Kind: String, Sendable { case sponsor, own }

    public var id: String
    public var sponsor: String
    public var kind: Kind
    /// Who paid, only when that is not the sponsor.
    public var paidBy: String?
    public var headline: String
    public var body: String?
    public var imageURL: URL
    public var imageAlt: String
    /// Opened exactly as it came.
    public var link: URL
    /// What the link says: "Open dalw.example".
    public var domain: String
    /// 1, 2 or 3: how often it is picked beside the others.
    public var weight: Int
    public var startsAt: Date
    /// The first moment it no longer shows.
    public var endsAt: Date

    public init(
        id: String, sponsor: String, kind: Kind = .sponsor, paidBy: String? = nil, headline: String, body: String? = nil,
        imageURL: URL, imageAlt: String, link: URL, domain: String, weight: Int = 1, startsAt: Date, endsAt: Date
    ) {
        self.id = id
        self.sponsor = sponsor
        self.kind = kind
        self.paidBy = paidBy
        self.headline = headline
        self.body = body
        self.imageURL = imageURL
        self.imageAlt = imageAlt
        self.link = link
        self.domain = domain
        self.weight = weight
        self.startsAt = startsAt
        self.endsAt = endsAt
    }

    public func isOpen(at now: Date) -> Bool { startsAt <= now && now < endsAt }

    /// The first and last day it shows, in the US Eastern days our team set: any moment inside each.
    public var days: (first: Date, last: Date) { (startsAt, endsAt.addingTimeInterval(-0.001)) }
    public static let timeZone = TimeZone(identifier: "America/New_York") ?? .gmt
}

// MARK: - Reading and picking

public enum AdRules {
    public static let version = 1
    /// Ads in one answer, at most.
    public static let most = 10
    /// An ad from an answer older than this is never shown.
    public static let freshFor: TimeInterval = 5 * 60
    /// "Shown" is this much of the card, for this long, without a break.
    public static let shownPart = 0.5
    public static let shownFor: Duration = .seconds(1)

    /// The ads in an answer. Anything unexpected means fewer ads, never a broken card.
    public static func read(_ data: Data) -> [SponsorAd] {
        guard let answer = (try? JSONDecoder().decode(JSONPart.self, from: data))?.object,
            answer["success"] == .bool(true), answer["version"] == .number(Double(version)), case .array(let ads)? = answer["ads"]
        else { return [] }
        return ads.prefix(most).compactMap(ad)
    }

    /// One ad, or nil when it isn't one this build understands. A field it does not know means nil too: the server adds a
    /// field only when apps without it must not show that ad.
    private static func ad(_ part: JSONPart) -> SponsorAd? {
        guard
            let ad = part.object(
                only: ["id", "sponsor", "paidBy", "headline", "body", "image", "link", "weight", "startsAt", "endsAt"]),
            let sponsor = ad["sponsor"]?.object(only: ["name", "kind"]),
            let image = ad["image"]?.object(only: ["url", "alt"]),
            let link = ad["link"]?.object(only: ["url", "domain"]),
            let id = ad["id"]?.filled, let name = sponsor["name"]?.filled,
            let kind = sponsor["kind"]?.filled.flatMap(SponsorAd.Kind.init(rawValue:)),
            let headline = ad["headline"]?.filled,
            let paidBy = ad["paidBy"]?.filledOrNull, let body = ad["body"]?.filledOrNull,
            let imageURL = image["url"]?.filled.flatMap(https), let alt = image["alt"]?.filled,
            let target = link["url"]?.filled.flatMap(https), let domain = link["domain"]?.filled,
            // The card says where it goes, so an address and a domain that differ are refused.
            domain == linkDomain(target),
            case .number(let weight)? = ad["weight"], [1, 2, 3].contains(weight),
            let startsAt = ad["startsAt"]?.filled.flatMap(NativeAttestationService.date),
            let endsAt = ad["endsAt"]?.filled.flatMap(NativeAttestationService.date)
        else { return nil }
        return SponsorAd(
            id: id, sponsor: name, kind: kind, paidBy: paidBy.text, headline: headline, body: body.text, imageURL: imageURL,
            imageAlt: alt, link: target, domain: domain, weight: Int(weight), startsAt: startsAt, endsAt: endsAt)
    }

    /// An https address that can be opened letter for letter as it was sent.
    private static func https(_ text: String) -> URL? {
        guard let url = URL(string: text, encodingInvalidCharacters: false), url.absoluteString == text,
            url.scheme?.lowercased() == "https", SafeInput.isSafeExternalURL(url)
        else { return nil }
        return url
    }

    /// The domain a card shows for an address: without "www.".
    static func linkDomain(_ url: URL) -> String {
        let host = (url.host() ?? "").lowercased()
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// The ad for one page opening: one at random by weight, without those hidden on this device and those outside their
    /// dates. Picked here, so the server never learns who got which ad. `random` is in 0..<1.
    public static func pick(
        from ads: [SponsorAd], hidden: Set<String>, now: Date, random: () -> Double = { Double.random(in: 0..<1) }
    ) -> SponsorAd? {
        let open = ads.filter { !hidden.contains($0.id) && $0.isOpen(at: now) }
        guard !open.isEmpty else { return nil }
        var at = random() * Double(open.reduce(0) { $0 + $1.weight })
        for ad in open {
            at -= Double(ad.weight)
            if at < 0 { return ad }
        }
        return open.last
    }
}

/// JSON as it was sent, so a field this build does not know is seen.
private enum JSONPart: Decodable, Equatable {
    case null, bool(Bool), number(Double), string(String), array([JSONPart]), object([String: JSONPart])

    init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() {
            self = .null
        } else if let bool = try? value.decode(Bool.self) {
            self = .bool(bool)
        } else if let number = try? value.decode(Double.self) {
            self = .number(number)
        } else if let text = try? value.decode(String.self) {
            self = .string(text)
        } else if let list = try? value.decode([JSONPart].self) {
            self = .array(list)
        } else {
            self = .object(try value.decode([String: JSONPart].self))
        }
    }

    struct Optional { let text: String? }

    var object: [String: JSONPart]? { if case .object(let fields) = self { fields } else { nil } }

    func object(only keys: Set<String>) -> [String: JSONPart]? {
        guard let object, keys.isSuperset(of: object.keys) else { return nil }
        return object
    }

    /// A text with something in it.
    var filled: String? {
        guard case .string(let text) = self, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }

    /// A text with something in it, or `null`. Nil for anything else.
    var filledOrNull: Optional? {
        if self == .null { return Optional(text: nil) }
        return filled.map { Optional(text: $0) }
    }
}

// MARK: - Counting

/// All a counting message holds. Nothing about the person, the device or the video.
public struct AdCount: Codable, Equatable, Sendable {
    public enum Event: String, Codable, Sendable { case shown, opened }

    public var creative: String
    public var surface: AdSurface
    public var platform: AdPlatform
    public var language: String
    public var event: Event

    public init(creative: String, surface: AdSurface, platform: AdPlatform, language: AppLanguage, event: Event) {
        self.creative = creative
        self.surface = surface
        self.platform = platform
        self.language = language.rawValue
        self.event = event
    }
}

// MARK: - The service

public protocol AdsServicing: Sendable {
    /// Whether this person gets ads (`features.ads`). Nil when there is no clear answer.
    func check() async -> Bool?
    /// What `check` last answered, for a page that is being drawn. No once the person left the app, or after 5 minutes.
    var wasOn: Bool { get }
    /// Whether waiting a moment for an ad makes sense: no where the last list had none for this person.
    func mayHave(_ surface: AdSurface, hidden: Set<String>) -> Bool
    /// The ads for a place, the same for everyone. Empty when there are none, or no answer.
    func ads(_ surface: AdSurface, platform: AdPlatform, language: AppLanguage) async -> [SponsorAd]
    /// Sends one message, once. What becomes of it is never known.
    func count(_ message: AdCount) async
}

extension AdsServicing {
    /// Anything but a readable `true` is no.
    public func isOn() async -> Bool { await check() ?? false }
}

/// Who is asking, for an answer that differs between people with and without an account.
public enum ViewerStanding: Equatable, Sendable {
    /// Nobody is signed in.
    case guest
    case signedIn(token: String)
    /// There is an account, or there may be one, and no token to send now.
    case noToken
}

extension AuthSessionProviding {
    /// A session without accounts of its own: no token means a guest, an error means we don't know.
    public func standing() async -> ViewerStanding {
        do {
            guard let token = try await accessToken(), !token.isEmpty else { return .guest }
            return .signedIn(token: token)
        } catch {
            return .noToken
        }
    }
}

public final class NativeAdsService: AdsServicing {
    private struct Answer {
        let standing: ViewerStanding
        let isOn: Bool
        let at: Date
    }

    private struct State {
        var answer: Answer?
        /// Goes up each time the answer is forgotten, so a check that was on its way then is not used.
        var clearings = 0
        /// The last list for each place. Only to know whether waiting makes sense: a page always asks for its own.
        var lists: [AdSurface: (ads: [SponsorAd], at: Date)] = [:]

        func isOn(at moment: Date) -> Bool {
            guard let answer, moment.timeIntervalSince(answer.at) < AdRules.freshFor else { return false }
            return answer.isOn
        }
    }

    /// Stops listening when the service goes.
    private final class Listening: @unchecked Sendable {
        private let center: NotificationCenter
        private let tokens: [any NSObjectProtocol]

        init(_ center: NotificationCenter, _ names: [Notification.Name], _ action: @escaping @Sendable () -> Void) {
            self.center = center
            tokens = names.map { center.addObserver(forName: $0, object: nil, queue: nil) { _ in action() } }
        }

        deinit { for token in tokens { center.removeObserver(token) } }
    }

    private let client: APITransport
    private let auth: any AuthSessionProviding
    private let baseURL: URL
    private let plain: URLSession
    private let now: @Sendable () -> Date
    private let state: OSAllocatedUnfairLock<State>
    private let listening: Listening

    /// `session` carries the account's token, for the features. `plain` asks for ads and counts them.
    public init(
        baseURL: URL, auth: any AuthSessionProviding, session: URLSession = .shared,
        plain: URLSession = NativeAdsService.plainSession(), center: NotificationCenter = .default,
        now: @escaping @Sendable () -> Date = { .now }
    ) {
        let state = OSAllocatedUnfairLock(uncheckedState: State())
        self.state = state
        listening = Listening(center, Self.leaving) {
            state.withLock {
                $0.answer = nil
                $0.clearings += 1
            }
        }
        client = APITransport(baseURL: baseURL, session: session)
        self.auth = auth
        self.baseURL = baseURL
        self.plain = plain
        self.now = now
    }

    /// Without cookies, credentials or a cache on the device: nothing that could tell one person from another, and no
    /// answer while offline.
    public static func plainSession(_ configuration: URLSessionConfiguration = .ephemeral) -> URLSession {
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.waitsForConnectivity = false
        // Slower than this: no ad.
        configuration.timeoutIntervalForRequest = 5
        configuration.timeoutIntervalForResource = 5
        return URLSession(configuration: configuration)
    }

    /// The person may become a paying member on the website meanwhile. On iPhone and iPad also on the way back, for a check
    /// that began behind.
    static var leaving: [Notification.Name] {
        #if os(iOS)
            [UIApplication.didEnterBackgroundNotification, UIApplication.willEnterForegroundNotification]
        #elseif os(macOS)
            [NSApplication.didResignActiveNotification]
        #else
            []
        #endif
    }

    public var wasOn: Bool {
        let moment = now()
        return state.withLock { $0.isOn(at: moment) }
    }

    public func mayHave(_ surface: AdSurface, hidden: Set<String>) -> Bool {
        let moment = now()
        return state.withLock { state in
            guard state.isOn(at: moment) else { return false }
            guard let list = state.lists[surface], moment.timeIntervalSince(list.at) < AdRules.freshFor else { return true }
            return AdRules.pick(from: list.ads, hidden: hidden, now: moment) != nil
        }
    }

    public func check() async -> Bool? {
        let standing = await auth.standing()
        let moment = now()
        let (known, clearings) = state.withLock { state -> (Bool?, Int) in
            // Another person, or the same one signed in or out: read again.
            if state.answer?.standing != standing { state.answer = nil }
            guard let answer = state.answer, moment.timeIntervalSince(answer.at) < AdRules.freshFor else {
                return (nil, state.clearings)
            }
            return (answer.isOn, state.clearings)
        }
        if let known { return known }
        let token: String?
        switch standing {
        case .guest: token = nil
        case .signedIn(let own): token = own
        // Asking without a token would get the answer for people without an account.
        case .noToken: return nil
        }
        let features: UserFeatures? = try? await client.get("/api/me/features", bearerToken: token)
        // Signed in or out while it was asked: the answer is about someone else.
        guard await auth.standing() == standing else { return nil }
        let (isUsed, isOn) = state.withLock { state -> (Bool, Bool?) in
            guard state.clearings == clearings else { return (false, nil) }
            // A check that began later has answered already.
            if let newer = state.answer, newer.standing == standing, newer.at > moment { return (true, newer.isOn) }
            let isOn = features?.isOn(.ads)
            state.answer = isOn.map { Answer(standing: standing, isOn: $0, at: moment) }
            return (true, isOn)
        }
        if isUsed { return isOn }
        // The person left the app meanwhile: ask anew, unless the page no longer waits.
        return Task.isCancelled ? nil : await check()
    }

    public func ads(_ surface: AdSurface, platform: AdPlatform, language: AppLanguage) async -> [SponsorAd] {
        let moment = now()
        let ads = await asked(surface, platform, language)
        if !Task.isCancelled { state.withLock { $0.lists[surface] = (ads, moment) } }
        return ads
    }

    private func asked(_ surface: AdSurface, _ platform: AdPlatform, _ language: AppLanguage) async -> [SponsorAd] {
        let query = [
            URLQueryItem(name: "surface", value: surface.rawValue), URLQueryItem(name: "platform", value: platform.rawValue),
            URLQueryItem(name: "lang", value: language.rawValue),
        ]
        guard let request = request("/api/v1/ads", query: query, language: language),
            let (data, response) = try? await plain.data(for: request),
            (response as? HTTPURLResponse)?.statusCode == 200
        else { return [] }
        return AdRules.read(data)
    }

    public func count(_ message: AdCount) async {
        guard let language = AppLanguage(rawValue: message.language),
            var request = request("/api/v1/ads/count", language: language), let body = try? JSONEncoder().encode(message)
        else { return }
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        _ = try? await plain.data(for: request)
    }

    /// Without `X-AUN-Client`, which names the system's version. The system would add the device's languages and its own
    /// version by itself, so those two headers say only what the query does.
    private func request(_ path: String, query: [URLQueryItem] = [], language: AppLanguage) -> URLRequest? {
        guard let url = SafeInput.resolveSameOrigin(base: baseURL, path: path, query: query) else { return nil }
        var request = URLRequest(url: url)
        request.httpShouldHandleCookies = false
        request.setValue(language.rawValue, forHTTPHeaderField: "Accept-Language")
        request.setValue("aun-apple", forHTTPHeaderField: "User-Agent")
        return request
    }
}

// MARK: - Fixtures

/// An invented sponsor for UI tests and screenshots. `-AUNFixtureAds sponsor|paidBy|own|long|turns|none|off`; without it ads are off.
public struct FixtureAdsService: AdsServicing {
    public enum Mode: String, Sendable {
        case off, none, sponsor, paidBy, own
        /// A sponsor and an address that need two lines.
        case long
        /// Another sponsor each time a page asks.
        case turns

        public static func launched(_ defaults: UserDefaults = .standard) -> Mode {
            defaults.string(forKey: "AUNFixtureAds").flatMap(Mode.init) ?? .off
        }
    }

    private let mode: Mode
    private let asks = OSAllocatedUnfairLock(initialState: 0)

    public init(_ mode: Mode = .off) { self.mode = mode }

    public var wasOn: Bool { mode != .off }
    public func mayHave(_ surface: AdSurface, hidden: Set<String>) -> Bool { ![.off, .none].contains(mode) }
    public func check() async -> Bool? { mode != .off }
    public func count(_ message: AdCount) async {}

    public func ads(_ surface: AdSurface, platform: AdPlatform, language: AppLanguage) async -> [SponsorAd] {
        guard ![.off, .none].contains(mode) else { return [] }
        var ad = Self.ad(mode, language: language)
        let turn = asks.withLock {
            $0 += 1
            return $0
        }
        if mode == .turns {
            ad.id += "-\(turn)"
            ad.sponsor += " \(turn)"
        }
        return [ad]
    }

    /// Ten days in, twenty to go.
    public static func ad(_ mode: Mode = .sponsor, language: AppLanguage) -> SponsorAd {
        let arabic = language == .ar
        let picture = Bundle.module.url(forResource: "ad-well", withExtension: "jpg", subdirectory: "thumbs")
        let domain = mode == .long ? "clean-water-for-villages.dalw.example" : "dalw.example"
        let sponsor =
            switch (mode == .long, arabic) {
            case (false, false): "Dalw Water Trust"
            case (false, true): "أمانة دلو للمياه"
            case (true, false): "Dalw Trust for Drinking Water in Villages"
            case (true, true): "أمانة دلو لتوفير مياه الشرب النظيفة في القرى"
            }
        return SponsorAd(
            id: "adc_" + String(repeating: arabic ? "a" : "e", count: 32),
            sponsor: sponsor, kind: mode == .own ? .own : .sponsor,
            paidBy: mode == .paidBy ? (arabic ? "مؤسسة سقيا" : "Suqya Foundation") : nil,
            headline: arabic ? "ماء نظيف لاثنتي عشرة قرية هذا الشتاء" : "Clean water for 12 villages this winter",
            body: arabic
                ? "تحفر أمانة دلو الآبار وتصلحها، وتنشر كلفة كل بئر."
                : "Dalw drills and repairs wells, and publishes what each one cost.",
            imageURL: picture ?? URL(filePath: "/dev/null"),
            imageAlt: arabic ? "بئر حجرية تحت سقف خشبي" : "A stone well under a wooden roof",
            link: URL(string: "https://\(domain)/wells")!, domain: domain,
            startsAt: .now.addingTimeInterval(-10 * 86_400), endsAt: .now.addingTimeInterval(20 * 86_400))
    }
}
