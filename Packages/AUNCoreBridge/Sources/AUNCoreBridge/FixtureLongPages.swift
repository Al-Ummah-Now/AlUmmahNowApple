import Foundation

/// `-AUNFixtureLongPages YES`: the fixture pages are longer than the screen, for frames and tests of a page that scrolls.
enum FixtureLongPages {
    static var isOn: Bool { UserDefaults.standard.bool(forKey: "AUNFixtureLongPages") }

    /// `items`, and with long pages `rounds` of them in all, each copy with its number (from 2).
    static func repeated<Item>(_ items: [Item], rounds: Int = 4, copy: (Item, Int) -> Item) -> [Item] {
        guard isOn else { return items }
        return items + (2...rounds).flatMap { round in items.map { copy($0, round) } }
    }

    static func events(_ events: [CalendarEvent]) -> [CalendarEvent] {
        repeated(events, rounds: 16) { event, round in
            var event = event
            event.streamId += "-\(round)"
            return event
        }
    }
}
