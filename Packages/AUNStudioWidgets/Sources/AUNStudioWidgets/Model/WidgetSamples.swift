import AUNCoreBridge
import AUNDesign
import Foundation

/// The numbers in the widget gallery, before a widget belongs to anyone. The channel and the videos are named as samples,
/// so nobody takes them for their own.
public enum WidgetSamples {
    /// One channel, or two with different numbers.
    public static func snapshot(
        language: AppLanguage = .device(), themeID: String = FanousThemeID.fallback.rawValue, onAir: Bool = true,
        several: Bool = false, now: Date = Date()
    ) -> WidgetSnapshot {
        let l10n = L10n(language)
        var channels = [channel(l10n, onAir: onAir, now: now)]
        if several { channels.append(channel(l10n, isSecond: true, onAir: false, now: now)) }
        return WidgetSnapshot(
            status: .signedIn, language: language, themeID: themeID, host: AppLink.hosts.sorted().first ?? "",
            currentChannelID: "sample",
            channels: channels)
    }

    static func channel(_ l10n: L10n, isSecond: Bool = false, onAir: Bool, now: Date) -> WidgetChannel {
        // The second channel is younger and grows faster.
        let days = isSecond ? days(from: 90, rise: 3.1, phase: 2, now: now) : days(now: now)
        let id = isSecond ? "sample-second" : "sample"
        // The parts of each period's own views, so no widget contradicts another.
        func total(_ period: AnalyticsRange) -> Int { days.suffix(period.rawValue).reduce(0) { $0 + $1.views } }
        func video(_ number: Int, views: Int) -> WidgetVideo {
            WidgetVideo(
                id: "\(id)-\(number)", title: l10n("widget.sample.video", DisplayFormat.number(number, l10n.language)),
                views: views)
        }
        func top(_ period: AnalyticsRange) -> WidgetTop {
            let shares = [0.285, 0.227, 0.171, 0.12, 0.072]
            return WidgetTop(
                readAt: now,
                videos: shares.enumerated().map { video($0 + 1, views: Int(Double(total(period)) * $1)) })
        }
        func audience(_ period: AnalyticsRange) -> WidgetAudience {
            let countries = [("EG", 0.31), ("SA", 0.22), ("GB", 0.14), ("ID", 0.11), ("US", 0.08), ("other", 0.14)]
            let devices = [("phone", 0.63), ("desktop", 0.21), ("tv", 0.1), ("tablet", 0.06)]
            let views = total(period)
            return WidgetAudience(
                readAt: now, totalViews: views, countries: countries.map { row($0, views) },
                devices: devices.map { row($0, views) })
        }
        var latest = video(2, views: isSecond ? 2_150 : 9_800)
        latest.likes = isSecond ? 210 : 640
        latest.comments = isSecond ? 34 : 87
        latest.published = now.addingTimeInterval(-3 * 86400)
        let title = l10n("widget.sample.stream")
        let tomorrow = Calendar.current.startOfDay(for: now).addingTimeInterval((24 + 19) * 3600)
        return WidgetChannel(
            id: id, name: l10n(isSecond ? "widget.sample.channel.second" : "widget.sample.channel"),
            days: WidgetDays(
                readAt: now, subscribers: isSecond ? 1_860 : 12_345, videos: isSecond ? 31 : 120,
                averageViews: isSecond ? 1_300 : 4_200, days: days),
            latest: WidgetLatest(readAt: now, video: latest),
            top: Dictionary(uniqueKeysWithValues: WidgetNeed.periods.map { ($0.rawValue, top($0)) }),
            audience: Dictionary(uniqueKeysWithValues: WidgetNeed.periods.map { ($0.rawValue, audience($0)) }),
            live: WidgetLive(
                readAt: now,
                onAir: onAir ? .init(title: title, viewers: 1_234, startedAt: now.addingTimeInterval(-47 * 60)) : nil,
                upcoming: (0..<3).map { .init(title: title, starts: tomorrow.addingTimeInterval(Double($0) * 7 * 86400)) }))
    }

    private static func row(_ group: (String, Double), _ total: Int) -> AudienceStats.Row {
        AudienceStats.Row(key: group.0, views: Int(Double(total) * group.1), share: group.1)
    }

    /// Half a year of days with a weekly rhythm and a slow rise, the same on every device.
    static func days(from start: Double = 900, rise: Double = 4, phase: Double = 0, now: Date) -> [WidgetDay] {
        let count = AnalyticsRange.days90.rawValue * 2
        let first = WidgetReader.lastDays(count, now: now).start
        return (0..<count).map { index in
            let day = Double(index)
            let shape = 1 + 0.22 * sin(day * 2 * .pi / 7 + phase) + 0.12 * sin(day * 1.7) + 0.07 * cos(day * 3.1)
            let part = index == count - 1 ? 0.45 : 1
            let views = (start + day * rise) * shape * part
            return WidgetDay(
                // The wire form of a day, as the server sends it.
                // swiftlint:disable:next display_format
                date: first.addingTimeInterval(day * 86400).formatted(.iso8601.year().month().day()), views: Int(views),
                subscribers: Int(views / 75), watchTime: views * (170 + 20 * sin(day / 9)))
        }
    }
}
