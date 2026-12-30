#if DEBUG
    import AUNCoreBridge
    import AUNDesign
    import Foundation

    #if os(iOS)
        import UIKit
        @preconcurrency import UserNotifications
    #endif

    /// Uploads that stand in one state, for UI tests and review pictures: `-AUNFixtureUploads slow` (or `offline`,
    /// `needsYou`, `goingOn`, `good`, `notices`, `timePassed`, `processed`). Fixtures only. Nothing of them runs.
    enum ShownUploads: String {
        case slow, offline, needsYou, goingOn, good, notices, timePassed, processed

        static var fromLaunchArguments: ShownUploads? {
            UserDefaults.standard.string(forKey: "AUNFixtureUploads").flatMap(ShownUploads.init)
        }
    }

    extension UploadQueue {
        private enum Clip: Int {
            case khutbah, tafsir, lecture, night, seerah, reminders

            func title(_ language: AppLanguage) -> String {
                let en = [
                    "Friday khutbah: patience", "Tafsir of Surah Al-Kahf, part 2",
                    "VID_20261227_193015_Lecture_on_the_rights_of_neighbors_full_recording_final", "The night prayer",
                    "Seerah: the Hijrah", "Ramadan reminders",
                ]
                let ar = [
                    "خطبة الجمعة: الصبر", "تفسير سورة الكهف، الجزء الثاني",
                    "محاضرة_عن_حقوق_الجار_التسجيل_الكامل_النسخة_النهائية_للنشر_على_القناة", "قيام الليل", "السيرة: الهجرة",
                    "تذكيرات رمضان",
                ]
                return (language == .ar ? ar : en)[rawValue]
            }
        }

        func show(_ shown: ShownUploads) {
            // A held account's uploads never start.
            if shown != .timePassed { heldAccounts.insert(FixtureAccountService.creator.id) }
            switch shown {
            case .slow:
                line.showSlow()
                line.show(add(.khutbah, .uploading, saved: 42), left: .hours(3))
                add(.tafsir, .waiting, saved: 8)
                add(.lecture, .waiting)
            case .offline:
                line.show(add(.khutbah, .uploading, saved: 42), wait: .internet)
                line.show(add(.lecture, .preparing), wait: .internet)
            case .needsYou:
                line.show(add(.tafsir, .waiting, saved: 68), wait: .signIn)
                add(.khutbah, .paused, saved: 42) { $0.finishBy = Self.day(in: 2) }
                add(.night, .failed) { $0.failure = Self.fileGoneKey }
                add(.seerah, .failed) {
                    $0.failure = Self.limitKey
                    $0.retryAt = Date().addingTimeInterval(5 * 3600 - 60)
                }
                add(.reminders, .failed) { $0.failure = Self.deletedKey }
                add(.lecture, .paused) { $0.failure = Self.termsRequiredKey }
            case .goingOn:
                line.goingOn.insert(add(.khutbah, .uploading, saved: 42))
                add(.tafsir, .paused, saved: 68)
                add(.reminders, .done)
            case .good:
                line.show(add(.khutbah, .uploading, saved: 42), left: .minutes(12))
                add(.tafsir, .waiting)
                add(.reminders, .done)
            case .notices: showNotices()
            case .processed:
                // One of the fixture channel's videos, so that its editor opens.
                let ready = add(.khutbah, .done) {
                    $0.ticket = UploadTicket(videoID: "fixture-content-4", tusSessionID: "fixture", chunkSize: 64 << 20)
                }
                outcomes[ready] = .ready
                outcomes[add(.night, .done)] = .failed
                outcomes[add(.seerah, .done)] = .deleted
                add(.reminders, .done)
            case .timePassed:
                add(.khutbah, .done) {
                    $0.settings.scheduleAt = Date().addingTimeInterval(-3600)
                    $0.timePassed = true
                }
                add(.reminders, .done)
            }
        }

        @discardableResult
        private func add(
            _ clip: Clip, _ state: UploadJob.State, saved percent: Int64 = 0, _ change: (inout UploadJob) -> Void = { _ in }
        ) -> UUID {
            var job = UploadJob(
                batchID: UUID(), index: jobs.count, file: URL(filePath: "/nowhere/\(clip.rawValue).mp4"), ownsFile: false,
                fileSize: 1_000_000_000, mimeType: "video/mp4", title: clip.title(.current()), settings: UploadSettings(),
                channelID: "fixture-channel", accountID: FixtureAccountService.creator.id)
            job.state = state
            job.offset = job.fileSize / 100 * percent
            job.ticket = UploadTicket(videoID: "fixture-\(clip.rawValue)", tusSessionID: "fixture", chunkSize: 64 << 20)
            change(&job)
            jobs.append(job)
            return job.id
        }

        private static func day(in days: Int) -> String {
            let calendar = DisplayFormat.gregorian
            let date = calendar.date(byAdding: .day, value: days, to: Date()) ?? Date()
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            return [parts.year, parts.month, parts.day].map { ($0 ?? 0) < 10 ? "0\($0 ?? 0)" : "\($0 ?? 0)" }.joined(
                separator: "-")
        }

        /// Asks for the permission, and gives the three notifications once the app has left the screen.
        private func showNotices() {
            #if os(iOS)
                let signIn = add(.tafsir, .waiting, saved: 68)
                let gone = add(.night, .failed) { $0.failure = Self.fileGoneKey }
                let ending = add(.khutbah, .paused, saved: 42) { $0.finishBy = Self.day(in: 2) }
                let notices = UploadNotices()
                Task {
                    _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                    while UIApplication.shared.applicationState != .background { try? await Task.sleep(for: .milliseconds(200)) }
                    line.backgroundTime.renew()
                    if let job = job(signIn) { notices.needsSignIn(job) }
                    if let job = job(gone) { notices.stopped(job) }
                    if let job = job(ending) { notices.showRemoval(job) }
                }
            #endif
        }
    }
#endif
