import Foundation

extension AdminSampleBoard {
    /// The made-up site in one language.
    struct Words {
        let arabic: Bool
        let now: Date

        func ago(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }
        func say(_ english: String, _ arabic: String) -> String { self.arabic ? arabic : english }

        private var titles: [String] {
            [
                say("The night journey, told for families", "رحلة الإسراء كما تُروى للعائلة"),
                say("Surah Ar-Rahman, Makkah", "سورة الرحمن من مكة المكرمة"),
                say("Inside the old city of Fez", "في أزقة فاس القديمة"),
                say("Friday from Istanbul", "الجمعة من إسطنبول"),
                say("Baking bread for a village", "خبز لقرية كاملة"),
                say("After Fajr: a quiet hour", "بعد الفجر: ساعة هادئة"),
                say("Building the well, week three", "حفر البئر، الأسبوع الثالث"),
            ]
        }

        private var oldCity: String { say("Old City Walks", "جولات المدينة") }
        private var kitchen: String { say("Family Kitchen", "مطبخ العائلة") }
        private var garden: String { say("Morning Garden", "حديقة الصباح") }
        private var relief: String { say("Hope Relief", "أمل للإغاثة") }

        func views(_ days: AdminDays) -> AdminViewFigures {
            let total = days.last(30).total
            let top: [(Int, Double, Double?)] = [
                (1, 0.118, 0.26), (3, 0.081, -0.09), (0, 0.064, nil), (2, 0.047, 0.52), (4, 0.033, -0.06),
            ]
            return AdminViewFigures(
                views: days,
                top: top.map {
                    AdminTopVideo(id: "demo-\($0.0)", title: titles[$0.0], views: Int(total * $0.1), change: $0.2)
                })
        }

        var waiting: [AdminWaiting] {
            [
                AdminWaiting(kind: .reports, count: 3, oldest: ago(53 * 60), overdue: 1),
                AdminWaiting(kind: .errors, count: 3, oldest: ago(30 * 60), overdue: 0),
                AdminWaiting(kind: .jobs, count: 2, oldest: ago(270), overdue: 0),
                AdminWaiting(kind: .appeals, count: 1, oldest: ago(95), overdue: 0),
                AdminWaiting(kind: .kids, count: 2, oldest: ago(20 * 60), overdue: 0),
                AdminWaiting(kind: .signals, count: 2, oldest: ago(9 * 60), overdue: 0),
                AdminWaiting(kind: .access, count: 2, oldest: ago(90 * 60), overdue: 0),
                AdminWaiting(kind: .approvals, count: 1, oldest: ago(120), overdue: 0),
                AdminWaiting(kind: .contact, count: 2, oldest: ago(21 * 60), overdue: 0),
                AdminWaiting(kind: .categories, count: 2, oldest: ago(40 * 60), overdue: 0),
            ]
        }

        func site(_ state: State) -> AdminSiteFigures {
            let trouble = state == .trouble
            let named: [(String, String, String, Int?)] = [
                ("web", "Website", "الموقع", 142), ("api", "Videos API", "واجهة المرئيات", 58),
                ("auth", "Sign-in", "تسجيل الدخول", 74), ("admin", "Admin", "الإدارة", 131),
                ("studio", "Studio", "الاستوديو", 120), ("playback", "Playback", "التشغيل", 36),
                ("uploads", "Uploads", "الرفع", 88), ("live", "Live streams", "البث المباشر", 95),
                ("search", "Search", "البحث", 41), ("captions", "Captions", "الترجمات", 63),
                ("email", "Email", "البريد", 210), ("notifications", "Notifications", "الإشعارات", 49),
                ("jobs", "Background jobs", "المهام", nil), ("images", "Pictures", "الصور", 29),
                ("status", "Status page", "صفحة الحالة", 52),
            ]
            return AdminSiteFigures(
                parts: named.map { id, english, arabic, time in
                    AdminSitePart(
                        id: id, name: say(english, arabic),
                        health: trouble && id == "live" ? .major : trouble && id == "captions" ? .degraded : .operational,
                        milliseconds: time)
                },
                uptime: trouble ? 0.9991 : 0.99946,
                days: (0..<90).map { index in
                    switch 89 - index {
                    case 82...: nil
                    case 12: 0.9931
                    case 37: 0.962
                    case 0 where trouble: 0.971
                    default: 1
                    }
                },
                incidents: trouble
                    ? [
                        AdminIncident(
                            id: "i-1", title: say("Live streams do not start", "البث المباشر لا يبدأ"), status: "investigating",
                            startedAt: ago(34))
                    ] : [])
        }

        func live(_ state: State) -> AdminLiveFigures {
            AdminLiveFigures(
                onAir: state == .quiet
                    ? []
                    : [
                        AdminStream(id: "s-1", title: titles[3], startedAt: ago(134), viewers: 1284, peak: 1613),
                        AdminStream(id: "s-2", title: titles[5], startedAt: ago(47), viewers: 312, peak: 340),
                        AdminStream(id: "s-3", title: nil, startedAt: ago(9), viewers: 4, peak: 5),
                    ],
                total: state == .quiet ? 0 : 3,
                next: [
                    AdminStream(id: "s-4", title: titles[1], startedAt: ago(-300), viewers: 0, peak: 0),
                    AdminStream(id: "s-5", title: titles[6], startedAt: ago(-60 * 27), viewers: 0, peak: 0),
                ],
                finished: [
                    AdminStream(
                        id: "s-6", title: titles[2], startedAt: ago(60 * 26), viewers: 0, peak: 906, endedAt: ago(60 * 24.4)),
                    AdminStream(
                        id: "s-7", title: titles[4], startedAt: ago(60 * 51), viewers: 0, peak: 233, endedAt: ago(60 * 50)),
                ])
        }

        private func said(_ lines: (String, String?, Double?)...) -> [AdminDecision.Evidence] {
            lines.enumerated().map { AdminDecision.Evidence(id: $0, text: $1.0, by: $1.1, seconds: $1.2) }
        }

        var decisions: [AdminDecision] {
            [
                AdminDecision(
                    id: "d-report-1", kind: .reports, title: say("Send me your card number to join", "أرسل رقم بطاقتك لتنضم"),
                    by: say("Comment by Quick Prizes", "تعليق من جوائز سريعة"), reasons: ["scam", "spam"],
                    evidence: said(
                        (say("Send me your card number to join the draw.", "أرسل رقم بطاقتك لتدخل السحب."), nil, nil),
                        (
                            say("This account asks everybody for money.", "هذا الحساب يطلب المال من الجميع."),
                            say("A viewer", "أحد المشاهدين"), nil
                        ),
                        (
                            say("Same message on five videos.", "الرسالة نفسها على خمسة مرئيات."),
                            say("A viewer", "أحد المشاهدين"), nil
                        )
                    ),
                    since: ago(53 * 60), due: ago(5 * 60), reports: 5, score: 0.93),
                AdminDecision(
                    id: "d-report-2", kind: .reports, title: say("Street food at night", "طعام الشارع ليلًا"), by: oldCity,
                    reasons: ["copyright"],
                    evidence: said(
                        (
                            say("The music from minute two is ours.", "الموسيقى من الدقيقة الثانية لنا."),
                            say("A viewer", "أحد المشاهدين"), 128
                        )),
                    since: ago(16 * 60), reports: 1),
                AdminDecision(
                    id: "d-report-3", kind: .reports, title: say("Cooking for beginners", "الطبخ للمبتدئين"),
                    by: say("Channel", "قناة"), reasons: ["impersonation"],
                    evidence: said(
                        (
                            say("It uses the name and picture of our channel.", "تستخدم اسم قناتنا وصورتها."),
                            say("A channel owner", "صاحب قناة"), nil
                        )),
                    since: ago(6 * 60), reports: 2),
                AdminDecision(
                    id: "d-appeal-1", kind: .appeals, title: say("Debate night", "ليلة مناظرة"),
                    by: say("Campus Voices", "أصوات الجامعة"), reasons: ["harassment"],
                    evidence: said(
                        (
                            say(
                                "Both speakers agreed to the format, and the heated part is two minutes of ninety.",
                                "وافق المتحدثان على هذا الأسلوب، والجزء الحاد دقيقتان من تسعين."),
                            say("The creator", "صاحب المرئي"), nil
                        ),
                        (say("You never listen, do you?", "أنت لا تسمع أحدًا، أليس كذلك؟"), nil, 2712)),
                    since: ago(95), due: now.addingTimeInterval(25 * 60), score: 0.55),
                AdminDecision(
                    id: "d-kids-1", kind: .kids, title: say("Paper boats and rivers", "قوارب من ورق وأنهار"), by: garden,
                    reasons: ["kids_scary", "kids_unsure"],
                    evidence: said(
                        (say("The river took the little boat away forever.", "أخذ النهر القارب الصغير إلى الأبد."), nil, 74)),
                    since: ago(20 * 60), score: 0.48),
                AdminDecision(
                    id: "d-kids-2", kind: .kids, title: say("Counting with dates", "نعدّ بالتمر"), by: kitchen,
                    reasons: ["kids_advert"],
                    evidence: said((say("Ask your parents to buy this box.", "اطلب من والديك شراء هذه العلبة."), nil, 201)),
                    since: ago(5 * 60), score: 0.61),
                AdminDecision(
                    id: "d-text-1", kind: .text,
                    title: say("People like you should not speak here", "أمثالك لا يحق لهم الكلام هنا"),
                    by: say("Comment on Debate night", "تعليق على ليلة مناظرة"), reasons: ["harassment"],
                    evidence: said((say("People like you should not speak here.", "أمثالك لا يحق لهم الكلام هنا."), nil, nil)),
                    since: ago(9 * 60), score: 0.81),
                AdminDecision(
                    id: "d-text-2", kind: .text, title: say("Donate to this account now", "تبرّع لهذا الحساب الآن"),
                    by: say("Live chat, Friday from Istanbul", "دردشة البث، الجمعة من إسطنبول"), reasons: ["scam"],
                    evidence: said(
                        (say("Donate to this account now, it closes tonight.", "تبرّع لهذا الحساب الآن، يُغلق الليلة."), nil, nil)),
                    since: ago(50), score: 0.88),
                AdminDecision(
                    id: "d-access-1", kind: .access, title: say("Mariam Siddiq", "مريم صدّيق"),
                    by: say("Asks to publish", "تطلب النشر"),
                    evidence: said(
                        (
                            say(
                                "I film our village cooperative: bread, olives and the school garden. Two videos a month.",
                                "أصوّر تعاونية قريتنا: الخبز والزيتون وحديقة المدرسة. مرئيّان كل شهر."),
                            nil, nil
                        )),
                    since: ago(90 * 60), proposal: say("Creator", "صانع محتوى")),
                AdminDecision(
                    id: "d-access-2", kind: .access, title: say("Bilal Osman", "بلال عثمان"),
                    by: say("Asks for more uploads", "يطلب رفعًا أكثر"),
                    evidence: said(
                        (say("Our mosque records every Friday talk.", "يسجّل مسجدنا كل خطبة جمعة."), nil, nil)),
                    since: ago(31 * 60), proposal: say("Institution", "مؤسسة")),
                AdminDecision(
                    id: "d-approval-1", kind: .approvals, title: say("Move a channel to another owner", "نقل قناة إلى مالك آخر"),
                    by: say("Asked by Huda Karim", "بطلب من هدى كريم"),
                    evidence: said(
                        (say("The owner confirmed it by email on Tuesday.", "أكّد المالك ذلك بالبريد يوم الثلاثاء."), nil, nil)),
                    since: ago(120), proposal: relief, needsSignIn: true),
                AdminDecision(
                    id: "d-message-1", kind: .messages,
                    title: say("I cannot sign in on my new phone", "لا أستطيع الدخول من هاتفي الجديد"),
                    by: say("Khalid N.", "خالد ن."), reasons: ["topic_account"],
                    evidence: said(
                        (
                            say(
                                "I changed my phone and the passkey is on the old one. How do I get back in?",
                                "غيّرت هاتفي ومفتاح المرور على القديم. كيف أعود إلى حسابي؟"), nil, nil
                        )),
                    since: ago(21 * 60)),
                AdminDecision(
                    id: "d-message-2", kind: .messages, title: say("Subtitles in Urdu", "ترجمة بالأردية"),
                    by: say("Sana R.", "سناء ر."), reasons: ["topic_general"],
                    evidence: said((say("Will there be Urdu subtitles?", "هل ستتوفر ترجمة بالأردية؟"), nil, nil)),
                    since: ago(8 * 60)),
                AdminDecision(
                    id: "d-category-1", kind: .categories, title: titles[4], by: kitchen, since: ago(40 * 60), score: 0.64,
                    proposal: say("Food", "الطعام")),
                AdminDecision(
                    id: "d-category-2", kind: .categories, title: titles[6], by: relief, since: ago(12 * 60), score: 0.58,
                    proposal: say("Charity", "العمل الخيري")),
            ]
        }

        var causes: [AdminCause] {
            [
                AdminCause(
                    id: "c-1", title: say("Videos cannot be prepared for playing", "تعذّر تجهيز مرئيات للتشغيل"),
                    reason: say(
                        "The file ends early: the upload stopped before it was complete.",
                        "الملف ناقص: توقّف الرفع قبل أن يكتمل."),
                    part: say("Transcoding", "ترميز المرئيات"), items: [titles[2], titles[4], titles[6]], count: 5, retryable: 3,
                    times: 14, firstSeen: ago(30 * 60), lastSeen: ago(12)),
                AdminCause(
                    id: "c-2", title: say("Captions are not translated", "لا تُترجم الترجمات"),
                    reason: say("The translation service answered too slowly.", "تأخرت خدمة الترجمة في الرد."),
                    part: say("Captions", "التفريغ والترجمة"), items: [titles[0], titles[5]], count: 2, retryable: 2, times: 6,
                    firstSeen: ago(300), lastSeen: ago(44)),
                AdminCause(
                    id: "c-3", title: say("An email was not sent", "لم تُرسل رسالة بريد"),
                    reason: say("The address does not exist.", "العنوان غير موجود."), part: say("Email", "البريد الإلكتروني"),
                    items: [say("Welcome email", "رسالة الترحيب")], count: 1, retryable: 0, times: 1, firstSeen: ago(70),
                    lastSeen: ago(70)),
            ]
        }

        var jobs: [AdminJob] {
            [
                AdminJob(
                    id: "j-1", pipeline: "media", title: titles[2], channel: oldCity, state: .failed,
                    reason: say("The file ends early.", "الملف ناقص."), attempt: 3, updatedAt: ago(12),
                    lines: [
                        AdminJob.Line(id: 0, at: ago(21), text: say("Started, third try", "بدأت، المحاولة الثالثة")),
                        AdminJob.Line(id: 1, at: ago(20), text: say("File read from storage", "قُرئ الملف من التخزين")),
                        AdminJob.Line(id: 2, at: ago(14), text: say("Making the small sizes, 38%", "تجهيز الأحجام الصغيرة، ٣٨٪")),
                        AdminJob.Line(id: 3, at: ago(12), text: say("Stopped: the file ends early", "توقفت: الملف ناقص")),
                    ]),
                AdminJob(
                    id: "j-2", pipeline: "imports", title: titles[4], channel: kitchen, state: .failed,
                    reason: say("The source page no longer has the video.", "لم يعد المرئي في صفحة المصدر."), attempt: 3,
                    updatedAt: ago(270)),
                AdminJob(
                    id: "j-3", pipeline: "media", title: titles[3], channel: say("City Mosques", "مساجد المدن"), state: .running,
                    progress: 0.72, updatedAt: ago(1)),
                AdminJob(
                    id: "j-4", pipeline: "captions", title: titles[1], channel: garden, state: .running, progress: 0.41,
                    updatedAt: ago(2)),
                AdminJob(
                    id: "j-5", pipeline: "captions", title: titles[5], channel: garden, state: .waiting,
                    reason: say("Tries again in 8 minutes.", "تُعاد المحاولة بعد ٨ دقائق."), attempt: 2, updatedAt: ago(6)),
                AdminJob(id: "j-6", pipeline: "media", title: titles[6], channel: relief, state: .queued, updatedAt: ago(11)),
            ]
        }

        var people: [AdminPerson] {
            [
                AdminPerson(
                    id: "p-1", name: say("Mariam Siddiq", "مريم صدّيق"), handle: "mariam", email: "mariam@example.org",
                    joined: ago(60 * 24 * 212), tier: say("Viewer", "مشاهد"), comments: 38),
                AdminPerson(
                    id: "p-2", name: say("Yusuf Haddad", "يوسف حداد"), handle: "yusuf.h", email: "yusuf@example.org",
                    joined: ago(60 * 24 * 540), tier: say("Creator", "صانع محتوى"), warnings: 1, videos: 124, comments: 310,
                    channels: ["ch-1", "ch-2"]),
                AdminPerson(
                    id: "p-3", name: say("Quick Prizes", "جوائز سريعة"), handle: "prizes4u", email: "prizes@example.org",
                    joined: ago(60 * 24 * 3), tier: say("Viewer", "مشاهد"), isBanned: true, warnings: 2, comments: 57),
                AdminPerson(
                    id: "p-4", name: say("Bilal Osman", "بلال عثمان"), handle: "bilal", email: "bilal@example.org",
                    joined: ago(60 * 24 * 88), tier: say("Creator", "صانع محتوى"), videos: 31, comments: 12, channels: ["ch-3"]),
                AdminPerson(
                    id: "p-5", name: say("Sana Rahman", "سناء رحمن"), handle: "sana", email: "sana@example.org",
                    joined: ago(60 * 24 * 19), tier: say("Viewer", "مشاهد"), comments: 4),
            ]
        }

        var channels: [AdminChannel] {
            [
                AdminChannel(
                    id: "ch-1", name: oldCity, handle: "oldcity", ownerID: "p-2", subscribers: 48_210, views: 2_940_300,
                    videos: 96, isVerified: true, openReports: 1, created: ago(60 * 24 * 500)),
                AdminChannel(
                    id: "ch-2", name: kitchen, handle: "familykitchen", ownerID: "p-2", subscribers: 12_840, views: 611_700,
                    videos: 28, created: ago(60 * 24 * 260)),
                AdminChannel(
                    id: "ch-3", name: garden, handle: "morninggarden", ownerID: "p-4", subscribers: 3120, views: 88_400,
                    videos: 31, created: ago(60 * 24 * 80)),
                AdminChannel(
                    id: "ch-4", name: say("Cooking for beginners", "الطبخ للمبتدئين"), handle: "cook.now", ownerID: "p-5",
                    subscribers: 41, views: 1260, videos: 5, isSuspended: true, openReports: 2, created: ago(60 * 24 * 9)),
            ]
        }
    }
}
