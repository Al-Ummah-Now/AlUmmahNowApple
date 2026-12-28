import Foundation

extension FixtureNotificationsService {
    /// What a viewer gets, one of each kind that opens a different place (`-AUNFixtureNotifications YES`).
    public static func viewer() -> FixtureNotificationsService {
        let name = AppBrand.current.name
        let channel = ["channelName": name.en, "channelName_ar": name.ar]
        // The server sends these as they were written, in one language.
        let arabic = FixtureLibrary.prefersArabic()
        let excerpt = arabic ? "شكرًا لكم على المشاهدة والمشاركة" : "Thank you for watching and sharing."
        let post = channel.merging(["postExcerpt": excerpt]) { old, _ in old }
        let video = channel.merging(["videoTitle": "Introduction to Tafsir", "videoTitle_ar": "مقدمة في التفسير"]) { old, _ in
            old
        }
        let sent: [(key: String, category: String, params: [String: String], url: String)] = [
            ("newPost", "posts", post, "/post/post-2"),
            ("newVideo", "new_videos", video, "/video/fixture-1"),
            ("commentReply", "replies", ["actorName": arabic ? "مريم" : "Maryam"], "/post/post-1"),
            ("newSubscriber", "subscribers", channel, "/channels/fixture-channel"),
        ]
        return FixtureNotificationsService(
            items: FixtureCollaborations.notices(.now)
                + sent.enumerated().map { index, item in
                    NotificationEntry(
                        id: "fixture-\(item.key)", category: item.category, notificationType: item.category,
                        notificationKey: item.key, title: "", params: item.params, actionUrl: item.url,
                        createdAt: Date.now.addingTimeInterval(-Double(300 + index * 1_800)))
                })
    }

    /// What a channel's owner gets when comments wait (`-AUNFixtureHeldNotifications YES` in Studio).
    static func heldComments() -> [NotificationEntry] {
        let name = AppBrand.current.name
        let channel = ["channel": name.en, "channel_ar": name.ar]
        let sent: [(key: String, params: [String: String])] = [
            ("commentEditHeld", channel), ("postCommentHeld", channel),
            ("videoCommentHeld", ["videoTitle": "Introduction to Tafsir", "videoTitle_ar": "مقدمة في التفسير"]),
        ]
        return sent.enumerated().map { index, item in
            NotificationEntry(
                id: "fixture-\(item.key)", category: "comments", notificationType: "comments", notificationKey: item.key,
                title: "", params: item.params, actionUrl: "/studio/fixture-channel/comments?tab=held",
                createdAt: Date.now.addingTimeInterval(-Double(300 + index * 1_800)))
        }
    }
}
