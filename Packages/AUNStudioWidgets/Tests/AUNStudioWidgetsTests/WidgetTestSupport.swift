import AUNCoreBridge
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import os

@testable import AUNStudioWidgets

/// Noon UTC on 11 December 2026, a Friday.
let testNow = Date(timeIntervalSince1970: 1_797_019_200 - 12 * 3600)

/// A folder of its own, gone after the test.
func withStore(_ body: (WidgetSnapshotStore) async throws -> Void) async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "widgets-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    try await body(WidgetSnapshotStore(folder: folder))
}

func testSnapshot(_ channels: [WidgetChannel], current: String? = nil) -> WidgetSnapshot {
    WidgetSnapshot(
        status: .signedIn, language: .en, themeID: "lantern", host: AppLink.hosts.sorted()[0], currentChannelID: current,
        channels: channels)
}

/// `count` days up to `now`'s, the oldest with 1 view, the next with 2…
func testDays(_ count: Int, now: Date = testNow, views: (Int) -> Int = { $0 + 1 }) -> [DailyMetric] {
    let first = WidgetReader.lastDays(count, now: now).start
    return (0..<count).map { index in
        DailyMetric(
            date: first.addingTimeInterval(Double(index) * 86400).formatted(.iso8601.year().month().day()), views: views(index),
            subscribers: index % 2, watchTime: Double(views(index)) * 60)
    }
}

/// The server behind a reader: what it answers and what it was asked.
final class FakeSource: Sendable {
    struct State {
        var asked: [String] = []
        var failures: [String: CoreError] = [:]
        var stats: @Sendable (DateInterval) -> ChannelStats = { period in
            let count = Int((period.duration / 86400).rounded(.down)) + 1
            return ChannelStats(
                totalViews: 5000, totalVideos: 4, totalSubscribers: 321, daily: testDays(count, now: period.end),
                audience: AudienceStats(totalViews: 10, countries: ["EG": 6, "SA": 4], devices: ["phone": 10]))
        }
        var latest: StudioVideo? = StudioVideo(
            id: "new", title: "Newest", thumbnailURL: URL(string: "https://example.com/a.jpg"), views: 90, likes: 7, comments: 2,
            dateCreated: testNow)
        var top = [VideoStats(videoID: "one", title: "One", views: 900, rangeViews: 50)]
        var streams: [StudioLiveStream] = []
        var live = StudioLiveState(status: .live, viewers: 12)
    }

    let state = OSAllocatedUnfairLock(initialState: State())
    var asked: [String] { state.withLock { $0.asked } }
    func set(_ change: @Sendable (inout State) -> Void) { state.withLock { change(&$0) } }

    private func ask<Answer: Sendable>(_ name: String, _ answer: @Sendable (State) -> Answer) throws -> Answer {
        try state.withLock { state in
            state.asked.append(name)
            if let failure = state.failures[name] { throw failure }
            return answer(state)
        }
    }

    var source: WidgetSource {
        WidgetSource(
            stats: { _, period in try self.ask("stats") { $0.stats(period) } },
            days: { _, period in try self.ask("days") { $0.stats(period) } },
            top: { _, _, _ in try self.ask("top") { $0.top } }, latest: { _ in try self.ask("latest") { $0.latest } },
            streams: { _ in try self.ask("streams") { $0.streams } },
            liveState: { _, _ in try self.ask("state") { $0.live } },
            art: { _ in try self.ask("art") { _ in testPicture(width: 1600, height: 900) } })
    }
}

/// A JPEG of one colour.
func testPicture(width: Int, height: Int) -> Data {
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(CGColor(red: 0.1, green: 0.4, blue: 0.5, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let data = NSMutableData()
    let target = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(target, context.makeImage()!, nil)
    CGImageDestinationFinalize(target)
    return data as Data
}
