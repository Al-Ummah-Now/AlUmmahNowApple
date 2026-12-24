import Foundation

/// Made-up figures, items, people and channels for review pictures and UI tests (`-AUNFixtureBoard <state>`); nothing in
/// here comes from a server. The figures are those of the Tools widgets' demo, so both show the same site.
public enum AdminSampleBoard {
    public enum State: String, CaseIterable, Sendable {
        /// A usual day: some things wait, one check is off, as on the real site.
        case usual
        /// Past the budget and a part of the site down.
        case trouble
        /// Nothing waits.
        case quiet
    }

    public static func board(_ language: AppLanguage, state: State = .usual, now: Date = .now) -> AdminBoard {
        let words = Words(arabic: language == .ar, now: now)
        let quiet = state == .quiet
        let decisions = quiet ? [] : words.decisions
        return AdminBoard(
            figures: figures(words, state), decisions: decisions,
            checks: [
                AdminCheck(kind: .videos, state: .off), AdminCheck(kind: .kids, state: .on),
                AdminCheck(kind: .text, state: .on),
            ],
            causes: quiet ? [] : words.causes, jobs: quiet ? [] : words.jobs, people: words.people, channels: words.channels)
    }

    // MARK: Figures

    /// The same days every time: a weekly wave, a slow rise and unevenness.
    private static func wave(_ ago: Int, _ noise: Double, _ seed: Double) -> Double {
        let i = Double(200 - ago)
        let chance = sin(i * 127.1 + seed * 311.7) * 43758.5453
        let uneven = noise * 2 * (chance - chance.rounded(.down) - 0.5)
        let whole = 1 + 0.16 * sin((i + seed) * 2 * .pi / 7) + uneven - 0.006 * Double(ago)
        return max(0.05, whole) * (ago == 0 ? 0.62 : 1)
    }

    private static func days(_ count: Int, _ usual: Double, _ noise: Double, _ seed: Double, _ now: Date) -> AdminDays {
        let today = (now.timeIntervalSince1970 / 86_400).rounded(.down) * 86_400
        return AdminDays(
            start: Date(timeIntervalSince1970: today - Double(count - 1) * 86_400),
            counts: (0..<count).map { (usual * wave(count - 1 - $0, noise, seed)).rounded() })
    }

    private static func shares(_ total: Double, _ parts: KeyValuePairs<String, Double>) -> [AdminShare] {
        parts.map { AdminShare(id: $0.key, amount: total * $0.value) }
    }

    private static func figures(_ words: Words, _ state: State) -> AdminFigures {
        let now = words.now
        let visits = days(181, 2850, 0.13, 2, now)
        let month = visits.last(30).total
        return AdminFigures(
            asOf: now.addingTimeInterval(-40), waiting: .ok(state == .quiet ? [] : words.waiting),
            users: .ok(AdminUserFigures(total: 12_486, joined: days(181, 46, 0.24, 1, now), creators: 214, withoutTier: 6)),
            visits: .ok(
                AdminVisitFigures(
                    visits: visits,
                    sources: shares(
                        month, ["search": 0.42, "direct": 0.22, "social": 0.21, "platform": 0.10, "site": 0.05]),
                    landing: shares(
                        month, ["watch": 0.46, "home": 0.21, "shorts": 0.14, "channel": 0.09, "search": 0.05, "other": 0.05]),
                    devices: shares(month, ["phone": 0.64, "desktop": 0.29, "tablet": 0.07]))),
            views: .ok(words.views(days(181, 14_200, 0.12, 8, now))), costs: .ok(costs(state, now)),
            playback: .ok(playback(now)),
            newsletter: .ok(
                AdminNewsletterFigures(
                    total: 3264, english: 1910, arabic: 1354, joined: days(181, 14, 0.5, 12, now),
                    lastSentAt: now.addingTimeInterval(-4 * 86_400))),
            content: .ok(
                AdminContentFigures(
                    videos: 8412, shorts: 3170, channels: 268, added: days(181, 30, 0.5, 9, now),
                    storageBytes: 41_700_000_000_000)),
            site: .ok(words.site(state)), live: .ok(words.live(state)), jobs: .ok(jobs(state, now)))
    }

    private static func costs(_ state: State, _ now: Date) -> AdminCostFigures {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let day = calendar.component(.day, from: now)
        let length = calendar.range(of: .day, in: .month, for: now)?.count ?? 30
        let dear = state == .trouble ? 2.1 : 1
        var spent = days(day, 8.6, 0.3, 3, now)
        spent.counts = (1...day).map { date in
            let usual = date == 1 ? 21.4 : 8.6 * wave(day - date, 0.3, 3)
            return (usual * dear * 100).rounded() / 100
        }
        let total = spent.total
        return AdminCostFigures(
            days: spent, monthToDate: total, projected: total + (Double(length - day) + 0.4) * 9.6 * dear, budget: 500,
            vendors: shares(total, ["cloudflare": 0.52, "bunny": 0.27, "fixed": 0.13, "deepl": 0.06, "resend": 0.02]),
            meters: [
                AdminMeter(id: "workers_requests", used: 8.31e6, included: 1e7),
                AdminMeter(id: "queues_operations", used: 6.4e5, included: 1e6),
                AdminMeter(id: "do_requests", used: state == .trouble ? 1.31e6 : 5.9e5, included: 1e6),
                AdminMeter(id: "workers_cpu_ms", used: 1.24e7, included: 3e7),
                AdminMeter(id: "kv_writes", used: 3.7e5, included: 1e6),
            ])
    }

    private static func playback(_ now: Date) -> AdminPlaybackFigures {
        let plays = days(181, 9400, 0.15, 5, now)
        return AdminPlaybackFigures(
            plays: plays, errors: days(181, 21, 0.5, 6, now), watchSeconds: plays.last(7).total * 262, startSeconds: 1.18,
            startSecondsBefore: 1.38, buffering: 0.0042, neverStarted: 58)
    }

    private static func jobs(_ state: State, _ now: Date) -> AdminJobFigures {
        let quiet = state == .quiet
        let done = (0..<24).map { (58 * wave(23 - $0 + 1, 0.45, 11)).rounded() }
        var failed = [Double](repeating: 0, count: 24)
        (failed[6], failed[13], failed[20]) = (1, 2, state == .trouble ? 9 : 3)
        return AdminJobFigures(
            running: quiet ? 0 : 4, queued: quiet ? 0 : 27, waiting: quiet ? 0 : 3,
            failed: quiet ? 0 : 2, done: done, failedByHour: failed,
            pipelines: quiet
                ? []
                : [
                    AdminPipeline(id: "media", running: 2, queued: 14, failed: 1),
                    AdminPipeline(id: "captions", running: 1, queued: 9, failed: 0),
                    AdminPipeline(id: "imports", running: 1, queued: 3, failed: 1),
                    AdminPipeline(id: "mail", running: 0, queued: 1, failed: 0),
                ])
    }
}
