import AUNCoreBridge
import AUNDesign
import Foundation

/// The numbers in the widget gallery, before a widget belongs to anyone. The channel and the videos are named as samples,
/// so nobody takes them for their own.
public enum WidgetSamples {
    public static func snapshot(
        language: AppLanguage = .device(), themeID: String = FanousThemeID.fallback.rawValue, onAir: Bool = true,
        now: Date = Date()
    ) -> WidgetSnapshot {
        let l10n = L10n(language)
        return WidgetSnapshot(
            status: .signedIn, language: language, themeID: themeID, host: AppLink.hosts.sorted().first ?? "",
            currentChannelID: "sample",
            channels: [channel(l10n, onAir: onAir, now: now)])
    }

    static func channel(_ l10n: L10n, onAir: Bool, now: Date) -> WidgetChannel {
        let views = [12_300, 9_800, 7_400, 5_200, 3_100]
        let videos = views.enumerated().map { index, count in
            WidgetVideo(
                id: "sample-\(index + 1)",
                title: l10n("widget.sample.video", DisplayFormat.number(index + 1, l10n.language)), views: count)
        }
        var latest = videos[1]
        latest.likes = 640
        latest.comments = 87
        latest.published = now.addingTimeInterval(-3 * 86400)
        let total = days(now: now).suffix(28).reduce(0) { $0 + $1.views }
        let countries = [("EG", 0.31), ("SA", 0.22), ("GB", 0.14), ("ID", 0.11), ("US", 0.08), ("other", 0.14)]
        let devices = [("phone", 0.63), ("desktop", 0.21), ("tv", 0.1), ("tablet", 0.06)]
        let audience = WidgetAudience(
            readAt: now, totalViews: total, countries: countries.map { row($0, total) }, devices: devices.map { row($0, total) })
        let title = l10n("widget.sample.stream")
        let tomorrow = Calendar.current.startOfDay(for: now).addingTimeInterval((24 + 19) * 3600)
        return WidgetChannel(
            id: "sample", name: l10n("widget.sample.channel"),
            days: WidgetDays(readAt: now, subscribers: 12_345, videos: 120, averageViews: 4_200, days: days(now: now)),
            latest: WidgetLatest(readAt: now, video: latest),
            top: Dictionary(
                uniqueKeysWithValues: WidgetNeed.periods.map { ($0.rawValue, WidgetTop(readAt: now, videos: videos)) }),
            audience: Dictionary(uniqueKeysWithValues: WidgetNeed.periods.map { ($0.rawValue, audience) }),
            live: WidgetLive(
                readAt: now,
                onAir: onAir ? .init(title: title, viewers: 1_234, startedAt: now.addingTimeInterval(-47 * 60)) : nil,
                upcoming: (0..<3).map { .init(title: title, starts: tomorrow.addingTimeInterval(Double($0) * 7 * 86400)) }))
    }

    private static func row(_ group: (String, Double), _ total: Int) -> AudienceStats.Row {
        AudienceStats.Row(key: group.0, views: Int(Double(total) * group.1), share: group.1)
    }

    /// Half a year of days with a weekly rhythm and a slow rise, the same on every device.
    static func days(now: Date) -> [WidgetDay] {
        let count = AnalyticsRange.days90.rawValue * 2
        let first = WidgetReader.lastDays(count, now: now).start
        return (0..<count).map { index in
            let day = Double(index)
            let shape = 1 + 0.22 * sin(day * 2 * .pi / 7) + 0.12 * sin(day * 1.7) + 0.07 * cos(day * 3.1)
            let part = index == count - 1 ? 0.45 : 1
            let views = (900 + day * 4) * shape * part
            return WidgetDay(
                // The wire form of a day, as the server sends it.
                // swiftlint:disable:next display_format
                date: first.addingTimeInterval(day * 86400).formatted(.iso8601.year().month().day()), views: Int(views),
                subscribers: Int(views / 75), watchTime: views * (170 + 20 * sin(day / 9)))
        }
    }
}
