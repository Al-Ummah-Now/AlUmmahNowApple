import AUNCoreBridge
import Foundation

/// The list read again behind what it shows: no blank page, and every page, the selection and the place in it stay.
extension ContentModel {
    /// A video of this channel is being processed: the list changes by itself.
    var isProcessing: Bool {
        (counts[.processing] ?? 0) > 0 || items.contains { $0.studioStatus == .processing }
    }

    /// False when what is shown changed meanwhile, so the answer was not used.
    func refresh() async -> Bool {
        // The first load has its own place, and a load under way is what is asked for.
        guard list != .trash, state != .idle, state != .loading else { return true }
        guard knowsServer else {
            reload()
            return true
        }
        let generation = loadGeneration
        let query = self.query
        var fresh: [StudioVideo] = []
        var seen = Set<String>()
        var next: String?
        do {
            async let counts = services.studio.contentSummary(channelID: channelID, accountID: accountID)
            var hasMore = true
            // Every page that was scrolled to.
            while hasMore {
                let page = try await services.studio.content(
                    channelID: channelID, query: query, cursor: next, accountID: accountID)
                guard generation == loadGeneration else { return false }
                fresh += page.items.filter { seen.insert($0.id).inserted }
                next = page.cursor
                hasMore = next != nil && !page.items.isEmpty && fresh.count < items.count
            }
            let summary = try? await counts
            // Edited, deleted, filtered or scrolled further meanwhile: the answer is older than what is shown.
            guard !Task.isCancelled, generation == loadGeneration else { return false }
            show(fresh, cursor: next, summary: summary)
        } catch {
            guard !Task.isCancelled, (error as? CoreError) != .cancelled else { return true }
            AUNLog.studio.info("The videos stay as they are: \(error)")
        }
        return true
    }
}
