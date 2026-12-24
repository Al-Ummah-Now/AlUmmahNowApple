import AUNCoreBridge
import AUNDesign
import Foundation
import Testing

@testable import AUNAdmin

/// A retry or a stop counts only once the server has taken it.
@MainActor
struct WorkModelTests {
    /// The sample's causes and jobs; the coming requests are refused as the test says.
    private actor Server: AdminWorkServicing {
        private let sample = SampleAdminWork()
        private(set) var keys: [String] = []
        private(set) var tried = 0
        var refusals: [any Error] = []

        func refuses(_ errors: [any Error]) { refusals = errors }

        private func answer() throws { if !refusals.isEmpty { throw refusals.removeFirst() } }

        func causes(_ language: AppLanguage) async throws -> AdminCauseList { try await sample.causes(language) }
        func jobs(_ language: AppLanguage) async throws -> AdminJobList { try await sample.jobs(language) }
        func job(_ id: String, _ language: AppLanguage) async throws -> AdminJob { try await sample.job(id, language) }

        func retry(_ cause: AdminCause) async throws -> Int {
            tried += 1
            try answer()
            return try await sample.retry(cause)
        }

        func close(_ cause: AdminCause) async throws {
            try answer()
            try await sample.close(cause)
        }

        func ask(_ action: AdminJob.Action, of job: AdminJob, key: String) async throws -> AdminJob.Command {
            keys.append(key)
            try answer()
            // Nothing is asked of the sample: its answer would stay on its way and the page would keep looking.
            return AdminJob.Command(action: action, state: .done)
        }
    }

    private let l10n = L10n(.en)
    private let server = Server()

    private func model(_ roles: [String] = ["super_admin"]) async -> WorkModel {
        let model = WorkModel(
            service: server, action: ServerAction { _ in },
            access: AdminAccess(StaffProfile(userID: "u", roles: roles, permissions: [])), language: .en,
            toasts: ToastCenter(), onFailure: { _ in })
        await model.loadCauses()
        await model.loadJobs()
        return model
    }

    private func cause(_ model: WorkModel, _ id: String = "c-1") throws -> AdminCause {
        try #require(model.causes.value?.causes.first { $0.id == id })
    }

    @Test func aRetryShowsWhatIsBeingTried() async throws {
        let model = await model()
        await model.retry(try cause(model), l10n)
        let now = try cause(model)
        #expect((now.retrying, now.canRetry, model.action.refusal) == (3, 0, nil))
        #expect(!now.state(l10n).contains("tried again"), "nothing is left to press")
    }

    @Test func aRefusedRetryChangesNothing() async throws {
        let model = await model()
        await server.refuses([AdminRefusal(code: "nothing_to_retry")])
        await model.retry(try cause(model), l10n)
        #expect(try cause(model).retrying == 0)
        #expect(model.action.refusal == .init(id: "c-1", key: "admin.refused.nothing_to_retry"))
    }

    @Test func aRetryIsSentAgainAfterANewSignIn() async throws {
        let model = await model()
        model.action.signInAgain = { true }
        await server.refuses([ReviewError.stepUpRequired])
        await model.retry(try cause(model), l10n)
        #expect(await server.tried == 2)
        #expect(try cause(model).retrying == 3)
    }

    @Test func fixedLeavesTheListOnceItIsClosed() async throws {
        let model = await model()
        var gone: [String?] = []
        model.onChanged = { gone.append($0) }
        await server.refuses([CoreError.http(status: 500)])
        await model.close(try cause(model), l10n)
        #expect((model.causes.value?.causes.count, gone) == (3, []))
        await model.close(try cause(model), l10n)
        #expect(model.causes.value?.causes.map(\.id) == ["c-2", "c-3"])
        #expect(gone == ["c-1"])
    }

    /// The answer was lost, so nobody knows whether it arrived: asking again must not try the job twice.
    @Test func askingAgainAfterALostAnswerIsTheSameRequest() async throws {
        let model = await model()
        await model.loadJob("transcode:1")
        let job = try #require(model.job("transcode:1").value)
        await server.refuses([CoreError.offline])
        await model.ask(.retry, of: job)
        #expect(model.action.refusal?.key == "admin.refused.unconfirmed")
        await model.ask(.retry, of: job)
        await model.ask(.cancel, of: job)
        let keys = await server.keys
        #expect(keys.count == 3)
        #expect(keys[0] == keys[1])
        #expect(keys[1] != keys[2])
    }

    @Test func aReviewerIsNeverAskedToFixTheSite() async {
        let model = await model(["reviewer"])
        #expect(model.causes.value == nil)
        #expect(model.jobs.value == nil)
    }

    // MARK: Words

    /// Its name in English, its name in Arabic and why, in Arabic.
    private func words(_ title: String, _ reason: String? = nil, source: String = "queue") -> [String] {
        let cause = AdminCause(
            group: "g", cause: nil, title: title, reason: reason, app: "web", source: source, items: [], count: 1,
            retryable: 0, retrying: 0, times: 1, firstSeen: .now, lastSeen: .now)
        return [cause.name(l10n), cause.name(L10n(.ar)), cause.why(L10n(.ar))]
    }

    @Test func theUsualFailuresReadInArabic() {
        let usual = words("Today’s caption budget is spent", "HTTP 503 from the model")
        #expect(usual[0] == "Today’s caption budget is spent")
        #expect(usual[1].contains("نفدت ميزانية الترجمات النصية لهذا اليوم"))
        #expect(usual[2].contains("ردّت الخدمة بخطأ."))
        let named = words("Social post to Telegram failed", source: "email")
        #expect(named[1].contains("فشل النشر على"))
        #expect(named[1].contains("Telegram"))
        #expect(named[2].contains("تعذّر إرسال الرسالة."))
        // Never a guess about a failure this app does not know.
        #expect(words("Something new broke")[1] == "Something new broke")
    }

    @Test func anUnknownReasonOfAJobShowsItsCode() {
        #expect(AdminJob.reason("moon_phase", l10n).contains("moon_phase"))
        #expect(AdminJob.reason("timeout", l10n) == "It took too long")
    }
}
