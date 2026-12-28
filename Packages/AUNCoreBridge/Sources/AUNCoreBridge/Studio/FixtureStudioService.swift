import Foundation

/// Videos that fixture actions change, shared by every copy of one `FixtureStudioService`.
actor FixtureContentStore {
    func markReupload(_ id: String, failed: Bool) {
        guard let i = videos.firstIndex(where: { $0.id == id }) else { return }
        videos[i].uploadStatus = failed ? "failed" : "uploading"
        videos[i].studioStatus = failed ? .failed : .processing
        videos[i].failureKind = failed ? "upload" : nil
        videos[i].failureRecovery = failed ? "upload_again" : nil
        videos[i].failureReason = failed ? "upload_missing" : nil
        videos[i].attention.removeAll { $0 == .failed }
        if failed { videos[i].attention.append(.failed) }
    }

    var videos: [StudioVideo]
    var deleted: [DeletedVideo] = []

    /// Every video of the fixture channel (`FixtureLibrary`), as the Viewer shows the published public ones.
    init() {
        let now = Date()
        videos = FixtureLibrary.items.map { item in
            StudioVideo(
                id: item.studioID, title: item.titleEN, titleLocalized: item.title, description: item.summary.en ?? "",
                descriptionLocalized: item.summary, thumbnailURL: FixtureLibrary.thumbnail(item.thumb),
                channelID: "fixture-channel", isPublic: item.isPublic, isDraft: item.status == .drafts,
                tags: item.thumb.hasPrefix("kahf") || item.thumb == "tafsir" ? ["tafsir"] : [],
                category: VideoCategory.quranTafsir.rawValue, durationSeconds: item.seconds, views: item.views,
                likes: item.likes, comments: item.comments, dateCreated: FixtureLibrary.uploaded(item, now: now),
                uploadStatus: item.status == .processing ? "processing" : "ready", studioStatus: item.status,
                scheduledPublishDate: item.status == .scheduled
                    ? FixtureLibrary.today(now).addingTimeInterval(4 * 86_400 + 15 * 3600) : nil,
                attention: Self.attention[item.studioID] ?? [],
                duplicateGroupID: Self.attention[item.studioID]?.contains(.duplicate) == true ? "fixture-duplicate-group" : nil)
        }
        if UserDefaults.standard.bool(forKey: "AUNFixtureFailedUploads") { videos += Self.failedUploads(now: now) }
    }

    /// Failed videos (`-AUNFixtureFailedUploads YES`, UI tests and review frames): two that only sending the file again
    /// fixes, one whose original name and size the server kept and one with only its title, and one to process again.
    static func failedUploads(now: Date) -> [StudioVideo] {
        [
            StudioVideo(
                id: "fixture-failed-khutbah", title: "Friday khutbah: patience",
                titleLocalized: LocalizedText(en: "Friday khutbah: patience", ar: "خطبة الجمعة: الصبر"),
                thumbnailURL: FixtureLibrary.thumbnail("khutbah"), channelID: "fixture-channel", durationSeconds: 1_840,
                dateCreated: now.addingTimeInterval(-2 * 86_400), uploadStatus: "failed", studioStatus: .failed,
                failureKind: "upload", attention: [.failed], originalFilename: "khutbah-2026-12-06.mp4",
                fileSize: 734_003_200, failureRecovery: "upload_again", failureReason: "half_written"),
            StudioVideo(
                id: "fixture-failed-adhkar", title: "Morning adhkar",
                titleLocalized: LocalizedText(en: "Morning adhkar", ar: "أذكار الصباح"),
                thumbnailURL: FixtureLibrary.thumbnail("ramadan"), channelID: "fixture-channel", durationSeconds: 420,
                dateCreated: now.addingTimeInterval(-3 * 86_400), uploadStatus: "failed", studioStatus: .failed,
                failureKind: "upload", attention: [.failed], failureRecovery: "upload_again", failureReason: "upload_missing"),
            StudioVideo(
                id: "fixture-failed-seerah", title: "Seerah: the first revelation",
                titleLocalized: LocalizedText(en: "Seerah: the first revelation", ar: "السيرة: نزول الوحي"),
                thumbnailURL: FixtureLibrary.thumbnail("khutbah"), channelID: "fixture-channel", durationSeconds: 1_260,
                dateCreated: now.addingTimeInterval(-4 * 86_400), uploadStatus: "failed", studioStatus: .failed,
                failureKind: "upload", attention: [.failed], failureRecovery: "process_again", failureReason: "attempt_timeout"),
        ]
    }

    /// Three videos that need the creator, each for a different reason, so Needs attention and its reason chips show.
    static let attention: [String: [StudioAttentionReason]] = [
        "fixture-content-4": [.captionFailed],
        "fixture-content-7": [.duplicate],
        "fixture-content-9": [.placeholderTitle, .missingThumbnail],
    ]

    /// The server's filters (api-videos `contentFilters`), on the fixture channel.
    func page(_ query: ContentQuery, now: Date = Date()) -> [StudioVideo] {
        let text = query.text.lowercased()
        let matches = videos.filter { video in
            (query.needsAttention
                ? !video.attention.isEmpty : query.allStatuses || video.studioStatus == query.status)
                && (query.visibility == .all
                    || (query.visibility == .public && video.isPublic)
                    || (query.visibility == .private && !video.isPublic))
                && (text.isEmpty || video.title.lowercased().contains(text)
                    || (video.titleLocalized?.ar ?? "").contains(query.text))
                && Self.matches(video, query, now: now)
        }
        switch query.sort {
        case .newest: return matches.sorted { ($0.dateCreated ?? .distantPast) > ($1.dateCreated ?? .distantPast) }
        case .oldest: return matches.sorted { ($0.dateCreated ?? .distantPast) < ($1.dateCreated ?? .distantPast) }
        case .views: return matches.sorted { $0.views > $1.views }
        case .title: return matches.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }

    func counts() -> ContentCounts {
        Dictionary(grouping: videos, by: { $0.studioStatus ?? .published }).mapValues(\.count)
    }

    func summary() -> ContentSummary {
        ContentSummary(
            counts: counts(), all: videos.count, needsAttention: videos.filter { !$0.attention.isEmpty }.count,
            duplicates: videos.filter { $0.attention.contains(.duplicate) }.count)
    }

    private static func matches(_ video: StudioVideo, _ query: ContentQuery, now: Date) -> Bool {
        let minutes = (video.durationSeconds ?? 0) / 60
        let isShort = (video.durationSeconds ?? .infinity) <= 60
        let duration: Bool
        switch query.duration {
        case .all: duration = true
        case .short: duration = minutes < Double(ContentDuration.mediumMinutes)
        case .medium:
            duration = minutes >= Double(ContentDuration.mediumMinutes) && minutes <= Double(ContentDuration.longMinutes)
        case .long: duration = minutes > Double(ContentDuration.longMinutes)
        }
        let days: Double? =
            switch query.uploaded {
            case .all: nil
            case .week: 7
            case .month: 30
            case .quarter: 90
            case .year: 365
            }
        return duration
            && (query.type == .all || (query.type == .shorts) == isShort)
            && (days.map { (video.dateCreated ?? .distantPast) >= now.addingTimeInterval(-$0 * 86_400) } ?? true)
            && (query.category.map { video.category == $0 } ?? true)
            && (query.language.map { video.language == $0 } ?? true)
            && (!query.hasTitleSuggestion || video.captionTitleReady)
            && (!query.duplicates || video.attention.contains(.duplicate))
    }

    func apply(_ ids: [String], _ change: (inout StudioVideo) -> Void) -> BulkResult {
        BulkResult(
            items: ids.map { id in
                guard let index = videos.firstIndex(where: { $0.id == id }) else {
                    return .init(videoID: id, success: false, error: "Not found")
                }
                change(&videos[index])
                return .init(videoID: id, success: true)
            })
    }

    func delete(_ ids: [String]) -> BulkResult {
        let removed = videos.filter { ids.contains($0.id) }
        videos.removeAll { ids.contains($0.id) }
        deleted += removed.map {
            DeletedVideo(id: $0.id, title: $0.title, deletedAt: Date(), purgeAfter: Date().addingTimeInterval(30 * 86_400))
        }
        return BulkResult(items: ids.map { id in .init(videoID: id, success: removed.contains { $0.id == id }) })
    }

    func restore(_ ids: [String], from original: [StudioVideo]) -> BulkResult {
        let back = deleted.filter { ids.contains($0.id) }
        deleted.removeAll { ids.contains($0.id) }
        videos += original.filter { video in back.contains { $0.id == video.id } }
        return BulkResult(items: ids.map { id in .init(videoID: id, success: back.contains { $0.id == id }) })
    }

    func purge(_ ids: [String]) -> BulkResult {
        for index in deleted.indices where ids.contains(deleted[index].id) { deleted[index].status = .queued }
        return BulkResult(items: ids.map { .init(videoID: $0, success: true) })
    }
}

/// Tracks fixture Creator Terms upload refusal and acceptance across `FixtureStudioService` calls.
actor FixtureTermsState {
    var refusedOnce = false
    var acceptedAfterRefusal = false

    private var readsSinceRefusal = 0

    /// `lateRead`: nothing can be read until the second read after an upload was refused.
    func canRead() -> Bool {
        guard refusedOnce else { return false }
        readsSinceRefusal += 1
        return readsSinceRefusal > 1
    }

    func markRefused() { refusedOnce = true }
    func markAccepted() { acceptedAfterRefusal = true }
}

private actor FixtureHeldCommentStore {
    private var moderated: [String: Set<String>] = [:]
    private var reports: [String: [String: Set<CommentReportReason>]] = [:]

    func held(in channelID: String) -> [HeldComment] {
        FixtureStudioService.heldComments.filter { moderated[channelID]?.contains($0.id) != true }
    }

    func moderate(_ comment: HeldComment, in channelID: String) {
        moderated[channelID, default: []].insert(comment.id)
    }

    func report(_ id: String, reason: CommentReportReason, accountID: String) throws {
        let previous = reports[accountID]?[id] ?? []
        if previous.contains(.childSafety) || (!previous.isEmpty && reason != .childSafety) {
            throw CoreError.conflict("You have already reported this content")
        }
        reports[accountID, default: [:]][id, default: []].insert(reason)
    }
}

/// Bilingual channels and videos for UI tests, snapshots and previews.
public struct FixtureStudioService: StudioServicing {
    /// The account states UI tests can start in (`-AUNFixtureAccountState`).
    public enum AccountState: String, Sendable { case creator, invitation, pendingDeletion }
    /// Creator Terms fixture behaviour for UI tests (`-AUNFixtureTermsMode`).
    public enum TermsMode: String, Sendable {
        case accepted, required, failed, acceptError, acceptSlow, acceptVersionChanged, refuseUpload, lateRead
    }
    public static let defaultTermsVersion = "2026-11-24"

    /// What `channels()` does for UI tests (`-AUNFixtureChannels`): the fixture channels, none, an error, or no answer.
    public enum Channels: String, Sendable { case all, none, nameTaken, failing, loading }

    let store = FixtureContentStore()
    let media = FixtureMediaStore()
    let live = FixtureLiveStore()
    let tagStore = FixtureTagStore()
    let teams: FixtureTeamStore
    let termsState = FixtureTermsState()
    private let heldStore = FixtureHeldCommentStore()
    private let original = FixtureContentStore()
    let accountState: AccountState
    let termsMode: TermsMode
    /// Feature keys switched off for UI tests (`-AUNFixtureFeaturesOff upload,analytics`): `UserFeature` raw values, and
    /// `analytics`, whose routes then answer 404 `feature_off`.
    let featuresOff: Set<String>

    let channelsMode: Channels
    private let created = CreatedChannels()
    private actor CreatedChannels {
        var channels: [String: StudioChannel] = [:]
        func create(_ name: String, for id: String) -> StudioChannel {
            let channel = StudioChannel(id: "first-channel", name: name)
            channels[id] = channel
            return channel
        }
    }

    public init(
        accountState: AccountState = .creator, featuresOff: Set<String> = [], termsMode: TermsMode = .accepted,
        channels: Channels = .all
    ) {
        channelsMode = channels
        self.accountState = accountState
        self.featuresOff = featuresOff
        self.termsMode = termsMode
        teams = FixtureTeamStore()
    }

    /// With a team store tests hold on to.
    init(teams: FixtureTeamStore) {
        (channelsMode, accountState, featuresOff, termsMode) = (.all, .creator, [], .accepted)
        self.teams = teams
    }

    /// Uploads are refused until the Terms are accepted.
    private var refusesUploads: Bool { termsMode == .refuseUpload || termsMode == .lateRead }

    /// Every feature on for a creator; without a creator tier, uploads and channel creation are off.
    public func features(channelID: String?) async throws -> UserFeatures {
        var features = UserFeatures.all
        if accountState == .invitation {
            features = features.with(.upload, false).with(.createChannel, false).with(.live, false)
        }
        for key in featuresOff { if let feature = UserFeature(rawValue: key) { features = features.with(feature, false) } }
        return features
    }

    /// Two held comments in the app's language, as the server resolves display names per locale.
    public static var heldComments: [HeldComment] { heldComments(arabic: FixtureLibrary.prefersArabic()) }

    static func heldComments(arabic: Bool) -> [HeldComment] {
        func pick(_ en: String, _ ar: String) -> String { arabic ? ar : en }
        return [
            HeldComment(
                id: "fixture-held-1",
                text: pick("Jazakum Allah khayran, is there a part 3?", "جزاكم الله خيرًا، هل هناك جزء ثالث؟"),
                targetTitle: "Tafsir of Surah Al-Kahf, part 2",
                targetTitleLocalized: LocalizedText(
                    en: "Tafsir of Surah Al-Kahf, part 2", ar: "تفسير سورة الكهف، الجزء الثاني"),
                authorName: pick("Maryam Haddad", "مريم حداد"), createdAt: Date(timeIntervalSince1970: 1_794_010_000),
                kind: .video, targetID: "fixture-content-2", authorUserID: "fixture-commenter-maryam"),
            HeldComment(
                id: "fixture-held-2",
                text: pick("Which reference was mentioned at minute ten?", "ما المرجع المذكور في الدقيقة العاشرة؟"),
                targetTitle: "Friday khutbah: patience",
                targetTitleLocalized: LocalizedText(en: "Friday khutbah: patience", ar: "خطبة الجمعة: الصبر"),
                authorName: pick("Omar Saleh", "عمر صالح"), createdAt: Date(timeIntervalSince1970: 1_794_000_000),
                kind: .video, targetID: "fixture-content-3", authorUserID: "fixture-commenter-omar"),
        ]
    }

    /// Two held comments; `-AUNFixtureFeaturesOff comments` makes the route answer `feature_off`.
    public func heldComments(channelID: String, limit: Int, accountID: String) async throws -> HeldComments {
        try refuseIfOff("comments")
        if channelID == "first-channel" { return HeldComments(items: [], total: 0) }
        let items = await heldStore.held(in: channelID)
        return HeldComments(items: Array(items.prefix(limit)), total: items.count)
    }

    public func moderateHeldComment(_ comment: HeldComment, action: HeldCommentModeration, channelID: String, accountID: String)
        async throws
    {
        try refuseIfOff("comments")
        await heldStore.moderate(comment, in: channelID)
    }

    public func reportHeldComment(id: String, reason: CommentReportReason, description: String?, accountID: String) async throws {
        try await heldStore.report(id, reason: reason, accountID: accountID)
    }

    public func hideCommentAuthor(userID: String, channelID: String, accountID: String) async throws {
        try refuseIfOff("comments")
        guard Self.heldComments.contains(where: { $0.authorUserID == userID }) else { throw CoreError.notFound }
        // Blocks apply to future comments, and fixtures don't receive new comments.
    }

    private func refuseIfOff(_ key: String) throws {
        if featuresOff.contains(key) { throw CoreError.featureOff }
    }

    public func creatorAccess() async throws -> CreatorAccess {
        if termsMode == .failed { throw CoreError.offline }
        if termsMode == .lateRead, await !termsState.canRead() { throw CoreError.offline }
        let accepted: Bool
        if refusesUploads {
            let refused = await termsState.refusedOnce
            let done = await termsState.acceptedAfterRefusal
            accepted = !refused || done
        } else {
            accepted = termsMode == .accepted
        }
        switch accountState {
        case .creator:
            return CreatorAccess(
                tierName: "Creator", termsAccepted: accepted, termsVersion: Self.defaultTermsVersion,
                liveRefusal: FixtureLiveStore.launchMode == .hoursUsed ? .hoursUsed : nil)
        case .invitation:
            return CreatorAccess(
                canUpload: false, canCreateChannel: false, termsAccepted: accepted,
                termsVersion: Self.defaultTermsVersion)
        case .pendingDeletion:
            return CreatorAccess(
                canUpload: false, canCreateChannel: false, pendingDeletion: true, termsAccepted: accepted,
                termsVersion: Self.defaultTermsVersion)
        }
    }

    public func acceptCreatorTerms(version: String) async throws {
        switch termsMode {
        case .acceptError: throw CoreError.http(status: 503)
        case .acceptVersionChanged:
            throw CoreError.refused(Refusal(code: Refusal.termsVersionChanged, currentVersion: "2026-12-01"))
        case .acceptSlow: try await Task.sleep(for: .seconds(5))
        case .refuseUpload, .lateRead: await termsState.markAccepted()
        case .accepted, .required, .failed: return
        }
    }

    /// Writes refused the way api-videos refuses them for this account state. Without a tier only uploads are refused.
    func refuseWrites(upload: Bool = false) throws {
        switch accountState {
        case .creator: return
        case .invitation: if upload { throw CoreError.refused(Refusal(code: Refusal.uploadsByInvitation)) }
        case .pendingDeletion: throw CoreError.refused(Refusal(code: Refusal.accountPendingDeletion))
        }
    }

    public static let channels: [StudioChannel] = [
        StudioChannel(
            id: "fixture-channel", name: AppBrand.current.name.en, nameLocalized: FixtureLibrary.channelName,
            handle: AppBrand.current.urlSchemes.viewer, isMain: true, role: .owner),
        StudioChannel(
            id: "fixture-channel-2", name: "Tafsir Circle", nameLocalized: LocalizedText(en: "Tafsir Circle", ar: "حلقة التفسير"),
            handle: "tafsir", role: .editor, capabilities: ["video.upload", "video.edit"]),
        StudioChannel(
            id: "fixture-channel-3", name: "Comments desk",
            nameLocalized: LocalizedText(en: "Comments desk", ar: "مكتب التعليقات"),
            role: .moderator, capabilities: ["comment.moderate"]),
    ]

    public func channels() async throws -> [StudioChannel] {
        switch channelsMode {
        case .all: return Self.channels
        case .none, .nameTaken: return []
        case .failing: throw CoreError.http(status: 500)
        case .loading:
            try await Task.sleep(for: .seconds(3600))
            return []
        }
    }

    public func channels(accountID: String?) async throws -> [StudioChannel] {
        if let accountID, let channel = await created.channels[accountID] { return [channel] }
        return await teams.channels(try await channels())
    }

    public func createChannel(name: String, accountID: String) async throws -> StudioChannel {
        if channelsMode == .nameTaken { throw CoreError.conflict("taken") }
        return await created.create(name, for: accountID)
    }

    public static let playlists = [
        StudioPlaylist(
            id: "fixture-playlist-1", title: "Tafsir series",
            titleLocalized: LocalizedText(en: "Tafsir series", ar: "سلسلة التفسير")),
        // An older playlist with no bilingual names: shown as `title` in both languages.
        StudioPlaylist(id: "fixture-playlist-2", title: "Khutbahs", isPublic: false),
    ]

    public func playlists(channelID: String) async throws -> [StudioPlaylist] { Self.playlists }

    public func initiateUpload(_ upload: UploadInitiation, channelID: String) async throws -> UploadTicket {
        try refuseWrites(upload: true)
        if refusesUploads {
            let accepted = await termsState.acceptedAfterRefusal
            if !accepted {
                await termsState.markRefused()
                throw CoreError.refused(Refusal(code: Refusal.termsRequired))
            }
        }
        return UploadTicket(videoID: "fixture-video-\(UUID().uuidString.prefix(8))", tusSessionID: "fixture", chunkSize: 1 << 20)
    }

    public func resumeUpload(videoID: String, channelID: String) async throws -> UploadTicket {
        // A server-sized chunk: a review frame of a file sent again shows how far it got, not 0 %.
        await store.markReupload(videoID, failed: false)
        return UploadTicket(videoID: videoID, tusSessionID: "fixture", chunkSize: 64 << 20)
    }

    public func reportUploadFailure(videoID: String, reason: String, channelID: String, accountID: String?) async throws {
        await store.markReupload(videoID, failed: true)
    }

    public func reprocessVideo(_ id: String, channelID: String, accountID: String?) async throws -> ReprocessOutcome {
        await store.markReupload(id, failed: false)
        return .queued
    }

    public func publishNow(_ id: String, channelID: String, accountID: String?) async throws {
        _ = await store.apply([id]) { ($0.studioStatus, $0.failureKind) = (.published, nil) }
    }

    public func completeUpload(videoID: String, fileSize: Int64, channelID: String) async throws {}
    public func tusEndpoint() async throws -> (url: URL, headers: [String: String]) {
        (URL(string: "https://fixtures.invalid/api/videos/tus")!, [:])
    }
    public func setLanguage(_ language: VideoLanguage, videoID: String, channelID: String) async throws {}
    public func addToPlaylists(_ playlistIDs: [String], videoID: String, orderKey: String, channelID: String) async throws {}
    public func schedule(videoID: String, at date: Date, timeZone: TimeZone, channelID: String) async throws {}

    public func content(channelID: String, query: ContentQuery, cursor: String?) async throws -> ContentPage {
        if channelID == "first-channel" { return ContentPage(items: [], cursor: nil) }
        guard featuresOff.contains(Self.olderContentServer) else {
            return ContentPage(items: await store.page(query), cursor: nil)
        }
        // An older server sends no reasons and ignores the parameters it does not know.
        var older = query
        // (A real one refuses the two views with 400; the model never sends them to it.)
        (older.needsAttention, older.allStatuses, older.uploaded, older.duplicates) = (false, false, .all, false)
        return ContentPage(
            items: await store.page(older).map {
                var video = $0
                (video.attention, video.duplicateGroupID) = ([], nil)
                return video
            }, cursor: nil)
    }

    public func contentCounts(channelID: String) async throws -> ContentCounts {
        channelID == "first-channel" ? [:] : await store.counts()
    }

    /// `-AUNFixtureFeaturesOff contentAttention` plays a server from before Needs attention and duplicates.
    public func contentSummary(channelID: String, accountID: String?) async throws -> ContentSummary {
        if channelID == "first-channel" { return ContentSummary(counts: [:]) }
        return featuresOff.contains(Self.olderContentServer)
            ? ContentSummary(counts: await store.counts()) : await store.summary()
    }

    public static let olderContentServer = "contentAttention"

    public func video(_ id: String, accountID: String?) async throws -> StudioVideo {
        guard let video = await store.videos.first(where: { $0.id == id }) else { throw CoreError.notFound }
        return video
    }

    public func updateVideo(_ id: String, _ edit: VideoEdit, channelID: String) async throws {
        try refuseWrites()
        _ = await store.apply([id]) { video in
            if let title = edit.title {
                video.title = title
                video.titleLocalized = nil
            }
            if let description = edit.description { video.description = description }
            if let isPublic = edit.isPublic { video.isPublic = isPublic }
            if let category = edit.category { video.category = category }
            if let tags = edit.tags { video.tags = tags }
            if let language = edit.language { video.language = language }
        }
    }

    public func deleteVideos(_ ids: [String], channelID: String) async throws -> BulkResult {
        try refuseWrites()
        return await store.delete(ids)
    }

    public func bulkUpdate(_ ids: [String], _ changes: BulkChanges, channelID: String) async throws -> BulkResult {
        try refuseWrites()
        return await store.apply(ids) { video in
            if let isPublic = changes.isPublic { video.isPublic = isPublic }
            if let category = changes.category { video.category = category }
            let removed = Set((changes.removeTags ?? []).map(TagRules.key))
            video.tags =
                TagRules.adding(
                    changes.addTags ?? [], to: (changes.replaceTags ?? video.tags).filter { !removed.contains(TagRules.key($0)) }
                ).tags
        }
    }

    public func bulkSchedule(_ ids: [String], startAt: Date, intervalMinutes: Int, timeZone: TimeZone) async throws
        -> BulkResult
    {
        try refuseIfOff(UserFeature.bulkSchedule.rawValue)
        return await store.apply(ids) { video in
            video.studioStatus = .scheduled
            video.scheduledPublishDate = startAt
        }
    }

    public func addToPlaylist(_ playlistID: String, videoIDs: [String], channelID: String) async throws {}

    public func deletedVideos(channelID: String, cursor: String?) async throws -> (items: [DeletedVideo], cursor: String?) {
        (await store.deleted, nil)
    }

    public func restoreVideos(_ ids: [String]) async throws -> BulkResult {
        await store.restore(ids, from: await original.videos)
    }

    public func purgeVideos(_ ids: [String]) async throws -> BulkResult { await store.purge(ids) }

    /// The channel's days from `FixtureLibrary`'s daily model: period totals, top videos and lifetime numbers all come
    /// from it, so they agree (lifetime views are at least any period's, top videos add up to at most the period).
    public func channelStats(channelID: String, period: DateInterval) async throws -> ChannelStats {
        try refuseIfOff("analytics")
        let published = await store.videos.filter { $0.studioStatus == .published }
        let items = FixtureLibrary.items.filter { item in published.contains { $0.id == item.studioID } }
        let daily = FixtureLibrary.daily(items, period)
        let top = items.map { item in Self.stats(item, published.first { $0.id == item.studioID }, period) }
            .filter { $0.periodViews > 0 }.sorted { $0.periodViews > $1.periodViews }
        let views = daily.reduce(0) { $0 + $1.views }
        let engagement = daily.reduce(0) { $0 + $1.likes + $1.comments }
        return ChannelStats(
            totalViews: published.reduce(0) { $0 + $1.views }, totalVideos: published.count,
            totalSubscribers: FixtureLibrary.subscribers, totalLikes: published.reduce(0) { $0 + $1.likes },
            totalComments: published.reduce(0) { $0 + $1.comments },
            engagementRate: views > 0 ? (Double(engagement) / Double(views) * 1000).rounded() / 10 : 0,
            topVideos: Array(top.prefix(5)), daily: daily, audience: FixtureLibrary.audience(views: views))
    }

    public func videoStats(videoID: String, period: DateInterval) async throws -> VideoStats {
        try refuseIfOff("analytics")
        let video = await store.videos.first { $0.id == videoID }
        guard let item = FixtureLibrary.items.first(where: { $0.studioID == videoID }) else {
            return VideoStats(videoID: videoID, title: video?.title ?? "", views: video?.views ?? 0)
        }
        return Self.stats(item, video, period)
    }

    /// One video's lifetime and period numbers, with its days.
    static func stats(_ item: FixtureLibrary.Item, _ video: StudioVideo?, _ period: DateInterval) -> VideoStats {
        let daily = FixtureLibrary.daily([item], period)
        let views = daily.reduce(0) { $0 + $1.views }
        let likes = daily.reduce(0) { $0 + $1.likes }
        let comments = daily.reduce(0) { $0 + $1.comments }
        return VideoStats(
            videoID: item.studioID, title: video?.title ?? item.titleEN, views: video?.views ?? item.views,
            likes: item.likes, comments: item.comments, shares: item.views / 400,
            watchTime: daily.reduce(0) { $0 + $1.watchTime }, averageViewDuration: item.seconds * FixtureLibrary.averageWatched,
            engagementRate: views > 0 ? (Double(likes + comments) / Double(views) * 1000).rounded() / 10 : 0,
            thumbnailURL: FixtureLibrary.thumbnail(item.thumb), rangeViews: views, rangeLikes: likes, rangeComments: comments,
            daily: daily, titleLocalized: video?.titleLocalized ?? item.title)
    }
}
