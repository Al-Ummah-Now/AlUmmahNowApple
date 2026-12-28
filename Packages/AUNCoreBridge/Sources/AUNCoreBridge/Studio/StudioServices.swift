import Foundation

/// What Studio needs from the outside world. Apps build the live one; tests and previews use fixtures.
public struct StudioServices: Sendable {
    public var environment: AppEnvironment
    public var notifications: any NotificationsServicing
    public var accounts: any AccountServicing
    public var studio: any StudioServicing
    public var transfer: any TUSTransferring
    public var search: any SearchSuggesting
    /// Caption versions, transcription and translation (E19 19.4).
    public var captions: any CaptionsServicing
    /// Brand kit and shared assets (E19 19.9).
    public var institution: any InstitutionServicing
    /// Analytics beyond the overview (E19 19.6).
    public var insights: any InsightsServicing
    /// Pre-encoded renditions (D11).
    public var renditions: any RenditionsServicing
    /// Going live from this device's camera (18.7, 19.7).
    public var liveBroadcast: any LiveBroadcastServicing
    /// The channel's live streams, their chat, and going live with an encoder.
    public var liveStudio: any LiveStudioServicing
    /// Suggestions for the tag fields, and a tag's word in the other language.
    public var tags: any TagSuggesting
    /// A channel's team, and the invitations to other channels' teams.
    public var team: any ChannelTeamServicing
    /// Channels named on each other's videos.
    public var collaborations: any CollaborationsServicing
    /// Core's media engines; nil until the Studio build links a Core release that has them.
    public var renditionPackaging: (any RenditionPackaging)?
    public var edl: (any EDLEditing)?
    public var transcription: (any OnDeviceTranscribing)?
    /// Account deletion, and how far each one that started here got. Without them nothing is ever deleted.
    public var deletion: any DeletionServicing = UnavailableDeletionService()
    public var deletionRecords: any DeletionRecordStoring = MemoryDeletionRecords()
    /// Checks and creates the signed-in account's Videos profile (`GET /api/profile`, `POST /api/profiles`).
    public var videosProfile: any VideosProfileServicing = FixtureVideosProfileService()
    /// Opt-in telemetry & crash reporting (off by default).
    public var telemetry: any TelemetryServicing = NullTelemetryService.shared
    /// The auth server's native passkey endpoints (sign-in with a passkey, add a passkey).
    public var passkeys: any PasskeyServicing
    /// False for fixtures: their upload queue lives in a temporary file.
    public var persistsUploads = true
    public var duplicates: (@Sendable (String) -> any DuplicateServicing)?
    /// Suggested playlists and the picker's Suggested row (AUN-PLAYLIST-SUGGEST), per signed-in account.
    public var playlistSuggestions: (@Sendable (String) -> any PlaylistSuggestServicing)?

    public init(
        environment: AppEnvironment, accounts: any AccountServicing, studio: any StudioServicing,
        transfer: any TUSTransferring, search: any SearchSuggesting,
        passkeys: any PasskeyServicing = NativePasskeyService()
    ) {
        self.environment = environment
        notifications = NativeNotificationsService(baseURL: environment.apiBaseURL, auth: AccountAuthSession(accounts: accounts))
        self.accounts = accounts
        self.studio = studio
        self.transfer = transfer
        self.search = search
        // The API services (native and fixtures) serve these routes too; a stub that does not answers "not found".
        let fallback = UnavailableStudioRoutes()
        captions = studio as? any CaptionsServicing ?? fallback
        institution = studio as? any InstitutionServicing ?? fallback
        insights = studio as? any InsightsServicing ?? fallback
        renditions = studio as? any RenditionsServicing ?? fallback
        liveBroadcast = studio as? any LiveBroadcastServicing ?? fallback
        liveStudio = studio as? any LiveStudioServicing ?? fallback
        tags = studio as? any TagSuggesting ?? fallback
        team = studio as? any ChannelTeamServicing ?? fallback
        collaborations = studio as? any CollaborationsServicing ?? UnavailableCollaborations()
        self.passkeys = passkeys
    }

    /// Hermetic services. `signedIn` starts with the fixture creator already signed in, in `accountState`, with
    /// `featuresOff` switched off. `deletion`: how deleting the account goes; `deletionRecord`: one that started earlier.
    public static func fixtures(
        signedIn: Bool = false, accountState: FixtureStudioService.AccountState = .creator, featuresOff: Set<String> = [],
        termsMode: FixtureStudioService.TermsMode = .accepted, deletion: FixtureDeletionService.Mode = .succeed,
        deletionRecord: DeletionRecord? = nil, accounts: FixtureAccountService? = nil,
        channels: FixtureStudioService.Channels = .all, passkey: FixturePasskeyService.Outcome = .success
    ) -> StudioServices {
        var services = StudioServices(
            environment: .qa,
            accounts: accounts ?? FixtureAccountService(signedIn: signedIn ? [FixtureAccountService.creator] : []),
            studio: FixtureStudioService(
                accountState: accountState, featuresOff: featuresOff, termsMode: termsMode, channels: channels),
            transfer: FixtureTUSTransfer(stalls: UserDefaults.standard.bool(forKey: "AUNFixtureStalledUploads")),
            search: FixtureSearchService(), passkeys: FixturePasskeyService(outcome: passkey))
        services.notifications = FixtureNotificationsService(
            empty: UserDefaults.standard.bool(forKey: "AUNFixtureNoNotifications"),
            items: UserDefaults.standard.bool(forKey: "AUNFixtureHeldNotifications")
                ? FixtureNotificationsService.heldComments() : nil)
        services.persistsUploads = false
        let duplicates = FixtureDuplicates(
            failScan: UserDefaults.standard.bool(forKey: "AUNFixtureDuplicateScanFailure"))
        services.duplicates = { _ in duplicates }
        let suggestions = FixturePlaylistSuggestions(mode: FixturePlaylistSuggestions.launchMode)
        services.playlistSuggestions = { _ in suggestions }
        services.deletion = FixtureDeletionService(mode: deletion)
        services.deletionRecords = MemoryDeletionRecords(deletionRecord.map { [$0] } ?? [])
        services.transcription = FixtureTranscriber()
        return services
    }
}

/// Answers every media route with `notFound`, for test stubs of `StudioServicing` that do not serve them.
struct UnavailableStudioRoutes: CaptionsServicing, InstitutionServicing, InsightsServicing, RenditionsServicing {
    func captionVersions(videoID: String, channelID: String?) async throws -> CaptionVersionList { throw CoreError.notFound }
    func captionVersion(videoID: String, id: String, channelID: String?) async throws -> CaptionVersionText {
        throw CoreError.notFound
    }
    func saveCaptionVersion(
        videoID: String, id: String, baseVersion: Int, cues: [CaptionCue], channelID: String?
    ) async throws -> CaptionVersion { throw CoreError.notFound }
    func deleteCaptionVersion(videoID: String, id: String, channelID: String?) async throws { throw CoreError.notFound }
    func publishCaptionVersion(
        videoID: String, id: String, baseVersion: Int, channelID: String?
    ) async throws -> CaptionVersion { throw CoreError.notFound }
    func unpublishCaptionVersion(videoID: String, id: String, channelID: String?) async throws -> CaptionVersion {
        throw CoreError.notFound
    }
    func downloadCaptionVersion(
        videoID: String, id: String, format: CaptionFileFormat, channelID: String?
    ) async throws -> Data { throw CoreError.notFound }
    func startCaptionTranslations(
        videoID: String, source: CaptionVersion, languages: [String], requestID: UUID, channelID: String?
    ) async throws -> [CaptionJob] { throw CoreError.notFound }
    func captionJobs(videoID: String, channelID: String?) async throws -> [CaptionJob] { throw CoreError.notFound }
    func startCaptionJob(videoID: String, language: String, requestID: UUID, channelID: String?) async throws -> CaptionJob {
        throw CoreError.notFound
    }
    func cancelCaptionJob(videoID: String, jobID: String, channelID: String?) async throws -> CaptionJob {
        throw CoreError.notFound
    }
    func captionMinutes(videoID: String, channelID: String?) async throws -> CaptionMinutes { throw CoreError.notFound }
    func submitOnDeviceTranscript(
        videoID: String, language: String, transcript: OnDeviceTranscript, channelID: String?
    ) async throws -> Int { throw CoreError.notFound }
    func brandKit(channelID: String?) async throws -> BrandKitState { throw CoreError.notFound }
    func saveBrandKit(_ kit: BrandKit) async throws -> BrandKit { throw CoreError.notFound }
    func assets(channelID: String?) async throws -> StudioAssetLibrary { throw CoreError.notFound }
    func addAsset(name: String, bytes: Data) async throws -> StudioAsset { throw CoreError.notFound }
    func assetData(id: String, channelID: String?) async throws -> Data { throw CoreError.notFound }
    func deleteAsset(id: String) async throws { throw CoreError.notFound }
    func analyticsSummary(channelID: String?) async throws -> AnalyticsSummary { throw CoreError.notFound }
    func dailyMetrics(channelID: String?, period: DateInterval) async throws -> [DailyMetric] { throw CoreError.notFound }
    func retention(videoID: String, period: DateInterval) async throws -> RetentionCurve { throw CoreError.notFound }
    func createRenditions(
        videoID: String, rungs: [String], files: [StagedFile], encoder: String, channelID: String?
    ) async throws -> RenditionStaging { throw CoreError.notFound }
    func putRenditionFile(
        videoID: String, stagingID: String, file: StagedFile, bytes: Data, channelID: String?
    ) async throws { throw CoreError.notFound }
    func completeRenditions(videoID: String, stagingID: String, channelID: String?) async throws { throw CoreError.notFound }
    func cancelRenditions(videoID: String, stagingID: String, channelID: String?) async throws { throw CoreError.notFound }
}

extension UnavailableStudioRoutes: TagSuggesting {
    func tagSuggestions(channelID: String, query: String, limit: Int, accountID: String?) async throws -> [TagSuggestion] {
        throw CoreError.notFound
    }
    func tagSuggestions(
        channelID: String, for context: TagContext, tags: [String], accountID: String?
    ) async throws -> VideoTagSuggestions { throw CoreError.notFound }
    func tagCounterparts(channelID: String, tags: [String], accountID: String?) async throws -> [TagCounterpart] {
        throw CoreError.notFound
    }
}
