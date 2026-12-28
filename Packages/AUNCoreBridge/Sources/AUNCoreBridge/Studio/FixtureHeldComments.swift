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

    /// Review frames and tests: a really long comment, and long texts for the edited one (`-AUNFixtureLongComment YES`).
    private static var hasLongComments: Bool { UserDefaults.standard.bool(forKey: "AUNFixtureLongComment") }

    private static func longText(arabic: Bool) -> String {
        if arabic {
            return """
                جزاكم الله خيرًا على هذا الدرس. استمعت إليه مرتين مع أولادي، وكتبنا أهم النقاط. وبقي معنا طوال \
                الأسبوع ما ذكرتموه عن الصبر في الأمور الصغيرة، وكنا نتحدث عنه كل مساء بعد العشاء. وسألتني ابنتي كيف \
                يثبت الإنسان عليه حين لا يلاحظه أحد، فنفعها جوابكم عن الإخلاص كثيرًا. وجرّبنا أيضًا التمرين الذي \
                ذكرتموه في آخر الدرس. كان اليومان الأولان سهلين، وكان الثالث صعبًا، وفي نهاية الأسبوع صار الأولاد \
                يذكّر بعضهم بعضًا قبل أن أقول شيئًا. واستمعت أمي معنا يوم الجمعة، وطلبت مني أن أشكركم، فقد كانت تبحث \
                عن درس يشرح هذا الأمر بكلمات سهلة، وتريد أن تشاركه مع جاراتها وقريباتها. فهل يمكن أن تعدّوا سلسلة \
                قصيرة في هذا الموضوع، وفي كل جزء مثال من الحياة اليومية؟
                """
        }
        return """
            May Allah reward you for this lesson. I listened to it twice with my children, and we wrote down the \
            main points. The part about patience in small things stayed with us all week, and we talked about it \
            every evening after dinner. My daughter asked how to keep it up when nobody notices, and your answer \
            about sincerity helped her a lot. We also tried the exercise you gave at the end. The first two days \
            were easy, the third was hard, and by the end of the week the children were reminding each other \
            before I could say anything. My mother listened with us on Friday and asked me to thank you, because \
            she had been looking for a lesson that explains this in simple words. Could you make a short series \
            on this, with one example from daily life in each part?
            """
    }

    private static func longEdit(arabic: Bool) -> String {
        longText(arabic: arabic)
            + (arabic
                ? " ولدي سؤال عن الدقيقة الثانية عشرة: هل الرواية التي ذكرتموها في الكتابين معًا أم في أحدهما فقط؟"
                : " I also have a question about minute twelve: is the narration you mention in both books, or only in one "
                    + "of them?")
    }

    static func rewrittenText(arabic: Bool) -> HeldCommentChanged {
        if hasLongComments {
            return HeldCommentChanged(
                text: longEdit(arabic: arabic)
                    + (arabic
                        ? " وأرجو أن تضيفوا المرجع أسفل المرئي لنقرأه معًا."
                        : " Please add the reference under the video, so we can read it together."),
                publicText: longText(arabic: arabic), textVersion: "fixture-2")
        }
        return HeldCommentChanged(
            text: arabic
                ? "بارك الله فيكم، لخّصت الدرس في ثلاث نقاط وأرفقت المراجع."
                : "Barakallahu feekum. I summed up the lesson in three points, with the references.",
            publicText: arabic ? "بارك الله فيكم." : "Barakallahu feekum.", textVersion: "fixture-2")
    }

    static func heldComments(arabic: Bool) -> [HeldComment] {
        func pick(_ en: String, _ ar: String) -> String { arabic ? ar : en }
        let edited = HeldComment(
            id: editedCommentID,
            text: hasLongComments
                ? longEdit(arabic: arabic)
                : pick("Barakallahu feekum. I summed up the lesson in three points.", "بارك الله فيكم، لخّصت الدرس في ثلاث نقاط."),
            targetTitle: "Tafsir of Surah Al-Kahf, part 2",
            targetTitleLocalized: LocalizedText(en: "Tafsir of Surah Al-Kahf, part 2", ar: "تفسير سورة الكهف، الجزء الثاني"),
            authorName: pick("Amina Yusuf", "أمينة يوسف"), createdAt: Date(timeIntervalSince1970: 1_794_020_000),
            kind: .video, targetID: "fixture-content-2", authorUserID: "fixture-commenter-amina",
            publicText: hasLongComments ? longText(arabic: arabic) : pick("Barakallahu feekum.", "بارك الله فيكم."),
            textVersion: "fixture-1")
        let long = HeldComment(
            id: "fixture-held-long", text: longText(arabic: arabic), targetTitle: "Friday khutbah: patience",
            targetTitleLocalized: LocalizedText(en: "Friday khutbah: patience", ar: "خطبة الجمعة: الصبر"),
            authorName: pick("Yusuf Karim", "يوسف كريم"), createdAt: Date(timeIntervalSince1970: 1_794_030_000),
            kind: .video, targetID: "fixture-content-3", authorUserID: "fixture-commenter-yusuf")
        let isEdited = UserDefaults.standard.bool(forKey: "AUNFixtureEditedComment")
        return (hasLongComments ? [long] : []) + (isEdited ? [edited] : []) + [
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
