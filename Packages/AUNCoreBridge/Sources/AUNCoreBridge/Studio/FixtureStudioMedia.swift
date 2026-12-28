import Foundation

/// Caption versions, the brand kit and assets that fixture actions change.
actor FixtureMediaStore {
    var captions = FixtureCaptions()
    var kit = BrandKit(name: BrandKit.Name(en: AppBrand.current.name.en, ar: AppBrand.current.name.ar), logo: "a1b2c3d4e5f60001")
    var assets: [StudioAsset]

    /// The files are named in the app's language, as a creator would name them.
    init(arabic namedInArabic: Bool = FixtureLibrary.prefersArabic()) {
        assets = [
            StudioAsset(
                id: "a1b2c3d4e5f60001", kind: .image, name: namedInArabic ? "شعار القناة" : "Channel logo",
                contentType: "image/png", bytes: 182_400,
                createdAt: Date(timeIntervalSince1970: 1_794_000_000)),
            StudioAsset(
                id: "a1b2c3d4e5f60002", kind: .video, name: namedInArabic ? "المقدمة" : "Intro", contentType: "video/mp4",
                bytes: 8_420_000,
                createdAt: Date(timeIntervalSince1970: 1_793_900_000)),
            StudioAsset(
                id: "a1b2c3d4e5f60003", kind: .audio, name: namedInArabic ? "صوت الخاتمة" : "Outro sound",
                contentType: "audio/mpeg", bytes: 640_000,
                createdAt: Date(timeIntervalSince1970: 1_793_800_000)),
        ]
    }

    func change<T: Sendable>(_ change: @Sendable (inout FixtureCaptions) throws -> T) rethrows -> T { try change(&captions) }

    func setKit(_ kit: BrandKit) { self.kit = kit }

    func add(name: String, bytes: Data) -> StudioAsset {
        let asset = StudioAsset(
            // swiftlint:disable:next display_format
            id: String(format: "a1b2c3d4e5f6%04x", assets.count + 1), kind: .image, name: name, contentType: "image/png",
            bytes: Int64(bytes.count), createdAt: Date())
        assets.insert(asset, at: 0)
        return asset
    }

    func remove(_ id: String) {
        assets.removeAll { $0.id == id }
        for keyPath in [\BrandKit.logo, \BrandKit.intro, \BrandKit.outro] where kit[keyPath: keyPath] == id {
            kit[keyPath: keyPath] = nil
        }
    }
}

extension FixtureStudioService: CaptionsServicing, InstitutionServicing, InsightsServicing, RenditionsServicing {
    public func captionVersions(videoID: String, channelID: String?) async throws -> CaptionVersionList {
        await media.captions.list()
    }

    public func captionVersion(videoID: String, id: String, channelID: String?) async throws -> CaptionVersionText {
        try await media.captions.text(id)
    }

    public func saveCaptionVersion(
        videoID: String, id: String, baseVersion: Int, cues: [CaptionCue], channelID: String?
    ) async throws -> CaptionVersion {
        try refuseWrites()
        return try await media.change { try $0.save(id, base: baseVersion, cues: cues) }
    }

    public func deleteCaptionVersion(videoID: String, id: String, channelID: String?) async throws {
        try refuseWrites()
        try await media.change { try $0.delete(id) }
    }

    public func publishCaptionVersion(
        videoID: String, id: String, baseVersion: Int, channelID: String?
    ) async throws -> CaptionVersion {
        try refuseWrites()
        return try await media.change { try $0.publish(id, base: baseVersion) }
    }

    public func unpublishCaptionVersion(videoID: String, id: String, channelID: String?) async throws -> CaptionVersion {
        try refuseWrites()
        return try await media.change { try $0.unpublish(id) }
    }

    public func downloadCaptionVersion(
        videoID: String, id: String, format: CaptionFileFormat, channelID: String?
    ) async throws -> Data { try await media.captions.file(id, format) }

    public func captionJobs(videoID: String, channelID: String?) async throws -> [CaptionJob] { await media.captions.jobs }

    public func startCaptionJob(videoID: String, language: String, requestID: UUID, channelID: String?) async throws
        -> CaptionJob
    {
        try refuseWrites()
        return await media.change { $0.start(language, request: requestID) }
    }

    public func startCaptionTranslations(
        videoID: String, source: CaptionVersion, languages: [String], requestID: UUID, channelID: String?
    ) async throws -> [CaptionJob] {
        try refuseWrites()
        return await media.change { $0.translate(from: source, into: languages, request: requestID) }
    }

    public func cancelCaptionJob(videoID: String, jobID: String, channelID: String?) async throws -> CaptionJob {
        try await media.change { try $0.cancel(jobID) }
    }

    public func captionMinutes(videoID: String, channelID: String?) async throws -> CaptionMinutes {
        CaptionMinutes(
            monthLimit: 300, monthUsed: 84, remaining: 216, resetsAt: Date(timeIntervalSince1970: 1_796_083_200),
            minutesNeeded: 12,
            translation: CaptionTranslationChoices(languages: ["ar", "en", "fr", "ur", "tr"], maxLanguages: 5, existing: ["en"]))
    }

    public func submitOnDeviceTranscript(
        videoID: String, language: String, transcript: OnDeviceTranscript, channelID: String?
    ) async throws -> Int {
        try refuseWrites()
        await media.change { $0.submit(transcript, language: language) }
        return transcript.segments.count
    }

    public func brandKit(channelID: String?) async throws -> BrandKitState {
        // A team member acting as someone else's channel reads the owner's kit.
        let owner = channelID.map { id in Self.channels.first { $0.id == id }?.role == .owner } ?? true
        return BrandKitState(kit: await media.kit, saved: true, canEdit: owner)
    }

    public func saveBrandKit(_ kit: BrandKit) async throws -> BrandKit {
        try refuseWrites()
        await media.setKit(kit)
        return kit
    }

    public func assets(channelID: String?) async throws -> StudioAssetLibrary {
        let owner = channelID.map { id in Self.channels.first { $0.id == id }?.role == .owner } ?? true
        return StudioAssetLibrary(assets: await media.assets, canEdit: owner)
    }

    public func addAsset(name: String, bytes: Data) async throws -> StudioAsset {
        try refuseWrites()
        return await media.add(name: name, bytes: bytes)
    }

    public func assetData(id: String, channelID: String?) async throws -> Data { Data() }

    public func deleteAsset(id: String) async throws {
        try refuseWrites()
        await media.remove(id)
    }

    public func analyticsSummary(channelID: String?) async throws -> AnalyticsSummary {
        let videos = FixtureLibrary.watchable
        let views = videos.reduce(0) { $0 + $1.views }
        let likes = videos.reduce(0) { $0 + $1.likes }
        let comments = videos.reduce(0) { $0 + $1.comments }
        return AnalyticsSummary(
            totalViews: views, totalLikes: likes, totalComments: comments, totalSubscribers: FixtureLibrary.subscribers,
            totalVideos: videos.count, averageViewsPerVideo: Double(views / max(1, videos.count)),
            engagementRate: (Double(likes + comments) / Double(max(1, views)) * 1000).rounded() / 10)
    }

    public func dailyMetrics(channelID: String?, period: DateInterval) async throws -> [DailyMetric] {
        FixtureLibrary.daily(FixtureLibrary.watchable, period)
    }

    public func retention(videoID: String, period: DateInterval) async throws -> RetentionCurve {
        RetentionCurve(
            starts: 240,
            points: stride(from: 0, through: 100, by: 5).map { bucket in
                RetentionCurve.Point(bucket: Double(bucket), share: max(0.18, 1 - Double(bucket) / 125))
            })
    }

    public func createRenditions(
        videoID: String, rungs: [String], files: [StagedFile], encoder: String, channelID: String?
    ) async throws -> RenditionStaging {
        RenditionStaging(stagingID: "fixture-staging", maxFileBytes: 32 << 20)
    }

    public func putRenditionFile(
        videoID: String, stagingID: String, file: StagedFile, bytes: Data, channelID: String?
    ) async throws {}
    public func completeRenditions(videoID: String, stagingID: String, channelID: String?) async throws {}
    public func cancelRenditions(videoID: String, stagingID: String, channelID: String?) async throws {}
}
