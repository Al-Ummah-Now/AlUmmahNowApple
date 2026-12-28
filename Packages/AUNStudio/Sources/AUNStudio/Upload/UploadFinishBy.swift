import AUNCoreBridge
import AUNDesign
import Foundation

/// The last day to finish an upload, as the server says it: a day of the calendar ("2027-01-11") without a time or a zone,
/// so it is the same day everywhere.
struct UploadDay: Equatable, Sendable {
    /// Noon of that day where the person is: far enough from both ends of the day to stay in it.
    let noon: Date

    init?(_ text: String) {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard parts.map(\.count) == [4, 2, 2], let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else {
            return nil
        }
        let wanted = DateComponents(year: year, month: month, day: day, hour: 12)
        guard wanted.isValidDate(in: DisplayFormat.gregorian), let noon = DisplayFormat.gregorian.date(from: wanted) else {
            return nil
        }
        self.noon = noon
    }

    /// Whole days of the calendar from `now` to it; negative once it is over.
    func daysLeft(from now: Date) -> Int {
        let calendar = DisplayFormat.gregorian
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: noon)).day ?? 0
    }

    /// When the person is told: noon, two days before.
    var toldAt: Date { DisplayFormat.gregorian.date(byAdding: .day, value: -Self.toldBefore, to: noon) ?? noon }
    static let toldBefore = 2

    /// "January 11", «١١ يناير».
    func text(_ l10n: L10n) -> String { DisplayFormat.date(noon, .dateTime.month(.wide).day(), l10n.language) }
}

extension UploadQueue {
    /// Every byte moves the day, and the days are long: while an upload goes it is asked for four times a day.
    private static let finishByAge: TimeInterval = 6 * 3600

    /// The upload has a day only while the server says one.
    func setFinishBy(_ id: UUID, _ day: String?) {
        line.finishByAsked[id] = Date()
        if job(id)?.finishBy != day { update(id) { $0.finishBy = day } }
        if let job = job(id) { notices?.plan(for: [job]) }
    }

    func askFinishByIfOld(_ id: UUID) {
        if line.finishByAsked[id].map({ $0.timeIntervalSinceNow < -Self.finishByAge }) ?? true { askFinishBy(id) }
    }

    /// Asks the server for the day of an unfinished upload. Without an answer the last one stays.
    func askFinishBy(_ id: UUID) {
        guard let job = job(id), let ticket = job.ticket, job.state != .done, signedInAccounts.contains(job.accountID),
            !heldAccounts.contains(job.accountID), !isBlocked(job.accountID)
        else { return }
        line.finishByAsked[id] = Date()
        let studio = self.studio
        Task { [weak self] in
            guard
                let day = try? await studio.uploadFinishBy(
                    videoID: ticket.videoID, channelID: job.channelID, accountID: job.accountID)
            else { return }
            self?.setFinishBy(id, day.date)
        }
    }

    /// For uploads that stand still, whose day comes nearer: when the app is opened and when somebody signs in.
    func askFinishByOfResting() {
        for job in jobs where [.paused, .waiting].contains(job.state) && job.savedFraction > 0 { askFinishBy(job.id) }
    }
}
