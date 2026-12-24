import Foundation

/// The site's automatic checks and how each is set.
public protocol AdminCheckServicing: Sendable {
    func checks() async throws -> [AdminCheck]
    /// Sets one for the whole site and gives it back as the server has it now.
    func set(_ kind: AdminCheck.Kind, _ state: AdminCheck.State) async throws -> AdminCheck
}

public struct NativeAdminChecks: AdminCheckServicing {
    private let adminAPI: URL
    private let http: AdminHTTP

    public init(adminAPI: URL, accounts: any AccountServicing, session: URLSession = PrivateMediaSession.shared) {
        self.adminAPI = adminAPI
        http = AdminHTTP(accounts: accounts, session: session)
    }

    /// Those this account may read; an error when none of them can be.
    public func checks() async throws -> [AdminCheck] {
        var found: [AdminCheck] = []
        var failure: (any Error)?
        for kind in AdminCheck.Kind.allCases {
            do { found.append(try await check(kind)) } catch CoreError.forbidden, ReviewError.notStaff {
                continue
            } catch { failure = error }
        }
        if found.isEmpty, let failure { throw failure }
        return found
    }

    private static func path(_ kind: AdminCheck.Kind) -> String {
        switch kind {
        case .videos: "/api/review/settings"
        case .kids: "/api/review/kids/settings"
        case .text: "/api/moderation/ai/config"
        }
    }

    struct Videos: Decodable, Sendable {
        struct Settings: Decodable, Sendable { let mode: String }
        let settings: Settings
        let allowedHere: Bool?
    }

    struct Kids: Decodable, Sendable {
        struct Config: Decodable, Sendable { let enabled: Bool }
        let config: Config
    }

    struct Text: Decodable, Sendable {
        struct Policy: Decodable, Sendable { let mode: String? }
        let enabled: Bool
        let policies: [String: Policy]?
    }

    private func check(_ kind: AdminCheck.Kind) async throws -> AdminCheck {
        let data = try await http.send("GET", adminAPI, Self.path(kind))
        switch kind {
        case .videos:
            let found = try AdminHTTP.decode(Videos.self, data)
            // Some environments never run it, whatever the setting says.
            let isAllowed = found.allowedHere != false
            return AdminCheck(
                kind: kind, state: isAllowed ? Self.modes.first { $0.1 == found.settings.mode }?.0 ?? .off : .off,
                isAllowedHere: isAllowed)
        case .kids:
            return AdminCheck(kind: kind, state: try AdminHTTP.decode(Kids.self, data).config.enabled ? .on : .off)
        case .text:
            let found = try AdminHTTP.decode(Text.self, data)
            // Whether it hides or only lists is set for each reason, on the web.
            let hides = (found.policies ?? [:]).values.contains { $0.mode == "enforce" }
            let running = hides ? AdminCheck.State.on : .recording
            return AdminCheck(kind: kind, state: found.enabled ? running : .off, states: [.off, running])
        }
    }

    private static let modes: [(AdminCheck.State, String)] = [
        (.off, "off"), (.recording, "shadow"), (.narrow, "enforce_nsfw"), (.on, "enforce"),
    ]

    public func set(_ kind: AdminCheck.Kind, _ state: AdminCheck.State) async throws -> AdminCheck {
        let body: [String: Any] =
            kind == .videos
            ? ["mode": Self.modes.first { $0.0 == state }?.1 ?? "off"] : ["enabled": state != .off]
        _ = try await http.send("PUT", adminAPI, Self.path(kind), body: body)
        return try await check(kind)
    }
}
