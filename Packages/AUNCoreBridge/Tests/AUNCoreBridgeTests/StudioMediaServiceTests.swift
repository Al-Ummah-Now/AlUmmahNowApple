import Foundation
import Testing

@testable import AUNCoreBridge

/// The captions, institution, insights and renditions routes against a fake HTTP server.
struct StudioMediaServiceTests {
    private let base = URL(string: "https://videos.api.qa.alummahnow.net")!

    private func service(_ handler: @escaping StubURLProtocol.Handler) -> NativeStudioService {
        NativeStudioService(
            baseURL: base, accounts: FixtureAccountService(signedIn: [FixtureAccountService.creator]),
            session: StubURLProtocol.session(handler: handler))
    }

    private func json(_ text: String, status: Int = 200) -> (Int, [String: String], Data) {
        (status, ["Content-Type": "application/json"], Data(text.utf8))
    }

    private func object(_ request: URLRequest) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: StubURLProtocol.body(of: request)) as? [String: Any]) ?? [:]
    }

    private func parsed(_ data: Data) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    // MARK: Captions

    private static let version = """
        {"id":"cv_01KDJ4Q8Z3M7X5T9RWN2B6CH13","number":3,"videoId":"v1","language":"ar","kind":"device","version":4,
         "state":"ready","edited":true,"cues":12,"pendingQuran":2,"linesNeedingReview":0,
         "createdAt":"2026-12-28T10:00:00.000Z","updatedAt":"2026-12-28T11:00:00.000Z","createdBy":{"id":"u1","name":"Aisha"},
         "published":true,"publishedAt":"2026-12-28T10:30:00.000Z","publishedVersion":3}
        """

    @Test func versionsDecodeAndActAsTheChannel() async throws {
        let list = try await service { request in
            #expect(request.url?.path() == "/api/videos/v1/captions/versions")
            #expect(request.value(forHTTPHeaderField: "channelId") == "c1")
            return json(
                """
                {"success":true,"data":{"versions":[
                  {"id":"cv_b","number":1,"videoId":"v1","language":"en","kind":"translate","version":1,"state":"in_progress",
                   "edited":false,"cues":0,"pendingQuran":0,"linesNeedingReview":0,"createdAt":"2026-12-28T12:00:00Z",
                   "updatedAt":"2026-12-28T12:00:00Z","jobId":"j1","sourceVersionId":"cv_a","sourceLanguage":"ar",
                   "sourceNumber":3,"published":false},
                  \(Self.version),
                  {"id":"cv_c","number":1,"language":"fr","kind":"something_new","state":"later","published":false}
                ]}}
                """)
        }.captionVersions(videoID: "v1", channelID: "c1").versions
        #expect(list.map(\.number) == [1, 3, 1])
        #expect(list[0].state == .inProgress)
        #expect(list[0].jobID == "j1")
        #expect(list[0].sourceVersionID == "cv_a")
        #expect(list[0].sourceNumber == 3)
        #expect(list[1].kind == .device)
        #expect(list[1].cueCount == 12)
        #expect(list[1].createdBy == "Aisha")
        #expect(list[1].published)
        #expect(list[1].editedSincePublishing)
        #expect(!list[1].isDraft)
        #expect(list[2].kind == nil)
        #expect(list[2].state == .ready)
    }

    /// A server without versions answers 404: its drafts become one version per language, with their own routes.
    @Test func aServerWithoutVersionsKeepsWorkingWithItsDrafts() async throws {
        let asked = LockedBox<[String]>([])
        let studio = service { request in
            asked.value.append("\(request.httpMethod ?? "") \(request.url?.path() ?? "")")
            switch (request.httpMethod, request.url?.path()) {
            case ("GET", "/api/videos/v1/captions/versions"): return json(#"{"success":false,"error":"Not Found"}"#, status: 404)
            case ("GET", "/api/videos/v1/captions/drafts"):
                return json(
                    """
                    {"success":true,"data":{"drafts":[
                      {"language":"ar","version":3,"origin":"on_device","edited":true,"cues":12,"pendingQuran":2,"track":"none"},
                      {"language":"en","version":2,"origin":"translation","cues":9,"publishedVersion":1,"track":"machine"},
                      {"language":"fr","version":1,"origin":"something_new","cues":1,"updatedAt":"x","track":"later"}
                    ],"claims":[{"language":"ur","status":"queued"}],"transcriptAvailable":true}}
                    """)
            case ("GET", "/api/videos/v1/captions/drafts/ar"):
                return json(
                    #"{"success":true,"data":{"language":"ar","version":3,"cueCount":1,"cues":[{"id":"c1","startMs":0,"endMs":900,"segments":[{"type":"speech","text":"x"}]}]}}"#
                )
            case ("POST", "/api/videos/v1/captions/drafts/ar/publish"):
                return json(
                    #"{"success":true,"data":{"draft":{"language":"ar","version":3,"cues":12,"publishedVersion":3,"track":"machine"}}}"#
                )
            default: return json(#"{"success":true,"data":{"language":"ar","version":4,"cues":12,"edited":true}}"#)
            }
        }
        let list = try await studio.captionVersions(videoID: "v1", channelID: nil)
        #expect(list.claims == [CaptionClaim(language: "ur", status: .queued)])
        #expect(list.versions.map(\.language) == ["ar", "en", "fr"])
        #expect(list.versions.allSatisfy { $0.isDraft })
        #expect(list.versions.map(\.kind) == [.device, .translate, nil])
        #expect(list.versions[1].published)
        #expect(list.versions[1].editedSincePublishing)
        let id = list.versions[0].id
        #expect(try await studio.captionVersion(videoID: "v1", id: id, channelID: nil).cues.count == 1)
        #expect(
            try await studio.saveCaptionVersion(videoID: "v1", id: id, baseVersion: 3, cues: [], channelID: nil).revision == 4)
        #expect(try await studio.publishCaptionVersion(videoID: "v1", id: id, baseVersion: 3, channelID: nil).published)
        _ = try await studio.downloadCaptionVersion(videoID: "v1", id: id, format: .vtt, channelID: nil)
        try await studio.deleteCaptionVersion(videoID: "v1", id: id, channelID: nil)
        let drafts = "/api/videos/v1/captions/drafts"
        #expect(
            asked.value == [
                "GET /api/videos/v1/captions/versions", "GET \(drafts)", "GET \(drafts)/ar", "PUT \(drafts)/ar",
                "POST \(drafts)/ar/publish", "GET \(drafts)/ar/download", "DELETE \(drafts)/ar",
            ])
    }

    @Test func aFeatureThatIsOffIsNotAnOldServer() async {
        await #expect(throws: CoreError.featureOff) {
            try await service { _ in json(#"{"success":false,"error":"feature_off","code":"feature_off"}"#, status: 404) }
                .captionVersions(videoID: "v1", channelID: nil)
        }
    }

    @Test func oneVersionKeepsQuranSegmentsExactlyWhenSaved() async throws {
        let text = try await service { request in
            #expect(request.url?.path() == "/api/videos/v1/captions/versions/cv_a")
            return json(
                """
                {"success":true,"data":{"id":"cv_a","number":3,"language":"ar","kind":"transcribe","version":4,"state":"ready",
                "edited":false,"cueCount":2,"pendingQuran":1,"published":false,"cues":[
                  {"id":"c1","startMs":0,"endMs":2000,"segments":[{"type":"speech","text":"بسم الله"}]},
                  {"id":"c2","startMs":2000,"endMs":9000,"segments":[{"type":"quran","range":"1:1:1-1:1:4","status":"review",
                   "alternatives":["27:30:3-27:30:6"],"heard":"بسم الله الرحمن الرحيم"},{"type":"speech","text":"  "}]}
                ]}}
                """)
        }.captionVersion(videoID: "v1", id: "cv_a", channelID: nil)
        #expect(text.version.cueCount == 2)
        #expect(text.version.revision == 4)
        #expect(text.cues[1].hasQuran)
        let sent = LockedBox<Data>(Data())
        let saved = try await service { request in
            #expect(request.httpMethod == "PUT")
            #expect(request.url?.path() == "/api/videos/v1/captions/versions/cv_a")
            sent.value = StubURLProtocol.body(of: request)
            return json("{\"success\":true,\"data\":\(Self.version)}")
        }.saveCaptionVersion(videoID: "v1", id: "cv_a", baseVersion: 4, cues: text.cues, channelID: nil)
        #expect(saved.number == 3)
        #expect(parsed(sent.value)["baseVersion"] as? Int == 4)
        let cues = parsed(sent.value)["cues"] as? [[String: Any]] ?? []
        let quran = (cues.last?["segments"] as? [[String: Any]])?.first ?? [:]
        #expect(quran["type"] as? String == "quran")
        #expect(quran["range"] as? String == "1:1:1-1:1:4")
        #expect(quran["status"] as? String == "review")
        #expect(quran["alternatives"] as? [String] == ["27:30:3-27:30:6"])
        #expect(quran["heard"] as? String == "بسم الله الرحمن الرحيم")
        // The blank speech segment is dropped before saving; the server refuses empty text.
        #expect((cues.last?["segments"] as? [Any])?.count == 1)
    }

    @Test func publishUnpublishDownloadAndDeleteNameTheVersion() async throws {
        let asked = LockedBox<[String]>([])
        let sent = LockedBox<Data>(Data())
        let studio = service { request in
            asked.value.append("\(request.httpMethod ?? "") \(request.url?.path() ?? "")?\(request.url?.query() ?? "")")
            if request.url?.path().hasSuffix("/publish") == true { sent.value = StubURLProtocol.body(of: request) }
            return json("{\"success\":true,\"data\":{\"version\":\(Self.version)}}")
        }
        #expect(try await studio.publishCaptionVersion(videoID: "v1", id: "cv_a", baseVersion: 3, channelID: nil).published)
        #expect(parsed(sent.value)["baseVersion"] as? Int == 3)
        _ = try await studio.unpublishCaptionVersion(videoID: "v1", id: "cv_a", channelID: nil)
        _ = try await studio.downloadCaptionVersion(videoID: "v1", id: "cv_a", format: .srt, channelID: nil)
        try await studio.deleteCaptionVersion(videoID: "v1", id: "cv_a", channelID: nil)
        let path = "/api/videos/v1/captions/versions/cv_a"
        #expect(
            asked.value == [
                "POST \(path)/publish?", "POST \(path)/unpublish?", "GET \(path)/download?format=srt", "DELETE \(path)?",
            ])
    }

    @Test func conflictsCarryTheServerCode() async {
        await #expect(throws: CoreError.conflict("draft_conflict")) {
            try await service { _ in json(#"{"success":false,"error":"draft_conflict","version":7}"#, status: 409) }
                .publishCaptionVersion(videoID: "v1", id: "cv_a", baseVersion: 6, channelID: nil)
        }
        await #expect(throws: CoreError.conflict("version_published")) {
            try await service { _ in json(#"{"success":false,"error":"version_published"}"#, status: 409) }
                .deleteCaptionVersion(videoID: "v1", id: "cv_a", channelID: nil)
        }
        await #expect(throws: CoreError.notFound) {
            try await service { _ in json(#"{"success":false,"error":"version_not_found"}"#, status: 404) }
                .captionVersion(videoID: "v1", id: "cv_a", channelID: nil)
        }
    }

    @Test func onDeviceTranscriptSendsSegmentsEngineAndItsRequest() async throws {
        let sent = LockedBox<Data>(Data())
        let request = UUID()
        let count = try await service { request in
            #expect(request.httpMethod == "POST")
            #expect(request.url?.path() == "/api/videos/v1/captions/drafts/ar/transcript")
            sent.value = StubURLProtocol.body(of: request)
            return json(
                #"{"success":true,"data":{"status":"queued","segments":2,"versionId":"cv_a","number":3}}"#, status: 202)
        }.submitOnDeviceTranscript(
            videoID: "v1", language: "ar",
            transcript: OnDeviceTranscript(
                segments: [
                    TranscriptSegment(startMs: 0, endMs: 1500, text: "السلام عليكم"),
                    TranscriptSegment(startMs: 1500, endMs: 3000, text: "ورحمة الله"),
                ],
                engine: TranscriptEngine(model: "large-v3-turbo-q5_0"), requestID: request),
            channelID: "c1")
        #expect(count == 2)
        #expect((parsed(sent.value)["segments"] as? [[String: Any]])?.first?["text"] as? String == "السلام عليكم")
        #expect(
            (parsed(sent.value)["engine"] as? [String: String]) == ["provider": "whisper.cpp", "model": "large-v3-turbo-q5_0"])
        #expect(parsed(sent.value)["requestId"] as? String == request.uuidString.lowercased())
        #expect(parsed(sent.value)["replace"] == nil)
    }

    @Test func translationsNameTheirSourceVersionAndRequest() async throws {
        let sent = LockedBox<Data>(Data())
        let request = UUID()
        let studio = service { request in
            #expect(request.url?.path() == "/api/videos/v1/captions/translations")
            sent.value = StubURLProtocol.body(of: request)
            return json(
                """
                {"success":true,"data":{"jobs":[{"id":"j1","kind":"translate","language":"en","sourceLanguage":"ar",
                "sourceVersionId":"cv_a","versionId":"cv_b","status":"translating","progress":{"done":1,"total":4}}]}}
                """, status: 202)
        }
        let source = CaptionVersion(id: "cv_a", number: 3, language: "ar", kind: .transcribe)
        let jobs = try await studio.startCaptionTranslations(
            videoID: "v1", source: source, languages: ["en"], requestID: request, channelID: nil)
        #expect(jobs.first?.kind == .translate)
        #expect(jobs.first?.status == .translating)
        #expect(jobs.first?.versionID == "cv_b")
        #expect(jobs.first?.sourceVersionID == "cv_a")
        #expect(jobs.first?.isActive == true)
        #expect(parsed(sent.value)["sourceLanguage"] as? String == "ar")
        #expect(parsed(sent.value)["sourceVersionId"] as? String == "cv_a")
        #expect(parsed(sent.value)["languages"] as? [String] == ["en"])
        #expect(parsed(sent.value)["requestId"] as? String == request.uuidString.lowercased())
    }

    @Test func jobsAndMinutes() async throws {
        let sent = LockedBox<Data>(Data())
        let press = UUID()
        let job = try await service { request in
            #expect(request.url?.path() == "/api/videos/v1/captions/jobs")
            sent.value = StubURLProtocol.body(of: request)
            return json(
                """
                {"success":true,"data":{"existing":false,"job":{"id":"j1","versionId":"cv_a","videoId":"v1","language":"ar","replace":false,
                "status":"waiting_budget","progress":null,"minutesReserved":12,"minutesCharged":null,"waived":false,
                "error":null,"createdAt":"2026-11-14T10:00:00Z","updatedAt":"2026-11-14T10:00:00Z","finishedAt":null}}}
                """, status: 202)
        }.startCaptionJob(videoID: "v1", language: "ar", requestID: press, channelID: nil)
        #expect(parsed(sent.value)["requestId"] as? String == press.uuidString.lowercased())
        #expect(job.versionID == "cv_a")
        #expect(job.kind == .transcribe)
        #expect(job.status == .waitingBudget)
        #expect(job.isActive)
        let minutes = try await service { _ in
            json(
                """
                {"success":true,"data":{"minutesNeeded":12,"translation":{"languages":["en","fr"],"maxLanguages":5,"existing":["en"]},
                "usage":{"period":"2026-11","resetsAt":"2026-12-01T00:00:00Z",
                "unlimited":false,"via":"tier","tierMinutes":300,"monthGranted":0,"monthLimit":300,"monthUsed":84,
                "packsRemaining":0,"overdraft":0,"held":12,"remaining":216,"warning":false}}}
                """)
        }.captionMinutes(videoID: "v1", channelID: nil)
        #expect(minutes.remaining == 216)
        #expect(minutes.minutesNeeded == 12)
        #expect(
            minutes.translation == CaptionTranslationChoices(languages: ["en", "fr"], maxLanguages: 5, existing: ["en"]))
        #expect(minutes.canStart)
        #expect(!minutes.hasNoPlan)
    }

    @Test func pathSegmentsCannotEscapeTheRoute() async throws {
        _ = try? await service { request in
            #expect(request.url?.path() == "/api/videos/_invalid_/captions/versions")
            return json(#"{"success":true,"data":{"versions":[]}}"#)
        }.captionVersions(videoID: "../admin", channelID: nil)
    }

    // MARK: Institution

    @Test func brandKitRoundTripsAndTeamMembersReadOnly() async throws {
        let state = try await service { request in
            #expect(request.url?.path() == "/api/studio/brand-kit")
            #expect(request.value(forHTTPHeaderField: "channelId") == "c2")
            return json(
                """
                {"success":true,"data":{"saved":true,"canEdit":false,"kit":{"name":{"ar":"الأمة"},
                "colors":{"primary":"#ffa037","secondary":"#093041","text":"#f7f1e8","background":"#093041"},
                "logo":"0123456789abcdef","lowerThird":{"style":"box","position":"end"},"watermark":"bottom-end"}}}
                """)
        }.brandKit(channelID: "c2")
        #expect(!state.canEdit)
        #expect(state.kit.lowerThird == .init(style: .box, position: .end))
        #expect(state.kit.watermark == .bottomEnd)
        #expect(state.kit.displayName(.en) == "الأمة")
        let sent = LockedBox<Data>(Data())
        var kit = state.kit
        kit.name.en = "The Ummah"
        _ = try await service { request in
            #expect(request.httpMethod == "PUT")
            #expect(request.value(forHTTPHeaderField: "channelId") == nil)
            sent.value = StubURLProtocol.body(of: request)
            return json(#"{"success":true,"data":{"kit":\#(String(data: StubURLProtocol.body(of: request), encoding: .utf8)!)}}"#)
        }.saveBrandKit(kit)
        #expect((parsed(sent.value)["name"] as? [String: String])?["en"] == "The Ummah")
        #expect(parsed(sent.value)["watermark"] as? String == "bottom-end")
        await #expect(throws: CoreError.forbidden) {
            try await service { _ in json(#"{"success":false,"error":"forbidden"}"#, status: 403) }.saveBrandKit(kit)
        }
    }

    @Test func assetsUploadRawBytesWithTheirName() async throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3])
        let asset = try await service { request in
            #expect(request.httpMethod == "POST")
            #expect(request.url?.path() == "/api/studio/assets")
            #expect(request.url?.query()?.contains("name=Logo") == true)
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/octet-stream")
            #expect(request.value(forHTTPHeaderField: "Content-Length") == "11")
            #expect(StubURLProtocol.body(of: request) == png)
            return json(
                #"{"success":true,"data":{"id":"0123456789abcdef","kind":"image","name":"Logo","contentType":"image/png","bytes":11,"createdAt":"2026-11-14T10:00:00Z"}}"#,
                status: 201)
        }.addAsset(name: "Logo", bytes: png)
        #expect(asset.kind == .image)
        await #expect(throws: CoreError.conflict("library_full")) {
            try await service { _ in json(#"{"success":false,"error":"library_full"}"#, status: 409) }
                .addAsset(name: "x", bytes: png)
        }
    }

    @Test func libraryRefusesBeforeUploading() {
        let library = StudioAssetLibrary(
            assets: [StudioAsset(id: "a", kind: .image, name: "a", contentType: "image/png", bytes: 900)],
            limits: .init(maxAssets: 2, maxAssetBytes: 500, maxTotalBytes: 1000))
        #expect(library.refusal(forFileOfSize: 0) == "empty")
        #expect(library.refusal(forFileOfSize: 501) == "too_large")
        #expect(library.refusal(forFileOfSize: 200) == "library_full")
        #expect(library.refusal(forFileOfSize: 100) == nil)
    }

    // MARK: Insights

    @Test func summaryMetricsAndRetention() async throws {
        let period = DateInterval(start: Date(timeIntervalSince1970: 1_794_000_000), duration: 7 * 86_400)
        let summary = try await service { request in
            #expect(request.url?.path() == "/api/analytics/summary")
            #expect(request.url?.query()?.contains("channelId=c1") == true)
            return json(
                #"{"totalViews":10,"totalLikes":2,"totalComments":1,"totalSubscribers":3,"totalVideos":4,"avgViewsPerVideo":2.5,"engagementRate":30,"topVideo":null}"#
            )
        }.analyticsSummary(channelID: "c1")
        #expect(summary.averageViewsPerVideo == 2.5)
        let days = try await service { request in
            #expect(request.url?.path() == "/api/analytics/metrics")
            let query = request.url?.query() ?? ""
            #expect(query.contains("dateFrom=") && query.contains("dateTo=") && query.contains("channelId=c1"))
            return json(
                #"[{"date":"2026-11-08","views":5,"likes":1,"comments":0,"shares":0,"subscribers":1,"watchTime":600}]"#)
        }.dailyMetrics(channelID: "c1", period: period)
        #expect(days.first?.watchTime == 600)
        let curve = try await service { request in
            #expect(request.url?.path() == "/api/analytics/videos/v1/retention")
            return json(#"{"starts":3,"points":null}"#)
        }.retention(videoID: "v1", period: period)
        #expect(curve.points == nil)
    }

    // MARK: Renditions

    @Test func renditionsDeclarePutCompleteAndCancel() async throws {
        let files = [StagedFile(path: "360p/index.m3u8", bytes: 3), StagedFile(path: "360p/seg_00001.m4s", bytes: 4)]
        let staging = try await service { request in
            #expect(request.url?.path() == "/api/videos/v1/renditions")
            let body = object(request)
            #expect(body["rungs"] as? [String] == ["360p"])
            #expect((body["files"] as? [[String: Any]])?.last?["bytes"] as? Int == 4)
            #expect(body["encoder"] as? String == "Studio for Mac 1.0")
            return json(
                #"{"success":true,"data":{"stagingId":"s1","status":"uploading","rungs":["360p"],"files":2,"bytes":7,"createdAt":"x","maxFileBytes":33554432}}"#,
                status: 201)
        }.createRenditions(videoID: "v1", rungs: ["360p"], files: files, encoder: "Studio for Mac 1.0", channelID: "c1")
        #expect(staging == RenditionStaging(stagingID: "s1", maxFileBytes: 33_554_432))
        try await service { request in
            #expect(request.httpMethod == "PUT")
            #expect(request.url?.path() == "/api/videos/v1/renditions/s1/files/360p/seg_00001.m4s")
            #expect(request.value(forHTTPHeaderField: "Content-Length") == "4")
            return (204, [:], Data())
        }.putRenditionFile(videoID: "v1", stagingID: "s1", file: files[1], bytes: Data([1, 2, 3, 4]), channelID: "c1")
        await #expect(throws: CoreError.invalid("size_mismatch")) {
            try await service { _ in (204, [:], Data()) }
                .putRenditionFile(videoID: "v1", stagingID: "s1", file: files[1], bytes: Data([1]), channelID: nil)
        }
        await #expect(throws: CoreError.conflict("files_missing", missing: ["360p/index.m3u8"])) {
            try await service { _ in
                json(#"{"success":false,"error":"files_missing","missing":["360p/index.m3u8"]}"#, status: 409)
            }.completeRenditions(videoID: "v1", stagingID: "s1", channelID: nil)
        }
        try await service { request in
            #expect(request.httpMethod == "DELETE")
            #expect(request.url?.path() == "/api/videos/v1/renditions/s1")
            return json(#"{"success":true}"#)
        }.cancelRenditions(videoID: "v1", stagingID: "s1", channelID: nil)
    }

    @Test func flattenedTimelineDecodesCoreShape() throws {
        let timeline = try FlattenedTimeline.decode(
            """
            {"durationMs":4000,"tracks":[{"id":"v1","kind":"video","muted":false,"clips":[
              {"clipId":"a","sourceId":"s","path":"/tmp/a.mov","inMs":1000,"outMs":3000,"timelineStartMs":0,"speed":2,"volume":0.5}
            ]}]}
            """)
        #expect(timeline.tracks.first?.clips.first?.timelineDurationMs == 1000)
        #expect(throws: CoreError.decoding) { try FlattenedTimeline.decode("{}") }
    }

    /// The demo library's menus and cards never show an English name in the Arabic app.
    @Test func demoAssetsAreNamedInTheAppLanguage() async {
        let arabic = await FixtureMediaStore(arabic: true).assets.map(\.name)
        let english = await FixtureMediaStore(arabic: false).assets.map(\.name)
        #expect(arabic == ["شعار القناة", "المقدمة", "صوت الخاتمة"])
        #expect(english == ["Channel logo", "Intro", "Outro sound"])
    }
}

/// A value tests set from a `@Sendable` handler.
final class LockedBox<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: T
    init(_ value: T) { stored = value }
    var value: T {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
