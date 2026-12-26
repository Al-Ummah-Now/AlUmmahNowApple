import Foundation

extension AdminSampleBoard.Words {
    private func said(_ lines: (String, String?, Double?)...) -> [AdminDecision.Evidence] {
        lines.enumerated().map { AdminDecision.Evidence(id: $0, text: $1.0, by: $1.1, seconds: $1.2) }
    }

    /// What was written, with the words the check marked and its sentence, which it writes in English only.
    private func marked(_ text: String, _ quote: String, said: String) -> [AdminDecision.Evidence] {
        [AdminDecision.Evidence(id: 0, text: text, quote: quote, said: said)]
    }

    private var categories: [AdminDecision.Choice] {
        [
            ("quran", "Quran", "القرآن الكريم"), ("food", "Food", "الطعام"), ("family", "Family", "الأسرة"),
            ("charity", "Charity", "العمل الخيري"), ("travel", "Travel", "السفر"),
        ].map { AdminDecision.Choice(id: $0.0, name: say($0.1, $0.2)) }
    }

    var decisions: [AdminDecision] { reports + texts + kids + requests }

    /// The first message once it was answered and the email with the reply failed.
    var unsent: AdminDecision {
        let khalid = say("Khalid N.", "خالد ن.")
        return AdminDecision(
            kind: .messages, ref: "1", title: say("I cannot sign in on my new phone", "لا أستطيع الدخول من هاتفي الجديد"),
            by: khalid, reasons: ["messages.account"],
            evidence: said(
                (
                    say(
                        "I changed my phone and the passkey is on the old one. How do I get back in?",
                        "غيّرت هاتفي ومفتاح المرور على القديم. كيف أعود إلى حسابي؟"), khalid, nil
                ),
                (
                    say(
                        "Choose “Use another way” and sign in by email.", "اختر «طريقة أخرى» وسجّل الدخول بالبريد الإلكتروني."),
                    nil, nil
                )),
            since: ago(21 * 60), answers: [.close], isUnsent: true, unsent: [.init(.reply, note: "n-1")])
    }

    private var reports: [AdminDecision] {
        let viewer = say("A viewer", "أحد المشاهدين")
        return [
            AdminDecision(
                kind: .reports, ref: "comment-1", title: say("Send me your card number to join", "أرسل رقم بطاقتك لتنضم"),
                what: "comment", by: say("Quick Prizes", "جوائز سريعة"), place: say("Debate night", "ليلة مناظرة"),
                reasons: ["reports.spam", "reports.other"],
                evidence: said(
                    (say("This account asks everybody for money.", "هذا الحساب يطلب المال من الجميع."), viewer, nil),
                    (say("Same message on five videos.", "الرسالة نفسها على خمسة مرئيات."), viewer, nil)),
                since: ago(53 * 60), due: ago(5 * 60), reports: 5, score: 0.93, answers: [.takeDown, .leaveUp],
                moreAnswers: [.ban, .delete], sitePath: "video/demo-1"),
            AdminDecision(
                kind: .reports, ref: "video-2", title: say("Street food at night", "طعام الشارع ليلًا"), what: "video",
                by: say("Nour Haddad", "نور حداد"), place: oldCity, reasons: ["reports.copyright"],
                evidence: said(
                    (say("The music from minute two is ours.", "الموسيقى من الدقيقة الثانية لنا."), viewer, nil)),
                since: ago(16 * 60), reports: 1, answers: [.takeDown, .leaveUp], moreAnswers: [.warn, .ban, .delete],
                sitePath: "video/demo-2"),
            AdminDecision(
                kind: .reports, ref: "channel-3", title: say("Cooking for beginners", "الطبخ للمبتدئين"), what: "channel",
                by: say("Samir A.", "سمير أ."), reasons: ["reports.misinformation"],
                evidence: said(
                    (
                        say("It uses the name and picture of our channel.", "تستخدم اسم قناتنا وصورتها."),
                        say("A channel owner", "صاحب قناة"), nil
                    )),
                since: ago(6 * 60), reports: 2, answers: [.takeDown, .leaveUp], moreAnswers: [.warn, .ban, .delete],
                sitePath: "channels/demo-3"),
        ]
    }

    private var texts: [AdminDecision] {
        [
            AdminDecision(
                kind: .appeals, ref: "1", title: say("You never listen, do you?", "أنت لا تسمع أحدًا، أليس كذلك؟"),
                what: "video_comment", by: say("Omar Fathi", "عمر فتحي"), place: say("Debate night", "ليلة مناظرة"),
                reasons: ["text.harassment"],
                evidence: said(
                    (
                        say(
                            "It was a joke between friends, and he laughed about it below.",
                            "كانت مزحة بين أصدقاء، وقد ضحك منها في الرد التالي."), say("Omar Fathi", "عمر فتحي"), nil
                    ),
                    (say("You never listen, do you?", "أنت لا تسمع أحدًا، أليس كذلك؟"), nil, nil)),
                since: ago(95), score: 0.55, answers: [.putBack, .keepHidden], sitePath: "video/demo-4"),
            AdminDecision(
                kind: .text, ref: "1", title: say("People like you should not speak here", "أمثالك لا يحق لهم الكلام هنا"),
                what: "video_comment", by: say("Visitor 48", "زائر ٤٨"), place: say("Debate night", "ليلة مناظرة"),
                reasons: ["text.harassment"],
                evidence: marked(
                    say("People like you should not speak here.", "أمثالك لا يحق لهم الكلام هنا."),
                    say("People like you", "أمثالك"), said: "It shuts a person out of the talk because of who they are."),
                since: ago(9 * 60), score: 0.81, answers: [.hide, .leaveUp], sitePath: "video/demo-4"),
            AdminDecision(
                kind: .text, ref: "2", title: say("Donate to this account now", "تبرّع لهذا الحساب الآن"), what: "live_chat",
                by: say("Fast Giving", "عطاء سريع"), place: say("Friday from Istanbul", "الجمعة من إسطنبول"),
                reasons: ["text.charity_scam"],
                evidence: marked(
                    say("Donate to this account now, it closes tonight.", "تبرّع لهذا الحساب الآن، يُغلق الليلة."),
                    say("this account now", "لهذا الحساب الآن"), said: "It asks for money to an unknown account in a hurry."),
                since: ago(50), score: 0.88, answers: [.keepHidden, .putBack], seen: "hidden", sitePath: "live/demo-5"),
        ]
    }

    private var kids: [AdminDecision] {
        [
            AdminDecision(
                kind: .kids, ref: "1", title: say("Paper boats and rivers", "قوارب من ورق وأنهار"), what: "video", by: garden,
                reasons: ["kids.violence", "kids.unsure"],
                evidence: said(
                    (say("The river took the little boat away forever.", "أخذ النهر القارب الصغير إلى الأبد."), nil, 74)),
                since: ago(20 * 60), videoID: "demo-6", answers: [.suitable, .notSuitable],
                moreAnswers: [.checkAgain, .chooseOther],
                choices: categories, seen: "1", picture: FixtureLibrary.thumbnail("seerah", arabic: arabic),
                sitePath: "video/demo-6"),
            AdminDecision(
                kind: .kids, ref: "2", title: say("Counting with dates", "نعدّ بالتمر"), what: "video", by: kitchen,
                reasons: ["kids.advertising"],
                evidence: said((say("Ask your parents to buy this box.", "اطلب من والديك شراء هذه العلبة."), nil, 201)),
                since: ago(5 * 60), videoID: "demo-7", answers: [.suitable, .notSuitable],
                moreAnswers: [.checkAgain, .chooseOther],
                choices: categories, seen: "1", picture: FixtureLibrary.thumbnail("ramadan", arabic: arabic),
                sitePath: "video/demo-7"),
        ]
    }

    /// Sent to child safety: opened by its link, and in no count.
    var held: AdminDecision {
        AdminDecision(
            kind: .kids, ref: "held", title: say("A day at the pool", "يوم في المسبح"), what: "video", by: garden,
            reasons: ["kids.child_safety"], since: ago(8 * 60), isHeld: true, answers: [.suitable, .notSuitable],
            moreAnswers: [.checkAgain, .chooseOther], choices: categories, seen: "1")
    }

    private var requests: [AdminDecision] {
        [
            AdminDecision(
                kind: .access, ref: "1", title: say("Mariam Siddiq", "مريم صدّيق"), by: "@mariam.films",
                place: say("Viewer", "مشاهد"),
                evidence: said(
                    (
                        say(
                            "I film our village cooperative: bread, olives and the school garden. Two videos a month.",
                            "أصوّر تعاونية قريتنا: الخبز والزيتون وحديقة المدرسة. مرئيّان كل شهر."), nil, nil
                    )),
                since: ago(90 * 60), proposal: say("Creator", "صانع محتوى"), answers: [.approve, .decline]),
            AdminDecision(
                kind: .access, ref: "2", title: say("Bilal Osman", "بلال عثمان"), by: "@bilal.osman",
                place: say("Creator", "صانع محتوى"),
                evidence: said((say("Our mosque records every Friday talk.", "يسجّل مسجدنا كل خطبة جمعة."), nil, nil)),
                since: ago(31 * 60), proposal: say("Institution", "مؤسسة"), answers: [.approve, .decline]),
            AdminDecision(
                kind: .approvals, ref: "1", title: say("Move a channel to another owner", "نقل قناة إلى مالك آخر"),
                by: say("Huda Karim", "هدى كريم"),
                evidence: said(
                    (say("The owner confirmed it by email on Tuesday.", "أكّد المالك ذلك بالبريد يوم الثلاثاء."), nil, nil)),
                changes: [
                    AdminDecision.Change(id: 0, name: say("Channel", "القناة"), before: .text(relief), after: .text(relief)),
                    AdminDecision.Change(
                        id: 1, name: say("Owner", "المالك"), before: .text(say("Idris Bello", "إدريس بيلو")),
                        after: .text(say("Salma Noor", "سلمى نور"))),
                ],
                since: ago(120), due: now.addingTimeInterval(46 * 3600), answers: [.approve, .decline], seen: "1"),
            AdminDecision(
                kind: .messages, ref: "1", title: say("I cannot sign in on my new phone", "لا أستطيع الدخول من هاتفي الجديد"),
                by: say("Khalid N.", "خالد ن."), reasons: ["messages.account"],
                evidence: said(
                    (
                        say(
                            "I changed my phone and the passkey is on the old one. How do I get back in?",
                            "غيّرت هاتفي ومفتاح المرور على القديم. كيف أعود إلى حسابي؟"), say("Khalid N.", "خالد ن."), nil
                    )),
                since: ago(21 * 60), answers: [.reply, .close], moreAnswers: [.spam]),
            AdminDecision(
                kind: .messages, ref: "2", title: say("Subtitles in Urdu", "ترجمة بالأردية"), by: say("Sana R.", "سناء ر."),
                reasons: ["messages.general"],
                evidence: said(
                    (say("Will there be Urdu subtitles?", "هل ستتوفر ترجمة بالأردية؟"), say("Sana R.", "سناء ر."), nil)),
                since: ago(8 * 60), answers: [.reply, .close], moreAnswers: [.spam]),
            AdminDecision(
                kind: .categories, ref: "1", title: titles[4], what: "video", by: kitchen, since: ago(40 * 60), score: 0.64,
                proposal: say("Food", "الطعام"), answers: [.accept, .chooseOther], choices: categories,
                picture: FixtureLibrary.thumbnail("patience", arabic: arabic), sitePath: "video/demo-4"),
            AdminDecision(
                kind: .categories, ref: "2", title: titles[6], what: "video", by: relief, since: ago(12 * 60), score: 0.58,
                proposal: say("Charity", "العمل الخيري"), answers: [.accept, .chooseOther], choices: categories,
                picture: FixtureLibrary.thumbnail("tafsir", arabic: arabic), sitePath: "video/demo-6"),
        ]
    }
}

extension AdminSampleBoard {
    /// Everything that waits on the made-up site.
    public static func decisions(_ language: AppLanguage, now: Date = .now) -> [AdminDecision] {
        Words(arabic: language == .ar, now: now).decisions
    }
}

/// The sample queues as a service, for UI tests and pictures: an answered item stays answered while the app runs.
/// In trouble, the email of one message failed.
public actor SampleAdminDecisions: AdminDecisionServicing {
    private let state: AdminSampleBoard.State
    private let failure: CoreError?
    private var answered: Set<String> = []
    private var isSentAgain = false

    public init(state: AdminSampleBoard.State = .usual, failure: CoreError? = nil) {
        self.state = state
        self.failure = failure
    }

    private func all(_ language: AppLanguage) -> [AdminDecision] {
        guard state != .quiet else { return [] }
        let unsent = state == .trouble && !isSentAgain ? AdminSampleBoard.Words(arabic: language == .ar, now: .now).unsent : nil
        return AdminSampleBoard.decisions(language).map { $0.id == unsent?.id ? unsent ?? $0 : $0 }
            .filter { !answered.contains($0.id) }
    }

    public func list(_ kind: AdminDecision.Kind, _ language: AppLanguage) async throws -> AdminDecisionList {
        if let failure { throw failure }
        let items = all(language).filter { $0.kind == kind }
        return AdminDecisionList(items: items, total: items.count)
    }

    public func detail(
        _ kind: AdminDecision.Kind, _ ref: String, _ language: AppLanguage
    ) async throws -> AdminDecision {
        if let failure { throw failure }
        let held = AdminSampleBoard.Words(arabic: language == .ar, now: .now).held
        if kind == held.kind, ref == held.ref { return held }
        guard let item = all(language).first(where: { $0.kind == kind && $0.ref == ref }) else { throw CoreError.notFound }
        return item
    }

    public func video(_ item: AdminDecision) async throws -> [URL] {
        if let failure { throw failure }
        return item.videoID == nil ? [] : [FixtureReviewService.clip()].compactMap(\.self)
    }

    public func decide(
        _ item: AdminDecision, _ answer: AdminAnswer, text: String?, choice: String?
    ) async throws -> AdminDecisionOutcome {
        if let failure { throw failure }
        if answer == .sendAgain {
            isSentAgain = true
            return .done
        }
        guard answered.insert(item.id).inserted else { throw AdminRefusal(code: "already_decided") }
        return .done
    }
}

/// The sample checks as a service: videos off, as on the real site.
public actor SampleAdminChecks: AdminCheckServicing {
    private let failure: CoreError?
    private var found = [
        AdminCheck(kind: .videos, state: .off), AdminCheck(kind: .kids, state: .on),
        AdminCheck(kind: .text, state: .on),
    ]

    public init(failure: CoreError? = nil) { self.failure = failure }

    public func checks() async throws -> [AdminCheck] {
        if let failure { throw failure }
        return found
    }

    public func set(_ kind: AdminCheck.Kind, _ state: AdminCheck.State) async throws -> AdminCheck {
        if let failure { throw failure }
        guard let index = found.firstIndex(where: { $0.kind == kind }) else { throw CoreError.notFound }
        found[index].state = state
        return found[index]
    }
}
