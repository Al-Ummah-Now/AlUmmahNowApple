import Foundation

/// The answer of `GET /api/widgets/summary?<sections>` (admin-api `lib/widgets-sections.ts`). A section that is not in the
/// answer, or that this version cannot read, is unavailable: one of them never takes the others with it.
struct AdminSummary: Decodable {
    struct Section<Value: Decodable & Sendable>: Decodable {
        let part: AdminPart<Value>
        let asOf: Date?

        private enum Keys: String, CodingKey { case state, asOf }

        init(from decoder: any Decoder) throws {
            let box = try decoder.container(keyedBy: Keys.self)
            asOf = try? box.decodeIfPresent(Date.self, forKey: .asOf)
            switch try box.decode(String.self, forKey: .state) {
            case "ok":
                do {
                    part = .ok(try Value(from: decoder))
                } catch {
                    UnreadableAnswers.note(Value.self, error)
                    part = .unavailable
                }
            case "forbidden": part = .forbidden
            default: part = .unavailable
            }
        }
    }

    struct Day: Decodable {
        let day: String
        let count: Double
    }

    struct Compared: Decodable {
        let count: Double
        let previous: Double

        var change: Double? { previous > 0 ? count / previous - 1 : nil }
    }

    struct Part: Decodable {
        let key: String
        let count: Double
    }

    struct Attention: Decodable {
        struct Row: Decodable {
            let kind: String
            let count: Int
            let more: Bool?
            /// As the queue's own table writes it: one that cannot be read must not hide what waits.
            let oldest: String?
            let overdue: Int?
        }
        let rows: [Row]
    }

    struct Users: Decodable {
        struct Creators: Decodable {
            let total: Int
            let needsTier: Int
        }
        let total: Int
        let days: Int
        let daily: [Day]
        let compared: Compared
        let creators: Creators?
    }

    struct Visits: Decodable {
        let days: Int
        let compared: Compared
        let daily: [Day]
        let sources: [Part]
        let landing: [Part]
        let devices: [Part]
    }

    struct Videos: Decodable {
        struct Video: Decodable {
            let id: String
            let title: String
            let views: Int
            let compared: Compared
        }
        let days: Int
        let compared: Compared
        let daily: [Day]
        let videos: [Video]
    }

    struct Costs: Decodable {
        struct Spent: Decodable {
            let day: String
            let usd: Double
        }
        struct Vendor: Decodable {
            let vendor: String
            let mtd: Double
        }
        let mtd: Double
        let projected: Double
        let budget: Double?
        let daily: [Spent]
        let vendors: [Vendor]
    }

    struct Cloud: Decodable {
        struct Meter: Decodable {
            let key: String
            let used: Double
            let included: Double
        }
        let meters: [Meter]
    }

    struct Playback: Decodable {
        struct Totals: Decodable {
            let plays: Double
            let watchMs: Double
            let startMs: Double?
            let buffering: Double?
            let errors: Double
            let failures: Int
        }
        struct Played: Decodable {
            let day: String
            let plays: Double
            let errors: Double
        }
        let days: Int
        let now: Totals
        let full: Totals
        let previous: Totals
        let daily: [Played]
    }

    struct Content: Decodable {
        struct Added: Decodable {
            let day: String
            let videos: Double
            let shorts: Double
        }
        struct Storage: Decodable { let bytes: Int64 }
        let videos: Int
        let shorts: Int
        let channels: Int
        let days: Int
        let daily: [Added]
        let compared: Compared
        let storage: Storage?
    }

    struct Newsletter: Decodable {
        struct Languages: Decodable {
            let en: Int
            let ar: Int
        }
        let total: Int
        let languages: Languages
        let days: Int
        let daily: [Day]
        let compared: Compared
        let lastSentAt: Date?
    }

    struct Health: Decodable {
        struct Component: Decodable {
            let id: String
            let en: String
            let ar: String
            let state: String
            let latencyMs: Double?
        }
        struct Incident: Decodable {
            let en: String
            let ar: String
            let status: String
            let startsAt: Date
        }
        struct Measured: Decodable { let uptime: Double? }
        let components: [Component]
        let incidents: [Incident]
        let uptime: Double?
        let daily: [Measured]
    }

    struct Live: Decodable {
        struct Now: Decodable {
            let title: String?
            let startedAt: Double
            let viewers: Int?
            let peak: Int
        }
        struct Next: Decodable {
            let title: String
            let at: Double
        }
        struct Last: Decodable {
            let title: String?
            let startedAt: Double
            let endedAt: Double
            let peak: Int
        }
        let now: [Now]
        let live: Int
        let next: [Next]
        let last: [Last]
    }

    struct Jobs: Decodable {
        struct Hour: Decodable {
            let succeeded: Double
            let failed: Double
        }
        struct Pipeline: Decodable {
            let id: String
            let running: Int
            let queued: Int
            let failed: Int
        }
        let running: Int
        let queued: Int
        let waiting: Int
        let failed: Int
        let hours: [Hour]
        let pipelines: [Pipeline]
    }

    let attention: Section<Attention>?
    let users: Section<Users>?
    let visits: Section<Visits>?
    let videos: Section<Videos>?
    let costs: Section<Costs>?
    let cloud: Section<Cloud>?
    let playback: Section<Playback>?
    let content: Section<Content>?
    let newsletter: Section<Newsletter>?
    let health: Section<Health>?
    let live: Section<Live>?
    let jobs: Section<Jobs>?
}

extension AdminPart {
    func map<Other: Sendable>(_ change: (Value) -> Other) -> AdminPart<Other> {
        switch self {
        case .ok(let value): .ok(change(value))
        case .forbidden: .forbidden
        case .unavailable: .unavailable
        }
    }
}

extension AdminSummary.Section {
    /// The section in the app's own words; one that was not asked for is unavailable.
    static func read<Other: Sendable>(_ section: Self?, _ change: (Value) -> Other) -> AdminPart<Other> {
        section?.part.map(change) ?? .unavailable
    }
}

extension AdminSummary {
    /// `before` is the same section over 90 days: its days replace the shorter ones, so a period has the one before it.
    func figures(_ language: AppLanguage, before: AdminSummary? = nil, now: Date = .now) -> AdminFigures {
        let arabic = language == .ar
        let asOf =
            [
                attention?.asOf, users?.asOf, visits?.asOf, videos?.asOf, costs?.asOf, playback?.asOf, content?.asOf,
                newsletter?.asOf, health?.asOf, live?.asOf, jobs?.asOf,
            ].compactMap { $0 }.max() ?? now
        return AdminFigures(
            asOf: min(asOf, now),
            waiting: Section.read(attention) { $0.rows.compactMap(Self.waiting) },
            users: Section.read(users) {
                AdminUserFigures(
                    total: $0.total, joined: Self.days($0.daily, $0.compared, $0.days), creators: $0.creators?.total,
                    withoutTier: $0.creators?.needsTier)
            },
            visits: Section.read(visits) {
                AdminVisitFigures(
                    visits: Self.days(before?.visits?.part.value?.daily ?? $0.daily, $0.compared, $0.days),
                    sources: Self.sources($0.sources), landing: Self.shares($0.landing), devices: Self.shares($0.devices))
            },
            views: Section.read(videos) {
                AdminViewFigures(
                    views: Self.days(before?.videos?.part.value?.daily ?? $0.daily, $0.compared, $0.days),
                    top: $0.videos.map {
                        AdminTopVideo(id: $0.id, title: $0.title, views: $0.views, change: $0.compared.change)
                    })
            },
            costs: Section.read(costs) { Self.costs($0, cloud?.part.value?.meters ?? []) },
            playback: Section.read(playback) { Self.playback($0, before: before?.playback?.part.value) },
            newsletter: Section.read(newsletter) {
                AdminNewsletterFigures(
                    total: $0.total, english: $0.languages.en, arabic: $0.languages.ar,
                    joined: Self.days($0.daily, $0.compared, $0.days), lastSentAt: $0.lastSentAt)
            },
            content: Section.read(content) {
                AdminContentFigures(
                    videos: $0.videos, shorts: $0.shorts, channels: $0.channels,
                    added: Self.days($0.daily.map { Day(day: $0.day, count: $0.videos + $0.shorts) }, $0.compared, $0.days),
                    storageBytes: $0.storage?.bytes)
            },
            site: Section.read(health) { Self.site($0, arabic: arabic) }, live: Section.read(live) { Self.live($0) },
            jobs: Section.read(jobs) {
                AdminJobFigures(
                    running: $0.running, queued: $0.queued, waiting: $0.waiting, failed: $0.failed,
                    done: $0.hours.map(\.succeeded), failedByHour: $0.hours.map(\.failed),
                    pipelines: $0.pipelines.map {
                        AdminPipeline(id: $0.id, running: $0.running, queued: $0.queued, failed: $0.failed)
                    })
            })
    }

    private static let kinds: [String: AdminWaiting.Kind] = [
        "reviews": .reviews, "appeals": .appeals, "kids": .kids, "reports": .reports, "signals": .signals,
        "tiers": .access, "approvals": .approvals, "contact": .contact, "categories": .categories, "errors": .errors,
        "jobs": .jobs,
    ]

    /// Nil for a queue this version has no page for.
    private static func waiting(_ row: Attention.Row) -> AdminWaiting? {
        kinds[row.kind].map {
            AdminWaiting(
                kind: $0, count: row.count, oldest: row.oldest.flatMap(AdminHTTP.date), overdue: row.overdue ?? 0,
                hasMore: row.more ?? false)
        }
    }

    /// `period` is how many days the comparison is of; `daily` can hold more than those.
    private static func days(_ daily: [Day], _ compared: Compared, _ period: Int) -> AdminDays {
        AdminDays(
            start: start(daily.first?.day), counts: daily.map(\.count),
            changes: compared.change.map { [period: $0] } ?? [:])
    }

    /// Midnight UTC of `2026-12-24`.
    private static func start(_ day: String?) -> Date {
        day.flatMap { ISO8601DateFormatter().date(from: "\($0)T00:00:00Z") } ?? Date(timeIntervalSince1970: 0)
    }

    private static func shares(_ parts: [Part]) -> [AdminShare] { parts.map { AdminShare(id: $0.key, amount: $0.count) } }

    /// The server names each engine and network ("search:google", "social:x"); staff see each group once, the largest first.
    private static func sources(_ parts: [Part]) -> [AdminShare] {
        Dictionary(grouping: parts) { source($0.key) }
            .map { AdminShare(id: $0.key, amount: $0.value.reduce(0) { $0 + $1.count }) }
            .sorted { ($1.amount, $0.id) < ($0.amount, $1.id) }
    }

    private static func source(_ key: String) -> String {
        if key == "search:ai" { return "ai" }
        let group = String(key.prefix { $0 != ":" })
        return ["search", "social", "direct", "platform", "ai"].contains(group) ? group : "site"
    }

    private static func costs(_ costs: Costs, _ meters: [Cloud.Meter]) -> AdminCostFigures {
        AdminCostFigures(
            days: AdminDays(start: start(costs.daily.first?.day), counts: costs.daily.map(\.usd)),
            monthToDate: costs.mtd, projected: costs.projected, budget: costs.budget.flatMap { $0 > 0 ? $0 : nil },
            vendors: costs.vendors.map { AdminShare(id: $0.vendor, amount: $0.mtd) },
            meters: meters.filter { $0.included > 0 }.map { AdminMeter(id: $0.key, used: $0.used, included: $0.included) })
    }

    private static func playback(_ playback: Playback, before: Playback?) -> AdminPlaybackFigures {
        let daily = before?.daily ?? playback.daily
        func compared(_ value: KeyPath<Playback.Totals, Double>) -> Compared {
            Compared(count: playback.full[keyPath: value], previous: playback.previous[keyPath: value])
        }
        return AdminPlaybackFigures(
            plays: days(daily.map { Day(day: $0.day, count: $0.plays) }, compared(\.plays), playback.days),
            errors: days(daily.map { Day(day: $0.day, count: $0.errors) }, compared(\.errors), playback.days),
            watchSeconds: playback.now.watchMs / 1000, startSeconds: playback.now.startMs.map { $0 / 1000 },
            startSecondsBefore: playback.previous.startMs.map { $0 / 1000 }, buffering: playback.now.buffering,
            neverStarted: playback.now.failures)
    }

    private static func site(_ health: Health, arabic: Bool) -> AdminSiteFigures {
        AdminSiteFigures(
            parts: health.components.map {
                // A state this version does not know is no reason to call a part whole.
                AdminSitePart(
                    id: $0.id, name: arabic ? $0.ar : $0.en, health: AdminHealth(rawValue: $0.state) ?? .degraded,
                    milliseconds: $0.latencyMs.map { Int($0.rounded()) })
            },
            uptime: health.uptime, days: health.daily.map(\.uptime),
            incidents: health.incidents.enumerated().map {
                AdminIncident(
                    id: "incident-\($0)", title: arabic ? $1.ar : $1.en, status: $1.status, startedAt: $1.startsAt)
            })
    }

    private static func live(_ live: Live) -> AdminLiveFigures {
        func date(_ milliseconds: Double) -> Date { Date(timeIntervalSince1970: milliseconds / 1000) }
        return AdminLiveFigures(
            onAir: live.now.enumerated().map {
                AdminStream(id: "now-\($0)", title: $1.title, startedAt: date($1.startedAt), viewers: $1.viewers, peak: $1.peak)
            }, total: live.live,
            next: live.next.enumerated().map {
                AdminStream(id: "next-\($0)", title: $1.title, startedAt: date($1.at), viewers: nil, peak: 0)
            },
            finished: live.last.enumerated().map {
                AdminStream(
                    id: "last-\($0)", title: $1.title, startedAt: date($1.startedAt), viewers: nil, peak: $1.peak,
                    endedAt: date($1.endedAt))
            })
    }
}
