import Foundation

public struct FixtureEventsService: EventsServicing {
    public var eventCalendarEnabled: Bool

    public init(eventCalendarEnabled: Bool = false) {
        self.eventCalendarEnabled = eventCalendarEnabled
    }

    public func viewerFeatures() async throws -> UserFeatures {
        eventCalendarEnabled ? UserFeatures(on: [.eventCalendar, .live]) : .none
    }

    public func upcomingEvents(kind: String? = nil, eventType: String? = nil) async throws -> [CalendarEvent] {
        guard eventCalendarEnabled else { throw CoreError.featureOff }
        let items = [
            CalendarEvent(
                streamId: "str_halqa_1", channelId: "ch_manar", channelName: "Al-Manar",
                channelNameAr: "المنار", channelHandle: "almanar",
                title: "Weekly Tafsir Halqa", kind: "live", eventType: "halqa",
                status: "scheduled", scheduledStartAt: "2026-11-28T19:00:00Z", watchPath: "/live/str_halqa_1")
        ]
        return FixtureLongPages.events(items).filter { item in
            let matchesKind = kind == nil || kind?.isEmpty == true || item.kind == kind
            let matchesType = eventType == nil || eventType?.isEmpty == true || item.eventType == eventType
            return matchesKind && matchesType
        }
    }
}

public struct NoopAppPushService: AppPushRegistering {
    public init() {}
    public func register(_ registration: AppPushRegistration) async throws {}
    public func unregister(installID: String, bearerToken: String? = nil) async throws {}
}
