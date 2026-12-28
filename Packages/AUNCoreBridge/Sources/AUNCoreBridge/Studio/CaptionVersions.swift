import Foundation

/// What made a caption version (`kind` in the versions API).
public enum CaptionKind: String, Sendable, Hashable, Codable, CaseIterable {
    case transcribe, translate, upload, device, review
    case imported = "import"
}

/// One version of a video's captions in one language (`GET /api/videos/:id/captions/versions`). A video can have many
/// per language; viewers see at most the published one.
public struct CaptionVersion: Identifiable, Hashable, Sendable, Decodable {
    public enum State: String, Sendable, Hashable, Decodable {
        case inProgress = "in_progress"
        case ready, failed
    }

    public var id: String
    /// The short number people see, counted per video and language ("Version 3").
    public var number: Int
    public var language: String
    /// Nil for a kind this app does not know yet.
    public var kind: CaptionKind?
    /// Counts this version's edits; a save or publish names the one it was made from.
    public var revision: Int
    public var state: State
    /// Why a failed run failed, as a code.
    public var error: String?
    public var edited: Bool
    public var cueCount: Int
    /// Quran suggestions the creator has not accepted yet.
    public var pendingQuran: Int
    /// Lines of a machine translation nobody has checked.
    public var linesNeedingReview: Int
    public var createdAt: Date?
    public var updatedAt: Date?
    public var createdBy: String?
    public var jobID: String?
    /// What a translation was made from. The language and number stay when that version is deleted.
    public var sourceVersionID: String?
    public var sourceLanguage: String?
    public var sourceNumber: Int?
    public var published: Bool
    public var publishedAt: Date?
    public var publishedRevision: Int?

    public init(
        id: String, number: Int, language: String, kind: CaptionKind?, revision: Int = 1, state: State = .ready,
        error: String? = nil, edited: Bool = false, cueCount: Int = 0, pendingQuran: Int = 0, linesNeedingReview: Int = 0,
        createdAt: Date? = nil,
        updatedAt: Date? = nil, createdBy: String? = nil, jobID: String? = nil, sourceVersionID: String? = nil,
        sourceLanguage: String? = nil, sourceNumber: Int? = nil, published: Bool = false, publishedAt: Date? = nil,
        publishedRevision: Int? = nil
    ) {
        self.id = id
        self.number = number
        self.language = language
        self.kind = kind
        self.revision = revision
        self.state = state
        self.error = error
        self.edited = edited
        self.cueCount = cueCount
        self.pendingQuran = pendingQuran
        self.linesNeedingReview = linesNeedingReview
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.createdBy = createdBy
        self.jobID = jobID
        self.sourceVersionID = sourceVersionID
        self.sourceLanguage = sourceLanguage
        self.sourceNumber = sourceNumber
        self.published = published
        self.publishedAt = publishedAt
        self.publishedRevision = publishedRevision
    }

    enum CodingKeys: String, CodingKey {
        case id, number, language, kind, state, error, edited, cues, cueCount, pendingQuran, linesNeedingReview, createdAt,
            updatedAt
        case createdBy, sourceLanguage, sourceNumber, published, publishedAt
        case revision = "version"
        case jobID = "jobId"
        case sourceVersionID = "sourceVersionId"
        case publishedRevision = "publishedVersion"
    }
    private struct Person: Decodable { let name: String? }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        number = try c.decodeIfPresent(Int.self, forKey: .number) ?? 1
        language = try c.decode(String.self, forKey: .language)
        kind = try? c.decodeIfPresent(CaptionKind.self, forKey: .kind)
        revision = try c.decodeIfPresent(Int.self, forKey: .revision) ?? 1
        state = (try? c.decodeIfPresent(State.self, forKey: .state)) ?? .ready
        error = try c.decodeIfPresent(String.self, forKey: .error)
        edited = try c.decodeIfPresent(Bool.self, forKey: .edited) ?? false
        // The list sends `cues` as a count; one version sends the cue array and `cueCount`.
        cueCount = (try? c.decodeIfPresent(Int.self, forKey: .cueCount)) ?? (try? c.decodeIfPresent(Int.self, forKey: .cues)) ?? 0
        pendingQuran = try c.decodeIfPresent(Int.self, forKey: .pendingQuran) ?? 0
        linesNeedingReview = try c.decodeIfPresent(Int.self, forKey: .linesNeedingReview) ?? 0
        createdAt = try? c.decodeIfPresent(Date.self, forKey: .createdAt)
        updatedAt = try? c.decodeIfPresent(Date.self, forKey: .updatedAt)
        createdBy = (try? c.decodeIfPresent(Person.self, forKey: .createdBy))?.name
        jobID = try c.decodeIfPresent(String.self, forKey: .jobID)
        sourceVersionID = try c.decodeIfPresent(String.self, forKey: .sourceVersionID)
        sourceLanguage = try c.decodeIfPresent(String.self, forKey: .sourceLanguage)
        sourceNumber = try c.decodeIfPresent(Int.self, forKey: .sourceNumber)
        published = try c.decodeIfPresent(Bool.self, forKey: .published) ?? false
        publishedAt = try? c.decodeIfPresent(Date.self, forKey: .publishedAt)
        publishedRevision = try c.decodeIfPresent(Int.self, forKey: .publishedRevision)
    }

    /// Published, and edited since: viewers still see it as it was.
    public var editedSincePublishing: Bool { published && publishedRevision.map { $0 != revision } ?? false }

    /// The only draft of a language on a server without versions. It has no number, no id to copy and no Unpublish.
    public var isDraft: Bool { id.hasPrefix(Self.draftPrefix) }
    static let draftPrefix = "draft:"

    init(draft: CaptionDraftSummary) {
        let kind: CaptionKind? =
            switch draft.origin {
            case .transcription: .transcribe
            case .translation: .translate
            case .onDevice: .device
            case .reviewTranscript: .review
            case nil: nil
            }
        self.init(
            id: Self.draftPrefix + draft.language, number: 1, language: draft.language, kind: kind, revision: draft.version,
            edited: draft.edited, cueCount: draft.cueCount, pendingQuran: draft.pendingQuran, updatedAt: draft.updatedAt,
            published: draft.isPublished, publishedAt: draft.publishedAt, publishedRevision: draft.publishedVersion)
    }
}

/// Every version of a video's captions, newest first.
public struct CaptionVersionList: Hashable, Sendable, Decodable {
    public var versions: [CaptionVersion]
    /// Transcripts a server without versions is still turning into drafts; empty elsewhere.
    public var claims: [CaptionClaim]

    public init(versions: [CaptionVersion], claims: [CaptionClaim] = []) {
        self.versions = versions
        self.claims = claims
    }

    enum CodingKeys: String, CodingKey { case versions }

    public init(from decoder: any Decoder) throws {
        versions = try decoder.container(keyedBy: CodingKeys.self).decode([CaptionVersion].self, forKey: .versions)
        claims = []
    }
}

/// One version with its lines (`GET …/captions/versions/:id`).
public struct CaptionVersionText: Hashable, Sendable, Decodable {
    public var version: CaptionVersion
    public var cues: [CaptionCue]

    public init(version: CaptionVersion, cues: [CaptionCue]) {
        self.version = version
        self.cues = cues
    }

    enum CodingKeys: String, CodingKey { case cues }

    public init(from decoder: any Decoder) throws {
        version = try CaptionVersion(from: decoder)
        cues = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent([CaptionCue].self, forKey: .cues) ?? []
    }
}

/// The file formats a version downloads as.
public enum CaptionFileFormat: String, Sendable, CaseIterable { case vtt, srt }

extension NativeStudioService {
    struct VersionEnvelope: Decodable { let version: CaptionVersion }
    private struct BaseVersion: Encodable { let baseVersion: Int }
    private struct SaveBody: Encodable {
        let baseVersion: Int
        let cues: [CaptionCue]
    }

    private func versions(_ videoID: String) -> String { "\(captions(videoID))/versions" }
    private func version(_ videoID: String, _ id: String) -> String { "\(versions(videoID))/\(Self.segment(id))" }
    private func draft(_ videoID: String, _ language: String) -> String {
        "\(captions(videoID))/drafts/\(Self.segment(language))"
    }

    public func captionVersions(videoID: String, channelID: String?) async throws -> CaptionVersionList {
        do {
            return try await client.send(.get, versions(videoID), channelID: channelID, as: Success<CaptionVersionList>.self)
                .data
        } catch CoreError.notFound {
            // A server without versions keeps one draft per language. A video that is not there answers 404 here too.
            let drafts = try await client.send(
                .get, "\(captions(videoID))/drafts", channelID: channelID, as: Success<CaptionDraftList>.self
            ).data
            return CaptionVersionList(versions: drafts.drafts.map(CaptionVersion.init(draft:)), claims: drafts.claims)
        }
    }

    public func captionVersion(videoID: String, id: String, channelID: String?) async throws -> CaptionVersionText {
        if let language = CaptionVersion.draftLanguage(of: id) {
            let draft = try await client.send(
                .get, draft(videoID, language), channelID: channelID, as: Success<CaptionDraft>.self
            ).data
            return CaptionVersionText(version: CaptionVersion(draft: draft.summary), cues: draft.cues)
        }
        return try await client.send(.get, version(videoID, id), channelID: channelID, as: Success<CaptionVersionText>.self).data
    }

    public func saveCaptionVersion(
        videoID: String, id: String, baseVersion: Int, cues: [CaptionCue], channelID: String?
    ) async throws -> CaptionVersion {
        let body = SaveBody(baseVersion: baseVersion, cues: CueEditing.forSaving(cues))
        if let language = CaptionVersion.draftLanguage(of: id) {
            return CaptionVersion(
                draft: try await client.send(
                    .put, draft(videoID, language), channelID: channelID, body: body, as: Success<CaptionDraftSummary>.self
                ).data)
        }
        return try await client.send(
            .put, version(videoID, id), channelID: channelID, body: body, as: Success<CaptionVersion>.self
        ).data
    }

    public func deleteCaptionVersion(videoID: String, id: String, channelID: String?) async throws {
        let path = CaptionVersion.draftLanguage(of: id).map { draft(videoID, $0) } ?? version(videoID, id)
        try await client.sendRaw(.delete, path, channelID: channelID)
    }

    private struct PublishedDraft: Decodable { let draft: CaptionDraftSummary }

    public func publishCaptionVersion(
        videoID: String, id: String, baseVersion: Int, channelID: String?
    ) async throws -> CaptionVersion {
        let body = BaseVersion(baseVersion: baseVersion)
        if let language = CaptionVersion.draftLanguage(of: id) {
            // Without versions, publishing over an uploaded file would lose it, so the server's refusal stands.
            return CaptionVersion(
                draft: try await client.send(
                    .post, "\(draft(videoID, language))/publish", channelID: channelID, body: body,
                    as: Success<PublishedDraft>.self
                ).data.draft)
        }
        return try await client.send(
            .post, "\(version(videoID, id))/publish", channelID: channelID, body: body, as: Success<VersionEnvelope>.self
        ).data.version
    }

    public func unpublishCaptionVersion(videoID: String, id: String, channelID: String?) async throws -> CaptionVersion {
        try await client.send(
            .post, "\(version(videoID, id))/unpublish", channelID: channelID, as: Success<VersionEnvelope>.self
        ).data.version
    }

    public func downloadCaptionVersion(
        videoID: String, id: String, format: CaptionFileFormat, channelID: String?
    ) async throws -> Data {
        let path = CaptionVersion.draftLanguage(of: id).map { draft(videoID, $0) } ?? version(videoID, id)
        return try await client.sendRaw(
            .get, "\(path)/download", query: [URLQueryItem(name: "format", value: format.rawValue)], channelID: channelID)
    }

    private struct TranslateBody: Encodable {
        let sourceLanguage: String
        let sourceVersionId: String?
        let languages: [String]
        let requestId: String
    }
    private struct TranslationJobs: Decodable { let jobs: [CaptionJob] }

    public func startCaptionTranslations(
        videoID: String, source: CaptionVersion, languages: [String], requestID: UUID, channelID: String?
    ) async throws -> [CaptionJob] {
        try await client.send(
            .post, "\(captions(videoID))/translations", channelID: channelID,
            body: TranslateBody(
                sourceLanguage: source.language, sourceVersionId: source.isDraft ? nil : source.id, languages: languages,
                requestId: requestID.uuidString.lowercased()),
            as: Success<TranslationJobs>.self
        ).data.jobs
    }
}

extension CaptionVersion {
    static func draftLanguage(of id: String) -> String? {
        id.hasPrefix(draftPrefix) ? String(id.dropFirst(draftPrefix.count)) : nil
    }
}
