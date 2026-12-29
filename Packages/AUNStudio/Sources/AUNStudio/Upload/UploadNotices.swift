import AUNCoreBridge
import AUNDesign
import Foundation

#if os(iOS)
    import UIKit
    @preconcurrency import UserNotifications
#endif

/// Notifications of this device about an upload that needs the person, while the app is not on the screen: sign in, stopped,
/// and the last days before an unfinished upload is removed. Uploads that go on by themselves say nothing.
@MainActor
final class UploadNotices {
    /// Asked anew each time: the language can change while uploads run.
    private var l10n: L10n { L10n(AppLanguage.current()) }

    /// The words of a notification.
    struct Text: Equatable {
        var title: String
        var subtitle = ""
        var body: String
    }

    static func signIn(_ job: UploadJob, _ l10n: L10n) -> Text {
        Text(
            title: l10n("studio.upload.notice.signIn"),
            body: l10n("studio.upload.notice.signIn.body", job.title, DisplayFormat.percent(job.savedFraction, l10n.language)))
    }

    static func stop(_ job: UploadJob, isPad: Bool = false, _ l10n: L10n) -> Text {
        let title = l10n("studio.upload.notice.stopped")
        if job.failure == UploadQueue.fileGoneKey {
            return Text(title: title, body: l10n("studio.upload.notice.stopped.gone\(isPad ? ".pad" : "")", job.title))
        }
        return Text(title: title, subtitle: job.title, body: l10n(job.failure ?? "studio.upload.error.invalid"))
    }

    static func publishTime(_ job: UploadJob, _ l10n: L10n) -> Text {
        Text(title: job.title, body: l10n("studio.upload.state.timePassed"))
    }

    static func removal(_ job: UploadJob, by day: UploadDay, _ l10n: L10n) -> Text {
        Text(
            title: l10n("studio.upload.notice.expires", day.text(l10n)),
            body: l10n("studio.upload.notice.expires.body", job.title, DisplayFormat.percent(job.savedFraction, l10n.language)))
    }

    #if os(iOS)
        private enum Kind: String, CaseIterable { case signIn, stopped, expires }

        private func id(_ kind: Kind, _ job: UUID) -> String { "upload-\(kind.rawValue)-\(job.uuidString)" }

        func needsSignIn(_ job: UploadJob) { tell(.signIn, job, Self.signIn(job, l10n)) }

        func stopped(_ job: UploadJob) {
            forget(job.id)
            tell(.stopped, job, Self.stop(job, isPad: UIDevice.current.userInterfaceIdiom == .pad, l10n))
        }

        /// The video is up, and does not publish by itself any more.
        func needsPublishTime(_ job: UploadJob) { tell(.stopped, job, Self.publishTime(job, l10n)) }

        /// Sets the notice two days before the last day of each unfinished upload; none where the server names no day.
        func plan(for jobs: [UploadJob]) {
            for job in jobs where job.state != .done && job.state != .failed {
                guard let day = job.finishBy.flatMap(UploadDay.init), job.savedFraction > 0 else {
                    let ids = [id(.expires, job.id)]
                    UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
                    continue
                }
                let wait = day.toldAt.timeIntervalSinceNow
                if wait > 0 { add(.expires, job, Self.removal(job, by: day, l10n), after: wait) }
            }
        }

        #if DEBUG
            /// The notice of the last days at once, for the review pictures.
            func showRemoval(_ job: UploadJob) {
                if let day = job.finishBy.flatMap(UploadDay.init) {
                    add(.expires, job, Self.removal(job, by: day, l10n), after: nil)
                }
            }
        #endif

        func forget(_ job: UUID) {
            let ids = Kind.allCases.map { id($0, job) }
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids)
        }

        /// On the screen the queue says it already.
        private func tell(_ kind: Kind, _ job: UploadJob, _ text: Text) {
            if UIApplication.shared.applicationState != .active { add(kind, job, text, after: nil) }
        }

        private func add(_ kind: Kind, _ job: UploadJob, _ text: Text, after seconds: TimeInterval?) {
            let content = UNMutableNotificationContent()
            content.title = text.title
            content.subtitle = text.subtitle
            content.body = text.body
            content.sound = .default
            content.threadIdentifier = "uploads"
            content.userInfo = ["url": "/upload"]
            let trigger = seconds.map { UNTimeIntervalNotificationTrigger(timeInterval: $0, repeats: false) }
            let request = UNNotificationRequest(identifier: id(kind, job.id), content: content, trigger: trigger)
            UNUserNotificationCenter.current().add(request) { error in
                if let error { AUNLog.studio.error("An upload notification was not taken: \(error)") }
            }
        }
    #else
        func needsSignIn(_ job: UploadJob) {}
        func stopped(_ job: UploadJob) {}
        func needsPublishTime(_ job: UploadJob) {}
        func plan(for jobs: [UploadJob]) {}
        func forget(_ job: UUID) {}
    #endif
}
