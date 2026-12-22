import Foundation

/// Picks the video bitrate from how long segments take to send. One step down for a segment that takes longer than it
/// lasts; one step up only after half a minute of segments that went out in under half their length.
struct LiveBitrate: Equatable, Sendable {
    static let steps = [2_500_000, 1_800_000, 1_300_000, 900_000, 600_000]
    static let calmSegments = 15

    private var step = 0
    private var calm = 0

    var current: Int { Self.steps[step] }
    var isReduced: Bool { step > 0 }

    /// `took`: seconds the segment's own request needed. `waiting`: seconds of video still unsent after it.
    mutating func sent(_ segment: LiveSegment, took: Double, waiting: Double) {
        if took > segment.duration {
            calm = 0
            // Segments encoded before the last step down say nothing about the bitrate in use now.
            if segment.bitrate <= current { step = min(step + 1, Self.steps.count - 1) }
        } else if took < segment.duration / 2, waiting < LiveFormat.segmentSeconds * 2 {
            calm += 1
            if calm >= Self.calmSegments, step > 0 {
                step -= 1
                calm = 0
            }
        } else {
            calm = 0
        }
    }
}
