import Foundation

extension AdminSampleBoard {
    /// The made-up site in one language.
    struct Words {
        let arabic: Bool
        let now: Date

        func ago(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }
        func say(_ english: String, _ arabic: String) -> String { self.arabic ? arabic : english }

        var titles: [String] {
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

        var oldCity: String { say("Old City Walks", "جولات المدينة") }
        var kitchen: String { say("Family Kitchen", "مطبخ العائلة") }
        var garden: String { say("Morning Garden", "حديقة الصباح") }
        var relief: String { say("Hope Relief", "أمل للإغاثة") }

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
    }
}
