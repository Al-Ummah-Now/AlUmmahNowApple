import Foundation

/// The caption versions of the fixture video, which fixture actions change as the server would.
///
/// `-AUNFixtureCaptionsWaiting YES`: a new run waits to start. `-AUNFixtureCaptionRuns YES`: one run is under way and one
/// has failed. `-AUNFixtureCaptionDrafts YES`: a server without versions, with one draft per language.
struct FixtureCaptions: Sendable {
    private(set) var texts: [CaptionVersionText]
    private(set) var jobs: [CaptionJob] = []
    private var requests: [UUID: [CaptionJob]] = [:]
    private var made = 0

    private static func flag(_ name: String) -> Bool { UserDefaults.standard.bool(forKey: name) }
    private static func date(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }
    private static func id(_ index: Int) -> String { "cv_01KDJ4Q8Z3M7X5T9RWN2B6CH\(10 + index)" }

    private static let arabic: [CaptionCue] = {
        let lines = [
            ("بسم الله، نبدأ اليوم بتفسير سورة الكهف.", 0, 3_200),
            ("وهي سورة مكية، عدد آياتها مئة وعشر آيات.", 3_200, 7_000),
            ("نقرأ أولًا الآيات الأولى منها.", 7_000, 9_800),
        ]
        return lines.enumerated().map { index, item in
            CaptionCue(id: "c\(index + 1)", startMs: item.1, endMs: item.2, segments: [.speech(item.0)])
        } + [
            CaptionCue(
                id: "c4", startMs: 9_800, endMs: 15_000,
                segments: [.quran(CaptionQuranSegment(range: "18:1:1-18:1:12", status: "confirmed"))])
        ]
    }()
    private static let english: [CaptionCue] = [
        CaptionCue(
            id: "c1", startMs: 0, endMs: 3_200,
            segments: [.speech("In the name of Allah, today we begin the tafsir of Surah Al-Kahf.")]),
        CaptionCue(
            id: "c2", startMs: 3_200, endMs: 7_000, segments: [.speech("It is a Makki surah of one hundred and ten ayat.")]),
    ]

    init() {
        let ar = Self.arabic
        let en = Self.english
        if Self.flag("AUNFixtureCaptionDrafts") {
            texts = [
                CaptionVersionText(
                    version: CaptionVersion(
                        draft: CaptionDraftSummary(
                            language: "ar", version: 3, origin: .onDevice, edited: true, cueCount: ar.count, pendingQuran: 1,
                            updatedAt: Self.date(1_794_100_000))), cues: ar),
                CaptionVersionText(
                    version: CaptionVersion(
                        draft: CaptionDraftSummary(
                            language: "en", version: 2, origin: .translation, cueCount: en.count,
                            updatedAt: Self.date(1_794_050_000), publishedVersion: 2, publishedAt: Self.date(1_794_060_000),
                            track: .machine)), cues: en),
            ]
            return
        }
        texts = [
            CaptionVersionText(
                version: CaptionVersion(
                    id: Self.id(5), number: 2, language: "en", kind: .translate, cueCount: en.count, linesNeedingReview: 2,
                    createdAt: Self.date(1_794_110_000), sourceVersionID: Self.id(3), sourceLanguage: "ar", sourceNumber: 3),
                cues: en),
            CaptionVersionText(
                version: CaptionVersion(
                    id: Self.id(4), number: 4, language: "ar", kind: .transcribe, cueCount: ar.count, pendingQuran: 1,
                    createdAt: Self.date(1_794_100_000)), cues: ar),
            CaptionVersionText(
                version: CaptionVersion(
                    id: Self.id(3), number: 3, language: "ar", kind: .device, revision: 3, edited: true, cueCount: ar.count,
                    createdAt: Self.date(1_794_050_000), published: true, publishedAt: Self.date(1_794_060_000),
                    publishedRevision: 3), cues: ar),
            CaptionVersionText(
                version: CaptionVersion(
                    id: Self.id(2), number: 1, language: "en", kind: .translate, revision: 2, edited: true, cueCount: en.count,
                    createdAt: Self.date(1_794_000_000), sourceVersionID: Self.id(1), sourceLanguage: "ar", sourceNumber: 2,
                    published: true, publishedAt: Self.date(1_794_010_000), publishedRevision: 1), cues: en),
            CaptionVersionText(
                version: CaptionVersion(
                    id: Self.id(1), number: 2, language: "ar", kind: .upload, cueCount: ar.count,
                    createdAt: Self.date(1_793_900_000)), cues: ar),
            CaptionVersionText(
                version: CaptionVersion(
                    id: Self.id(0), number: 1, language: "ar", kind: .review, cueCount: ar.count,
                    createdAt: Self.date(1_793_800_000)), cues: ar),
        ]
        if Self.flag("AUNFixtureCaptionRuns") {
            _ = start("ar", request: UUID())
            _ = translate(from: texts[2].version, into: ["fr"], request: UUID())
            jobs[0].status = .failed
            jobs[0].error = "translation_failed"
            texts[0].version.state = .failed
        }
    }

    func list() -> CaptionVersionList { CaptionVersionList(versions: texts.map(\.version)) }

    private func index(_ id: String) throws -> Int {
        guard let index = texts.firstIndex(where: { $0.version.id == id }) else { throw CoreError.notFound }
        return index
    }

    func text(_ id: String) throws -> CaptionVersionText { texts[try index(id)] }

    mutating func save(_ id: String, base: Int, cues: [CaptionCue]) throws -> CaptionVersion {
        let index = try index(id)
        guard texts[index].version.revision == base else { throw CoreError.conflict("draft_conflict") }
        texts[index].cues = CueEditing.forSaving(cues)
        texts[index].version.revision += 1
        texts[index].version.edited = true
        texts[index].version.cueCount = texts[index].cues.count
        texts[index].version.updatedAt = Date()
        return texts[index].version
    }

    mutating func publish(_ id: String, base: Int) throws -> CaptionVersion {
        let index = try index(id)
        guard texts[index].version.revision == base else { throw CoreError.conflict("draft_conflict") }
        for other in texts.indices where texts[other].version.language == texts[index].version.language {
            texts[other].version.published = other == index
            texts[other].version.publishedAt = other == index ? Date() : nil
            texts[other].version.publishedRevision = other == index ? base : nil
        }
        return texts[index].version
    }

    mutating func unpublish(_ id: String) throws -> CaptionVersion {
        let index = try index(id)
        texts[index].version.published = false
        texts[index].version.publishedAt = nil
        texts[index].version.publishedRevision = nil
        return texts[index].version
    }

    mutating func delete(_ id: String) throws {
        let index = try index(id)
        if texts[index].version.published, !texts[index].version.isDraft { throw CoreError.conflict("version_published") }
        texts.remove(at: index)
    }

    func file(_ id: String, _ format: CaptionFileFormat) throws -> Data {
        let text = try text(id)
        return Data(((format == .vtt ? "WEBVTT\n\n" : "") + text.cues.map(\.speechText).joined(separator: "\n\n")).utf8)
    }

    /// The same press sent again answers with the run it started.
    mutating func start(_ language: String, request: UUID) -> CaptionJob {
        if let sent = requests[request]?.first { return sent }
        let job = run(kind: .transcribe, language: language, source: nil)
        requests[request] = [job]
        return job
    }

    mutating func translate(from source: CaptionVersion, into languages: [String], request: UUID) -> [CaptionJob] {
        if let sent = requests[request] { return sent }
        let started = languages.map { run(kind: .translate, language: $0, source: source) }
        requests[request] = started
        return started
    }

    private mutating func run(kind: CaptionJob.Kind, language: String, source: CaptionVersion?) -> CaptionJob {
        made += 1
        let waits = Self.flag("AUNFixtureCaptionsWaiting")
        let now = Self.date(1_794_120_000 + Double(made))
        let version = CaptionVersion(
            id: Self.id(10 + made),
            number: (texts.map(\.version).filter { $0.language == language }.map(\.number).max() ?? 0) + 1,
            language: language, kind: kind == .translate ? .translate : .transcribe, state: .inProgress, createdAt: now,
            jobID: "fixture-job-\(made)", sourceVersionID: source?.id, sourceLanguage: source?.language,
            sourceNumber: source?.number)
        let working: CaptionJob.Status = kind == .translate ? .translating : .transcribing
        let job = CaptionJob(
            id: "fixture-job-\(made)", kind: kind, language: language, versionID: version.id, sourceLanguage: source?.language,
            sourceVersionID: source?.id, status: waits ? .waitingBudget : working,
            progress: waits ? nil : .init(done: 2, total: 9), minutesReserved: 12, createdAt: now)
        texts.insert(CaptionVersionText(version: version, cues: []), at: 0)
        jobs.insert(job, at: 0)
        return job
    }

    mutating func cancel(_ id: String) throws -> CaptionJob {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { throw CoreError.notFound }
        jobs[index].status = .cancelled
        texts.removeAll { $0.version.jobID == id }
        return jobs[index]
    }

    /// A transcript made on this computer becomes a version at once.
    mutating func submit(_ transcript: OnDeviceTranscript, language: String) {
        let request = UUID(uuidString: transcript.requestId)
        if let request, requests[request] != nil { return }
        if let request { requests[request] = [] }
        made += 1
        let cues = transcript.segments.enumerated().map { index, segment in
            CaptionCue(id: "c\(index + 1)", startMs: segment.startMs, endMs: segment.endMs, segments: [.speech(segment.text)])
        }
        let version = CaptionVersion(
            id: Self.id(10 + made),
            number: (texts.map(\.version).filter { $0.language == language }.map(\.number).max() ?? 0) + 1,
            language: language, kind: .device, cueCount: cues.count, createdAt: Self.date(1_794_120_000 + Double(made)))
        texts.insert(CaptionVersionText(version: version, cues: cues), at: 0)
    }
}
