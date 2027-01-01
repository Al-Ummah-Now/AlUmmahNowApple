import AUNCoreBridge
import AUNPlayer
import SwiftUI

/// What an open player has on screen: its list with the place in it, and the Short that plays. On iPhone and iPad the app
/// holds it, so the player that takes the place of this one, as the window changes between the bar and the side menu, goes
/// on with the same Short.
@MainActor @Observable
final class ShortsStage {
    let feed: ShortsFeedModel
    /// What plays: made anew for each Short.
    var playing: WatchViewModel?
    /// The likes of each Short as the viewer's own like changed them.
    var reactionCounts: [String: Int] = [:]
    /// The player that shows it; only that one may end it.
    @ObservationIgnored private var holder: UUID?
    @ObservationIgnored private var isMoving = false

    init(service: any ShortsServing, queue: ShortsQueue? = nil) {
        feed = ShortsFeedModel(service: service, queue: queue)
    }

    /// The window is about to change its layout: the next player takes this one's place.
    func move() { isMoving = holder != nil }

    func appear(_ player: UUID) {
        holder = player
        isMoving = false
        feed.read()
    }

    /// False where another player has taken over or is about to.
    @discardableResult
    func disappear(_ player: UUID) -> Bool {
        guard holder == player, !isMoving else { return false }
        holder = nil
        feed.close()
        playing?.player.stop()
        return true
    }

    /// Another Short, or the same one again after its player closed; nil while what plays stays.
    func start(_ id: String, catalog: any CatalogServicing) -> WatchViewModel? {
        if let playing, playing.videoID == id, playing.player.item != nil { return nil }
        playing?.player.stop()
        let model = WatchViewModel(videoID: id, catalog: catalog)
        playing = model
        return model
    }

    /// What may be read and played again: nothing while no player shows it.
    var again: WatchViewModel? { holder == nil ? nil : playing }

    func end() {
        playing?.player.stop()
        playing = nil
    }
}

#if os(iOS) || os(macOS)
    /// The sheets a Short opens. They stand around the whole window, so the one that is open stays with what is written in it
    /// when the layout under it changes.
    @MainActor @Observable
    final class ShortSheets {
        enum Sheet: Identifiable {
            case comments(Video)
            case report(ReportSubject)
            case save(String)

            var id: String {
                switch self {
                case .comments(let video): "comments-\(video.id)"
                case .report(let subject): "report-\(subject.id)"
                case .save(let id): "save-\(id)"
                }
            }
        }

        var open: Sheet?
    }

    extension View {
        func shortSheets(_ sheets: ShortSheets, actions: ViewerActions) -> some View {
            sheet(item: Bindable(sheets).open) { sheet in
                switch sheet {
                case .comments(let video): ShortCommentsSheet(video: video, actions: actions)
                case .report(let subject): ReportSheet(subject: subject, actions: actions)
                case .save(let id): SaveToPlaylistSheet(videoID: id, actions: actions)
                }
            }
            .environment(sheets)
        }
    }
#endif
