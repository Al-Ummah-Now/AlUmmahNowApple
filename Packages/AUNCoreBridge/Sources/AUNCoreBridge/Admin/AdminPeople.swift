import Foundation

/// A user of the site, as the user list and their own page have it.
public final class AdminPerson: Sendable, Identifiable {
    public let id: String
    public let name: String
    public let handle: String?
    public let email: String?
    public let joined: Date?
    /// The name of their tier; nil without one.
    public let tier: String?
    public let tierID: String?
    public let isBanned: Bool
    public let warnings: Int
    /// Only of one person; nil in lists.
    public let whole: Whole?

    public struct Whole: Sendable {
        public var banReason: String?
        public var videos: Int
        public var comments: Int
        public var channels: [AdminChannel]
        /// The language their emails are written in; nil when they never chose one.
        public var emailLanguage: AppLanguage?
    }

    init(
        id: String, name: String, handle: String?, email: String?, joined: Date?, tier: String?, tierID: String? = nil,
        isBanned: Bool = false, warnings: Int = 0, whole: Whole? = nil
    ) {
        self.id = id
        self.name = name
        self.handle = handle
        self.email = email
        self.joined = joined
        self.tier = tier
        self.tierID = tierID
        self.isBanned = isBanned
        self.warnings = warnings
        self.whole = whole
    }
}

/// A channel, as the channel list and its own page have it.
public final class AdminChannel: Sendable, Identifiable {
    public struct Owner: Sendable, Identifiable {
        public var id: String
        public var name: String
        public var email: String?
    }

    public let id: String
    public let name: String
    public let handle: String?
    public let subscribers: Int
    public let views: Int
    public let isVerified: Bool
    public let isSuspended: Bool
    public let isPrivate: Bool
    public let openReports: Int
    public let created: Date?
    /// Only of one channel; nil in lists.
    public let videos: Int?
    public let owner: Owner?
    public let suspensionReason: String?

    init(
        id: String, name: String, handle: String?, subscribers: Int, views: Int, isVerified: Bool = false,
        isSuspended: Bool = false, isPrivate: Bool = false, openReports: Int = 0, created: Date?, videos: Int? = nil,
        owner: Owner? = nil, suspensionReason: String? = nil
    ) {
        self.id = id
        self.name = name
        self.handle = handle
        self.subscribers = subscribers
        self.views = views
        self.isVerified = isVerified
        self.isSuspended = isSuspended
        self.isPrivate = isPrivate
        self.openReports = openReports
        self.created = created
        self.videos = videos
        self.owner = owner
        self.suspensionReason = suspensionReason
    }
}

public struct AdminFound<Item: Sendable>: Sendable {
    public var items: [Item]
    /// How many there are, listed or not.
    public var total: Int
}

/// What can be done to a person or a channel from here. Deleting, moving and payments stay on the web.
public enum AdminAccountAction: String, CaseIterable, Sendable {
    case warn, tier, ban, unban
    case verify, unverify, suspend, restore

    /// What it needs before it is sent.
    public enum Need: Sendable { case nothing, always, ifWanted }

    /// Words for the record; the person never sees them.
    public var text: Need {
        switch self {
        case .verify, .unverify: .always
        case .warn, .tier, .ban, .suspend: .ifWanted
        case .unban, .restore: .nothing
        }
    }

    /// Whether one of several has to be chosen: a reason, a tier or a kind of label.
    public var isChosen: Bool { self == .warn || self == .tier || self == .verify }
}

/// One of the things to choose from.
public struct AdminChoice: Sendable, Identifiable, Equatable {
    public var id: String
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// Finds people and channels, and changes what the web admin changes on their pages.
public protocol AdminPeopleServicing: Sendable {
    /// The newest without a text to look for.
    func people(_ text: String, _ language: AppLanguage) async throws -> AdminFound<AdminPerson>
    func channels(_ text: String, _ language: AppLanguage) async throws -> AdminFound<AdminChannel>
    func person(_ id: String, _ language: AppLanguage) async throws -> AdminPerson
    func channel(_ id: String, _ language: AppLanguage) async throws -> AdminChannel
    /// The site's tiers, lowest first.
    func tiers(_ language: AppLanguage) async throws -> [AdminChoice]
    /// `email` is the language a warning's email is written in.
    func change(
        _ action: AdminAccountAction, _ id: String, choice: String?, text: String?, email: AppLanguage
    ) async throws -> AdminDecisionOutcome
}

extension AdminAccountAction {
    /// The reasons a warning can have, and the kinds of the verified label, as admin-api checks them. Named in the strings
    /// as `admin.why.reports.<reason>` and `admin.channel.kind.<kind>`.
    public static let warningReasons = ["inappropriate", "spam", "harassment", "copyright", "misinformation", "other"]
    public static let labelKinds = ["scholar", "institution"]
}
