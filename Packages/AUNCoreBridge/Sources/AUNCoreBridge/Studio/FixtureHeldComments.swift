import Foundation

actor FixtureHeldCommentStore {
    private var moderated: [String: Set<String>] = [:]
    /// The writer changes the edited comment once more before the first decision on it.
    private var isRewritten = false
    private var reports: [String: [String: Set<CommentReportReason>]] = [:]

    func held(in channelID: String) -> [HeldComment] {
        FixtureStudioService.heldComments.filter { moderated[channelID]?.contains($0.id) != true }
    }

    func moderate(_ comment: HeldComment, in channelID: String) throws {
        if comment.id == FixtureStudioService.editedCommentID, !isRewritten {
            isRewritten = true
            throw FixtureStudioService.rewrittenText(arabic: FixtureLibrary.prefersArabic())
        }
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

extension FixtureStudioService {
    /// Two held comments in the app's language, as the server resolves display names per locale.
    public static var heldComments: [HeldComment] { heldComments(arabic: FixtureLibrary.prefersArabic()) }

    /// The comment whose new text waits while an earlier one is public (`-AUNFixtureEditedComment YES`).
    static let editedCommentID = "fixture-held-edit"

    static func rewrittenText(arabic: Bool) -> HeldCommentChanged {
        HeldCommentChanged(
            text: arabic
                ? "بارك الله فيكم، لخّصت الدرس في ثلاث نقاط وأرفقت المراجع."
                : "Barakallahu feekum. I summed up the lesson in three points, with the references.",
            publicText: arabic ? "بارك الله فيكم." : "Barakallahu feekum.", textVersion: "fixture-2")
    }

    static func heldComments(arabic: Bool) -> [HeldComment] {
        func pick(_ en: String, _ ar: String) -> String { arabic ? ar : en }
        let edited = HeldComment(
            id: editedCommentID,
            text: pick("Barakallahu feekum. I summed up the lesson in three points.", "بارك الله فيكم، لخّصت الدرس في ثلاث نقاط."),
            targetTitle: "Tafsir of Surah Al-Kahf, part 2",
            targetTitleLocalized: LocalizedText(en: "Tafsir of Surah Al-Kahf, part 2", ar: "تفسير سورة الكهف، الجزء الثاني"),
            authorName: pick("Amina Yusuf", "أمينة يوسف"), createdAt: Date(timeIntervalSince1970: 1_794_020_000),
            kind: .video, targetID: "fixture-content-2", authorUserID: "fixture-commenter-amina",
            publicText: pick("Barakallahu feekum.", "بارك الله فيكم."), textVersion: "fixture-1")
        return (UserDefaults.standard.bool(forKey: "AUNFixtureEditedComment") ? [edited] : []) + [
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
}
