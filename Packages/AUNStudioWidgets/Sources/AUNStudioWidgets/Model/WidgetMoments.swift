import Foundation

/// When a widget has to be drawn again although nothing new was read.
public enum WidgetMoments {
    public static func dates(_ need: WidgetNeed, snapshot: WidgetSnapshot?, now: Date, calendar: Calendar = .current) -> [Date] {
        guard let snapshot, let channel = snapshot.channel(need.channelID), let readAt = channel.readAt(need) else {
            return [now]
        }
        var dates = [now, readAt.addingTimeInterval(snapshot.frequency.oldAfter + 1)]
        // The time gets its day at midnight here, and "Today" becomes a date at the end of the UTC day.
        if let midnight = calendar.dateInterval(of: .day, for: now)?.end { dates.append(midnight) }
        if let last = channel.days?.days.last?.start { dates.append(last.addingTimeInterval(24 * 3600)) }
        if need.kind == .live, let live = channel.live {
            dates.append(live.readAt.addingTimeInterval(WidgetLive.currentFor))
            dates += live.upcoming.map(\.starts)
        }
        return Set(dates.filter { $0 >= now }).sorted()
    }
}
