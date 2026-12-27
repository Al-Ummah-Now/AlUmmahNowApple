import Foundation

extension FixtureNotificationsService {
    /// What a viewer gets, one of each kind that opens a different place (`-AUNFixtureNotifications YES`).
    public static func viewer() -> FixtureNotificationsService {
        let name = AppBrand.current.name
        let channel = ["channelName": name.en, "channelName_ar": name.ar]
        let post = channel.merging(["postExcerpt": "Thank you for watching and sharing."]) { old, _ in old }
        let video = channel.merging(["videoTitle": "Introduction to Tafsir", "videoTitle_ar": "مقدمة في التفسير"]) { old, _ in
            old
        }
        let sent: [(key: String, category: String, params: [String: String], url: String)] = [
            ("newPost", "posts", post, "/post/post-2"),
            ("newVideo", "new_videos", video, "/video/fixture-1"),
            ("commentReply", "replies", ["actorName": "Maryam"], "/post/post-1"),
            ("newSubscriber", "subscribers", channel, "/channels/fixture-channel"),
        ]
        return FixtureNotificationsService(
            items: sent.enumerated().map { index, item in
                NotificationEntry(
                    id: "fixture-\(item.key)", category: item.category, notificationType: item.category,
                    notificationKey: item.key, title: "", params: item.params, actionUrl: item.url,
                    createdAt: Date.now.addingTimeInterval(-Double(300 + index * 1_800)))
            })
    }
}
