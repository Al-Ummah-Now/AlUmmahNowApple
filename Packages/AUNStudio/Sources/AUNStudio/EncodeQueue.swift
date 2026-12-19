import AUNCoreBridge
import Foundation
import Observation

public enum QueueItemStatus: Hashable, Sendable {
    case waiting, running, done, failed
}

public struct EncodeQueueItem: Identifiable, Hashable, Sendable {
    public let id = UUID()
    public let source: URL
    public var status: QueueItemStatus = .waiting
    public var fraction: Double = 0
    public var usedHardware: Bool?
    public var output: URL?
}

/// Encodes one file at a time, so a long batch doesn't saturate the media engine.
@MainActor @Observable
public final class EncodeQueue {
    public private(set) var items: [EncodeQueueItem] = []
    public private(set) var isRunning = false
    private let planner: any EncodePlanning
    private let encoder = VideoToolboxEncoder()
    private let outputDirectory: URL
    private var task: Task<Void, Never>?
    /// The preset of the last Start, while jobs still wait for it: resuming uploads goes on with it.
    private var startedPreset: EncodePreset?
    /// The job "Pause everything now" stopped: it waits to begin again from the start.
    private var interrupted: UUID?
    /// Uploads are paused (the Upload page): no job begins until they are resumed.
    public private(set) var isHeld = false

    public init(planner: any EncodePlanning = NativeEncodePlanner(), outputDirectory: URL) {
        self.planner = planner
        self.outputDirectory = outputDirectory
    }

    public func add(_ sources: [URL]) {
        items += sources.map { EncodeQueueItem(source: $0) }
    }

    public func start(preset: EncodePreset = .lecture) {
        startedPreset = preset
        guard !isRunning, !isHeld else { return }
        isRunning = true
        task = Task { [weak self] in
            await self?.drain(preset)
            self?.isRunning = false
        }
    }

    public func cancel() {
        interrupted = nil
        task?.cancel()
    }

    /// Follows the Upload page's pause: `newWork` lets the running job finish and begins no other; `everything` stops
    /// the running one too (it waits to begin again); `off` goes on where Start left off.
    public func follow(_ hold: UploadHold) {
        switch hold {
        case .off:
            guard isHeld else { return }
            isHeld = false
            if let startedPreset, items.contains(where: { $0.status == .waiting }) { start(preset: startedPreset) }
        case .newWork:
            isHeld = true
        case .everything:
            isHeld = true
            if let running = items.first(where: { $0.status == .running }) {
                interrupted = running.id
                task?.cancel()
            }
        }
    }

    public func waitUntilFinished() async { await task?.value }

    private func update(_ id: UUID, _ change: (inout EncodeQueueItem) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[index])
    }

    private func drain(_ preset: EncodePreset) async {
        while !Task.isCancelled, !isHeld, let item = items.first(where: { $0.status == .waiting }) {
            update(item.id) { $0.status = .running }
            let accessing = item.source.startAccessingSecurityScopedResource()
            defer { if accessing { item.source.stopAccessingSecurityScopedResource() } }
            do {
                try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
                let plan = planner.plan(source: item.source, preset: preset, outputDirectory: outputDirectory)
                let id = item.id
                let outcome = try await encoder.encode(plan) { fraction in
                    await self.update(id) { $0.fraction = fraction }
                }
                update(item.id) {
                    $0.status = .done
                    $0.fraction = 1
                    $0.usedHardware = outcome.usedHardware
                    $0.output = outcome.output
                }
            } catch {
                if interrupted == item.id {
                    // Stopped by "Pause everything now": it begins again from the start
                    interrupted = nil
                    update(item.id) {
                        $0.status = .waiting
                        $0.fraction = 0
                    }
                } else {
                    AUNLog.studio.error("Encode failed: \(error)")
                    update(item.id) { $0.status = .failed }
                }
            }
        }
        if !items.contains(where: { $0.status == .waiting }) { startedPreset = nil }
    }
}
