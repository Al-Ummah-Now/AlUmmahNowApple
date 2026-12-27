import Foundation
import Testing

@testable import AUNCoreBridge

struct NotificationsAndEventsTests {
    private let base = URL(string: "https://videos.api.qa.alummahnow.net")!

    private struct StaticAuth: AuthSessionProviding {
        func accessToken() async throws -> String? { "tok_e22" }
    }

    @Test func studioBadgeMatchesUnreadInboxBeforeAndAfterOpening() async throws {
        let service = StudioServices.fixtures(signedIn: true).notifications
        let initial = try await service.badge()
        let (items, counts) = try await service.list(limit: 20)
        #expect(initial == counts)
        #expect(counts.unreadCount == 2)
        #expect(counts.unreadCount == items.filter { !$0.isRead }.count)
        let (opened, _) = try await service.markSeen(ids: items.map(\.id))
        #expect(opened.unseenCount == 0)
        #expect(opened.unreadCount == counts.unreadCount)
        let (_, pageCounts) = try await service.list(limit: 1)
        #expect(pageCounts == opened)
        let cleared = try await service.markAllRead()
        let (readItems, readCounts) = try await service.list(limit: 20)
        #expect(cleared == readCounts)
        #expect(cleared.unreadCount == 0)
        #expect(readItems.allSatisfy { $0.isRead })
    }

    @Test func notificationBadgeFallsBackAndMarksSeen() async throws {
        let quietReply =
            #"{"success":true,"result":{"quietHours":{"enabled":true,"timezone":"Asia/Riyadh","#
            + #""startMinute":1320,"endMinute":360,"prayerQuietEnabled":true,"#
            + #""prayerWindows":[{"startMinute":300,"endMinute":325}]}}}"#
        let seenReply =
            #"{"success":true,"result":{"unreadCount":4,"unseenCount":0,"#
            + #""menuOpen":"read","readIds":["n1"]}}"#
        let countReply =
            #"{"success":true,"result":{"unreadCount":4,"unseenCount":2,"menuOpen":"seen"}}"#

        let session = StubURLProtocol.session { req in
            switch (req.httpMethod, req.url?.path()) {
            case ("GET", "/api/notifications/unread-count"):
                return (200, [:], Data(countReply.utf8))
            case ("GET", "/api/notifications"):
                let page = #"{"success":true,"result":{"items":[],"unreadCount":4,"unseenCount":2,"menuOpen":"seen"}}"#
                return (200, [:], Data(page.utf8))
            case ("POST", "/api/notifications/seen"):
                return (200, [:], Data(seenReply.utf8))
            case ("PUT", "/api/notifications/settings"):
                return (200, [:], Data(quietReply.utf8))
            default:
                return (404, [:], Data())
            }
        }
        let svc = NativeNotificationsService(baseURL: base, auth: StaticAuth(), session: session)
        let badge = try await svc.badge()
        let (_, pageCounts) = try await svc.list(limit: 1)
        #expect(pageCounts == badge)
        #expect(badge.unreadCount == 4)
        #expect(badge.unseenCount == 2)
        #expect(badge.menuOpen == .seen)

        let (cleared, readIDs) = try await svc.markSeen(ids: ["n1"])
        #expect(cleared.unseenCount == 0)
        #expect(cleared.menuOpen == .read)
        #expect(readIDs == ["n1"])

        let saved = try await svc.updateQuietHours(
            NotificationQuietHours(
                enabled: true, timezone: "Asia/Riyadh", startMinute: 1320, endMinute: 360,
                prayerQuietEnabled: true,
                prayerWindows: [PrayerQuietWindow(startMinute: 300, endMinute: 325)]))
        #expect(saved.enabled)
        #expect(saved.prayerQuietEnabled)
        #expect(saved.prayerWindows.count == 1)
    }

    /// The rows exactly as api-videos sends them (`toNotificationItem`): ISO times, `isRead`, numbers in `params`.
    @Test func notificationListReadsTheServersRows() async throws {
        let page =
            #"{"success":true,"result":{"items":["#
            + #"{"id":"n1","category":"uploads","notificationType":"upload","notificationKey":"uploadReady","#
            + #""params":{"videoTitle":"Tafsir","count":3},"actionUrl":"/studio/video/v1/edit","entityId":"v1","#
            + #""isRead":false,"createdAt":"2026-12-27T06:30:00.250Z"},"#
            + #"{"id":"n2","category":"account","notificationType":"system","notificationKey":"tierRequestApproved","#
            + #""params":{},"actionUrl":null,"entityId":null,"isRead":true,"createdAt":"2026-12-26T06:30:00Z"}],"#
            + #""nextCursor":"1798266600000:n2","unreadCount":1,"unseenCount":1,"menuOpen":"seen"}}"#
        let session = StubURLProtocol.session { _ in (200, [:], Data(page.utf8)) }
        let svc = NativeNotificationsService(baseURL: base, auth: StaticAuth(), session: session)
        let (items, badge) = try await svc.list(limit: 20)
        #expect(items.map(\.id) == ["n1", "n2"])
        #expect(items.map(\.isRead) == [false, true])
        #expect(items[0].title == "Tafsir")
        #expect(items[0].params["count"] == "3")
        #expect(abs(items[0].createdAt.timeIntervalSince1970 - 1_798_353_000.25) < 0.01)
        #expect(items[1].createdAt.timeIntervalSince1970 == 1_798_266_600)
        #expect(items[1].actionUrl == nil)
        #expect(badge.unreadCount == 1)
    }

    @Test func notificationsServiceSetsOneRowReadOrUnread() async throws {
        let paths = PathLog()
        let session = StubURLProtocol.session { request in
            paths.append(request.url?.path ?? "")
            return (200, [:], Data(#"{"success":true,"result":{"updated":1,"unreadCount":3,"unseenCount":0}}"#.utf8))
        }
        let svc = NativeNotificationsService(baseURL: base, auth: StaticAuth(), session: session)
        #expect(try await svc.setRead(true, ids: ["n1"]).unreadCount == 3)
        _ = try await svc.setRead(false, ids: ["n1"])
        #expect(paths.values == ["/api/notifications/read", "/api/notifications/unread"])
    }

    @Test func eventsServiceEnforcesFeatureOffAndParsesCalendar() async throws {
        let offSession = StubURLProtocol.session { _ in
            (404, [:], Data(#"{"success":false,"code":"feature_off"}"#.utf8))
        }
        let offSvc = NativeEventsService(baseURL: base, auth: GuestAuthSession(), session: offSession)
        await #expect(throws: CoreError.featureOff) {
            _ = try await offSvc.upcomingEvents(eventType: nil)
        }

        let eventsReply =
            #"{"success":true,"result":{"items":[{"streamId":"str_1","channelId":"ch_1","#
            + #""channelName":"Al-Manar","channelNameAr":"المنار","title":"Weekly Halqa","#
            + #""kind":"live","eventType":"halqa","status":"scheduled","#
            + #""scheduledStartAt":"2026-11-28T19:00:00Z","reminderCount":5,"#
            + #""viewerReminded":false,"watchPath":"/live/str_1"}]}}"#
        let onSession = StubURLProtocol.session { req in
            #expect(req.url?.path() == "/api/events")
            return (200, [:], Data(eventsReply.utf8))
        }
        let onSvc = NativeEventsService(baseURL: base, auth: GuestAuthSession(), session: onSession)
        let events = try await onSvc.upcomingEvents(eventType: "halqa")
        #expect(events.count == 1)
        #expect(events[0].displayChannelName(.ar) == "المنار")
    }

    @Test func appPushRegistersWithAppRole() async throws {
        let session = StubURLProtocol.session { req in
            #expect(req.httpMethod == "PUT")
            #expect(req.url?.path() == "/api/devices/inst_viewer_1")
            return (200, [:], Data(#"{"success":true,"result":{"created":true}}"#.utf8))
        }
        let push = NativeAppPushService(baseURL: base, auth: StaticAuth(), session: session)
        try await push.register(
            AppPushRegistration(
                app: "viewer", installID: "inst_viewer_1", token: String(repeating: "a", count: 64),
                platform: "ios", locale: "ar", appVersion: "1.0"))
    }

    @Test func appPushUnregisterUsesExplicitBearerToken() async throws {
        let session = StubURLProtocol.session { req in
            #expect(req.httpMethod == "DELETE")
            #expect(req.url?.path() == "/api/devices/inst_studio_1")
            #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer tok_signed_out_account")
            return (200, [:], Data(#"{"success":true,"result":{"installId":"inst_studio_1"}}"#.utf8))
        }
        let push = NativeAppPushService(baseURL: base, auth: StaticAuth(), session: session)
        try await push.unregister(installID: "inst_studio_1", bearerToken: "tok_signed_out_account")
    }

    #if os(iOS) || os(macOS)
        @MainActor
        @Test func offlineUnregisterQueuesAndFlushesWhenBackOnline() async {
            final class MemoryPendingStore: PendingPushUnregisterStoring, @unchecked Sendable {
                private let lock = NSLock()
                private var items: [PendingPushUnregister] = []
                func load() -> [PendingPushUnregister] { lock.withLock { items } }
                func save(_ newItems: [PendingPushUnregister]) { lock.withLock { items = newItems } }
            }
            final class TogglePushService: AppPushRegistering, @unchecked Sendable {
                private let lock = NSLock()
                var failDeletes = true
                var deleted: [(String, String?)] = []
                func register(_ registration: AppPushRegistration) async throws {}
                func unregister(installID: String, bearerToken: String?) async throws {
                    let shouldFail = lock.withLock { failDeletes }
                    if shouldFail { throw CoreError.offline }
                    lock.withLock { deleted.append((installID, bearerToken)) }
                }
                func setFailDeletes(_ value: Bool) { lock.withLock { failDeletes = value } }
                func recordedDeletes() -> [(String, String?)] { lock.withLock { deleted } }
            }

            let store = MemoryPendingStore()
            let svc = TogglePushService()
            let suite = UserDefaults(suiteName: "AUNPushTest.\(UUID().uuidString)")!
            let controller = AppPushController(
                appRole: "studio", installID: "inst_old", service: svc, pendingStore: store, defaults: suite)

            await controller.unregisterOnSignOut(bearerToken: "tok_user_a")
            #expect(controller.installID != "inst_old")
            #expect(store.load().count == 1)
            #expect(store.load().first?.installID == "inst_old")
            #expect(store.load().first?.bearerToken == "tok_user_a")

            svc.setFailDeletes(false)
            await controller.flushPendingUnregisters()
            #expect(store.load().isEmpty)
            let recorded = svc.recordedDeletes()
            #expect(recorded.count == 1)
            #expect(recorded.first?.0 == "inst_old")
            #expect(recorded.first?.1 == "tok_user_a")
        }

        @MainActor
        @Test func flushKeepsItemsQueuedWhileADeleteIsInFlight() async {
            final class MemoryPendingStore: PendingPushUnregisterStoring, @unchecked Sendable {
                private let lock = NSLock()
                private var items: [PendingPushUnregister] = []
                func load() -> [PendingPushUnregister] { lock.withLock { items } }
                func save(_ newItems: [PendingPushUnregister]) { lock.withLock { items = newItems } }
            }
            /// Appends a new pending item (a sign-out that went offline) while the first DELETE is in flight.
            final class RacingPushService: AppPushRegistering, @unchecked Sendable {
                let store: MemoryPendingStore
                let late = PendingPushUnregister(installID: "inst_late", bearerToken: "tok_b")
                init(store: MemoryPendingStore) { self.store = store }
                func register(_ registration: AppPushRegistration) async throws {}
                func unregister(installID: String, bearerToken: String?) async throws {
                    if installID == "inst_old" { store.save(store.load() + [late]) }
                }
            }

            let store = MemoryPendingStore()
            store.save([PendingPushUnregister(installID: "inst_old", bearerToken: "tok_a")])
            let svc = RacingPushService(store: store)
            let suite = UserDefaults(suiteName: "AUNPushTest.\(UUID().uuidString)")!
            let controller = AppPushController(
                appRole: "studio", installID: "inst_now", service: svc, pendingStore: store, defaults: suite)

            await controller.flushPendingUnregisters()
            #expect(store.load() == [svc.late])
        }
    #endif
}

private final class PathLog: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []
    var values: [String] { lock.withLock { stored } }
    func append(_ path: String) { lock.withLock { stored.append(path) } }
}
