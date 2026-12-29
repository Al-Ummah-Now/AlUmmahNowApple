import AUNCoreBridge
import AUNDesign
import Foundation
import Testing

@testable import AUNStudio

/// What an upload says about itself, word for word as approved.
@MainActor struct UploadStatusTests {
    private func job(_ state: UploadJob.State, saved percent: Int64 = 0, failure: String? = nil) -> UploadJob {
        var job = UploadJob(
            batchID: UUID(), index: 0, file: URL(filePath: "/nowhere/a.mp4"), ownsFile: false, fileSize: 1000,
            mimeType: "video/mp4", title: "Friday khutbah", settings: UploadSettings(), channelID: "c1", accountID: "a1")
        job.state = state
        job.offset = percent * 10
        job.failure = failure
        job.ticket = UploadTicket(videoID: "v", tusSessionID: "s", chunkSize: 1 << 20)
        return job
    }

    /// Without the marks that set the direction of Arabic numbers.
    private func plain(_ text: String) -> String {
        text.filter { !["\u{061C}", "\u{200E}", "\u{200F}", "\u{2068}", "\u{2069}"].contains($0) }
    }

    private func words(_ job: UploadJob, _ around: UploadStatus.Around = .init(), _ language: AppLanguage = .en) -> [String] {
        let status = UploadStatus(job, around, L10n(language))
        return [status.line, status.more].compactMap { $0.map(plain) }
    }

    @Test func aMovingUploadSaysWhatIsSavedAndHowLong() {
        let moving = job(.uploading, saved: 42)
        #expect(words(moving) == ["42% uploaded"])
        #expect(words(moving, .init(left: .minutes(12))) == ["42% uploaded, about 12 minutes left"])
        #expect(
            words(moving, .init(left: .hours(3), isSlow: true)) == [
                "42% uploaded, about 3 hours left", "Your internet is slow. Your video is still uploading.",
            ])
        #expect(words(moving, .init(isGoingOn: true)) == ["Continuing from 42%"])
        #expect(words(moving, .init(left: .minutes(12)), .ar) == ["رُفع ٤٢٪، بقي نحو ١٢ دقيقة"])
        #expect(words(moving, .init(left: .hours(3)), .ar) == ["رُفع ٤٢٪، بقي نحو ٣ ساعات"])
        #expect(words(moving, .init(left: .minutes(2)), .ar) == ["رُفع ٤٢٪، بقي نحو دقيقتين"])
    }

    @Test func aLostConnectionIsNoErrorAndSaysNothingIsLost() {
        for wait in [UploadWait.internet, .server] {
            let status = UploadStatus(job(.uploading, saved: 42), .init(wait: wait), L10n(.en))
            #expect(status.line == "Waiting for internet. Your upload will continue on its own.")
            #expect(status.more == "42% is saved.")
            #expect(status.tone == .plain)
            #expect(status.action == nil)
            #expect(status.bar == .saved)
        }
        #expect(
            words(job(.uploading, saved: 42), .init(wait: .internet), .ar)
                == ["بانتظار الإنترنت. سيُكمل الرفع تلقائيًا.", "حُفظ ٤٢٪."])
        #expect(words(job(.preparing), .init(wait: .internet)) == ["Waiting for internet. Your upload will continue on its own."])
    }

    @Test func aWaitingUploadSaysWhy() {
        #expect(words(job(.waiting)) == ["Waiting its turn"])
        #expect(words(job(.waiting, saved: 8)) == ["Waiting its turn", "8% is saved."])
        #expect(
            words(job(.waiting), .init(isSlow: true)) == ["Waiting its turn", "On slow internet, videos upload one at a time."])
    }

    @Test func whatThePersonHasToDoIsOneButton() throws {
        let signIn = UploadStatus(job(.waiting, saved: 68), .init(isSignedOut: true), L10n(.en))
        #expect(signIn.line == "Sign in to finish this upload.")
        #expect(signIn.action == .signIn)
        #expect(UploadStatus(job(.uploading), .init(wait: .signIn), L10n(.en)).action == .signIn)
        let gone = UploadStatus(job(.failed, failure: UploadQueue.fileGoneKey), .init(), L10n(.en))
        #expect(gone.action == .chooseVideo)
        #expect(gone.more == "Choose it again to finish the upload.")
        let other = UploadStatus(job(.failed, failure: UploadQueue.fileGoneKey), .init(isWrongFile: true), L10n(.en))
        #expect(other.action == .chooseVideo)
        #expect(other.line == gone.line)
        #expect(other.more == "Choose the same video file to continue.")
        #expect(UploadStatus(job(.failed, failure: UploadQueue.deletedKey), .init(), L10n(.en)).action == nil)
        var full = job(.failed, failure: UploadQueue.limitKey)
        let now = Date()
        full.retryAt = now.addingTimeInterval(4.6 * 3600)
        let limit = UploadStatus(full, .init(now: now), L10n(.en))
        #expect(limit.line == "Your channel can’t take more videos right now.")
        #expect(limit.more == "Try again in 5 hours.")
        #expect(limit.action == .tryAgain)
    }

    @Test func aPausedUploadSaysWhatIsSavedAndNearItsLastDayThatToo() throws {
        var paused = job(.paused, saved: 42)
        let calendar = DisplayFormat.gregorian
        func at(_ day: Int, _ hour: Int) throws -> Date {
            try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: 30)))
        }
        #expect(words(paused, .init(now: try at(30, 12))) == ["Paused. 42% is saved."], "no day: nothing is removed")
        paused.finishBy = "2026-12-30"
        #expect(words(paused, .init(now: try at(27, 23))) == ["Paused. 42% is saved."])
        for now in [try at(28, 0), try at(30, 23)] {
            #expect(words(paused, .init(now: now)) == ["Finish it by December 30, or it is removed.", "Paused. 42% is saved."])
        }
        #expect(
            words(paused, .init(now: try at(28, 0)), .ar)
                == ["أكمله قبل نهاية ٣٠ ديسمبر، وإلا أُزيل.", "متوقف مؤقتًا. حُفظ ٤٢٪."])
        #expect(words(paused, .init(now: try at(31, 1))) == ["Paused. 42% is saved."])
        #expect(words(job(.paused)) == [L10n(.en)("studio.upload.state.paused")])
    }

    /// The day the server names is the day that is shown, first and last hour of it included.
    @Test func theLastDayIsACalendarDay() throws {
        let day = try #require(UploadDay("2027-01-11"))
        #expect(day.text(L10n(.en)) == "January 11")
        #expect(day.text(L10n(.ar)) == "١١ يناير")
        let parts = DisplayFormat.gregorian.dateComponents([.year, .month, .day], from: day.noon)
        #expect([parts.year, parts.month, parts.day] == [2027, 1, 11])
        #expect(day.toldAt == UploadDay("2027-01-09")?.noon)
        for wrong in ["", "2027-02-30", "2027-1-11", "2027-01-11T00:00:00Z", "soon"] { #expect(UploadDay(wrong) == nil) }
    }

    @Test func thePercentageIsWhatTheServerHas() {
        var moving = job(.uploading, saved: 42)
        moving.inFlight = 500
        #expect(moving.fraction == 0.42)
        moving.offset = 999
        #expect(moving.savedFraction == 0.99, "100% only once everything is there")
        // The server lost some of it: the number stays.
        moving.reached = 999
        moving.offset = 100
        #expect(moving.savedFraction == 0.99)
    }

    @Test func noWordNamesPiecesServersOrLimits() throws {
        let resources = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appending(path: "AUNDesign/Sources/AUNDesign/Resources")
        for (language, words) in [
            ("en", ["server", "piece", "chunk", "limit"]), ("ar", ["خادم", "جزء من", "قطعة", "حد الرفع"]),
        ] {
            let file = resources.appending(path: "\(language).lproj/Localizable.strings")
            let lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").filter { line in
                ["state", "error", "left", "again", "notice", "swipeNote"].contains { part in
                    line.hasPrefix("\"studio.upload.\(part)")
                }
            }
            #expect(lines.count > 40)
            for line in lines {
                let text = line.split(separator: "=", maxSplits: 1).last.map(String.init)?.lowercased() ?? ""
                #expect(!words.contains { text.contains($0) }, "\(line)")
            }
        }
    }

    @Test func theNotificationsSayTheApprovedWords() throws {
        let day = try #require(UploadDay("2026-12-30"))
        let saved = job(.waiting, saved: 68)
        #expect(
            UploadNotices.signIn(saved, L10n(.en))
                == .init(title: "Sign in to finish your upload", body: "“Friday khutbah” is 68% uploaded and saved."))
        #expect(
            UploadNotices.stop(job(.failed, failure: UploadQueue.fileGoneKey), L10n(.en))
                == .init(
                    title: "An upload stopped",
                    body: "The file of “Friday khutbah” is no longer on this phone. Choose it again to finish."))
        let gone = job(.failed, failure: UploadQueue.fileGoneKey)
        #expect(
            UploadNotices.stop(gone, isPad: true, L10n(.en)).body
                == "The file of “Friday khutbah” is no longer on this iPad. Choose it again to finish.")
        #expect(UploadNotices.stop(gone, isPad: true, L10n(.ar)).body.contains("على هذا الجهاز"))
        #expect(
            UploadNotices.removal(saved, by: day, L10n(.en))
                == .init(
                    title: "Finish your upload by December 30",
                    body: "“Friday khutbah” is 68% uploaded. Open Studio to continue, or it is removed."))
        #expect(plain(UploadNotices.removal(saved, by: day, L10n(.ar)).title) == "أكمل الرفع قبل نهاية ٣٠ ديسمبر")
        #expect(plain(UploadNotices.signIn(saved, L10n(.ar)).body) == "رُفع ٦٨٪ من «Friday khutbah» وحُفظ.")
    }
}

/// How big a piece is and how long the rest takes.
struct UploadPaceTests {
    private let recommended = 64 << 20

    private func pace(at speed: Double) -> UploadPace {
        var pace = UploadPace()
        for _ in 0..<12 {
            let piece = pace.piece(recommended: recommended, away: false, serverKeeps: false)
            pace.arrived(piece, in: Double(piece) / speed)
        }
        return pace
    }

    @Test func aPieceTakesTenSecondsAtMostOnEveryLine() {
        // 64 kbit/s, 128 kbit/s, 1 Mbit/s, 50 Mbit/s; the size with the app open, and away
        for (speed, front, away) in [
            (8_000.0, 64 << 10, 128 << 10), (16_000, 128 << 10, 256 << 10), (125_000, 1 << 20, 2 << 20),
            (6_250_000, 32 << 20, 64 << 20),
        ] {
            let pace = pace(at: speed)
            #expect(pace.piece(recommended: recommended, away: false, serverKeeps: false) == Int64(front), "\(speed)")
            #expect(pace.piece(recommended: recommended, away: true, serverKeeps: false) == Int64(away), "\(speed)")
            #expect(pace.isSlow == (speed < 250_000))
        }
    }

    @Test func aPieceKeepsToTheServersNumbers() {
        var fast = UploadPace()
        for _ in 0..<10 { fast.arrived(64 << 20, in: 1) }
        #expect(fast.piece(recommended: 5 << 20, away: false, serverKeeps: true) == 5 << 20)
        #expect(fast.piece(recommended: 500 << 20, away: true, serverKeeps: true) == 90 << 20)
        #expect(UploadPace().piece(recommended: recommended, away: false, serverKeeps: false) == 64 << 10)
        #expect(UploadPace().piece(recommended: recommended, least: 200_000, away: false, serverKeeps: false) == 200_000)
        #expect(UploadPace().piece(recommended: 1024, least: 200_000, away: false, serverKeeps: false) == 1024)
    }

    @Test func aBreakMakesTheNextPieceSmaller() {
        var pace = pace(at: 209_716)
        let before = pace.piece(recommended: recommended, away: false, serverKeeps: false)
        pace.lost(away: false)
        #expect(pace.piece(recommended: recommended, away: false, serverKeeps: false) == before / 2)
        for _ in 0..<20 { pace.lost(away: false) }
        #expect(pace.piece(recommended: recommended, away: false, serverKeeps: false) == 64 << 10)
    }

    /// Finishing comes first while the app is away, so pieces are larger, but one that cannot get through gets smaller.
    @Test func aPieceThatKeepsFailingWhileTheAppIsAwayShrinksToTheLeast() {
        var pace = pace(at: 125_000)
        var sizes: [Int64] = []
        for _ in 0..<5 {
            sizes.append(pace.piece(recommended: recommended, away: true, serverKeeps: false))
            pace.lost(away: true)
        }
        #expect(sizes == [2 << 20, 512 << 10, 128 << 10, 64 << 10, 64 << 10])
        #expect(pace.piece(recommended: recommended, away: false, serverKeeps: false) == 1 << 20)
        pace.gotThroughAway()
        #expect(pace.piece(recommended: recommended, away: true, serverKeeps: false) == 2 << 20)
        #expect(pace.piece(recommended: recommended, away: true, serverKeeps: true) == 64 << 20)
    }

    /// Pieces of a line that breaks: a twelfth of the time between two breaks, a fifth while the app is away.
    @Test func onALineThatBreaksAPieceIsAPartOfTheTimeBetween() {
        for (speed, up, front, away) in [
            (8_000.0, 55.0, 64 << 10, 64 << 10), (16_000, 55, 64 << 10, 128 << 10), (125_000, 60, 512 << 10, 1 << 20),
            (125_000, 250, 1 << 20, 2 << 20),
        ] {
            var pace = pace(at: speed)
            pace.broke(after: up)
            #expect(pace.piece(recommended: recommended, away: false, serverKeeps: false) == Int64(front), "\(speed)")
            #expect(pace.piece(recommended: recommended, away: true, serverKeeps: false) == Int64(away), "\(speed)")
        }
    }

    @Test func aSteadyLineGetsItsSizesBack() {
        var pace = pace(at: 167_772)
        let normal = pace.piece(recommended: recommended, away: false, serverKeeps: false)
        pace.broke(after: 30)
        pace.broke(after: 60)
        #expect(pace.upTime == 45)
        let small = pace.piece(recommended: recommended, away: false, serverKeeps: false)
        #expect(small < normal)
        pace.isUp(for: 40)
        #expect(pace.upTime == 45)
        pace.isUp(for: 200)
        #expect(pace.piece(recommended: recommended, away: false, serverKeeps: false) > small)
        pace.isUp(for: 300)
        #expect(pace.upTime == nil)
        #expect(pace.piece(recommended: recommended, away: false, serverKeeps: false) == normal)
    }

    /// The next start of the app begins with small pieces, for this server and no other.
    @MainActor @Test func theTimeBetweenBreaksIsKeptForEachServer() throws {
        let defaults = try #require(UserDefaults(suiteName: "line-\(UUID().uuidString)"))
        let line = UploadLine(timing: .live, defaults: defaults)
        line.goes(to: "a.example")
        line.answered(at: 100)
        line.answered(at: 140)
        line.broke(quiet: true, at: 200)
        #expect(line.pace.upTime == 40)
        // Nothing got through since: that says nothing new.
        line.broke(quiet: false, at: 210)
        #expect(line.pace.upTime == 40)

        let next = UploadLine(timing: .live, defaults: defaults)
        next.goes(to: "b.example")
        #expect(next.pace.piece(recommended: recommended, away: false, serverKeeps: false) == 64 << 10)
        #expect(next.pace.upTime == nil)
        next.goes(to: "a.example")
        #expect(next.pace.upTime == 40)
        #expect(next.pace.piece(recommended: recommended, away: false, serverKeeps: false) == 64 << 10)
        next.answered(at: 1000)
        next.answered(at: 1301)
        #expect(UploadLine(timing: .live, defaults: defaults).pace.upTime == nil)
        #expect((defaults.dictionary(forKey: "AUNStudioUploadLineUpTime") ?? [:]).isEmpty)
    }

    @Test func pausesGrowToFiveMinutes() {
        #expect((0..<12).map { UploadTiming.live.pause(after: $0) } == [1, 2, 4, 8, 16, 32, 64, 128, 256, 300, 300, 300])
        #expect((0..<7).map { UploadTiming.live.pause(after: $0, unreached: true) } == [1, 2, 4, 8, 16, 30, 30])
    }

    @Test func theTimeLeftCountsDownAndDoesNotJump() {
        var left = UploadTimeLeft()
        var shown: [UploadTimeLeft.Shown] = []
        // 1 MB/s of 1200 MB, with a speed that swings by a third from one second to the next
        var sent: Int64 = 0
        for second in 0..<600 {
            sent += second.isMultiple(of: 2) ? 1_333_333 : 666_667
            if let text = left.saw(sent, of: 1_200_000_000, at: Double(second)), shown.last != text { shown.append(text) }
        }
        #expect(shown.count <= 13, "\(shown)")
        let minutes = shown.map { if case .minutes(let count) = $0 { count } else { 0 } }
        #expect(minutes == minutes.sorted(by: >), "\(minutes)")
        #expect(minutes.first.map { (18...21).contains($0) } == true)
    }

    /// "Slow" is said after a minute of slow sending, and no more after a minute of a good line.
    @MainActor @Test func slowIsSaidAfterAMinuteAndEndsAfterOne() {
        let line = UploadLine(timing: .live)
        line.arrived(256 << 10, in: 32, sharing: 1)
        #expect(!line.isSlow)
        line.arrived(256 << 10, in: 61, sharing: 1)
        let now = ProcessInfo.processInfo.systemUptime
        line.tellSpeed(at: now + 29)
        #expect(line.isSlow)
        for _ in 0..<4 { line.arrived(8 << 20, in: 1, sharing: 1) }
        line.tellSpeed(at: now + 30)
        #expect(line.isSlow)
        line.tellSpeed(at: now + 62)
        #expect(!line.isSlow)
    }
}
