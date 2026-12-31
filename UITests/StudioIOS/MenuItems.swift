import XCTest

extension XCUIApplication {
    /// The Accounts item of the identity menu. iOS 27 menus drop SwiftUI accessibility identifiers on their items, so
    /// it also matches the item's label (en and ar).
    var accountsMenuItem: XCUIElement {
        buttons.matching(NSPredicate(format: "identifier == 'accounts-manage' OR label IN {'Accounts', 'الحسابات'}"))
            .firstMatch
    }

    /// The identity menu's "Share channel" item, by identifier or label (en and ar), as for `accountsMenuItem`.
    var channelShareMenuItem: XCUIElement {
        buttons.matching(
            NSPredicate(format: "identifier == 'channel-share' OR label IN {'Share channel', 'مشاركة القناة'}")
        ).firstMatch
    }

    /// The identity menu's "Permissions", "Channel invitations (…)" and "Leave channel" items, as for `accountsMenuItem`.
    var permissionsMenuItem: XCUIElement {
        buttons.matching(NSPredicate(format: "identifier == 'channel-permissions' OR label IN {'Permissions', 'الأذونات'}"))
            .firstMatch
    }

    var invitationsMenuItem: XCUIElement {
        buttons.matching(
            NSPredicate(
                format: "identifier == 'channel-invitations' OR label BEGINSWITH 'Channel invitations' "
                    + "OR label BEGINSWITH 'دعوات القنوات'")
        ).firstMatch
    }

    var leaveMenuItem: XCUIElement {
        buttons.matching(
            NSPredicate(format: "identifier == 'channel-leave' OR label IN {'Leave this channel', 'مغادرة هذه القناة'}")
        )
        .firstMatch
    }

    /// The Accounts sheet's "Delete account" row, scrolled into the list's rendered rows (it is the last section).
    @MainActor
    func accountDeleteButton() -> XCUIElement {
        let delete = buttons["account-delete"]
        for _ in 0..<6 where !delete.exists {
            swipeUp()
        }
        return delete
    }

    @MainActor
    func openStudioTab(named names: String...) {
        let candidates = names.flatMap { name in
            [
                tabBars.buttons[name], buttons[name].firstMatch, cells[name].firstMatch,
                cells.containing(.staticText, identifier: name).firstMatch,
            ]
        }
        for _ in 0..<20 {
            if let target = candidates.first(where: { $0.exists && $0.isHittable }) {
                target.tap()
                return
            }
            // On iOS 26+, `.tabBarMinimizeBehavior(.onScrollDown)` collapses the tab bar into a single pill
            // for the active tab after scrolling a list down. Tapping that pill expands the bar again.
            if tabBars.buttons.count == 1 {
                let collapsed = tabBars.buttons.firstMatch
                if collapsed.exists && collapsed.isHittable { collapsed.tap() }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        XCTFail("Expected visible tab or sidebar item: \(names)")
    }

    /// The upload form, through the Create tab. Where live streams are off for the account, the tab is Upload itself.
    @MainActor
    func openUpload(_ language: String) {
        let names = language == "ar" ? ["إنشاء", "رفع"] : ["Create", "Upload"]
        // While videos upload the tab has their number, and on iPad that number is part of its name.
        let counted = buttons.matching(
            NSPredicate(format: "label MATCHES %@", "(.*\\P{L})?(\(names.joined(separator: "|")))(\\P{L}.*)?")
        ).firstMatch
        let plain = names.flatMap { [tabBars.buttons[$0], buttons[$0].firstMatch] }
        for _ in 0..<20 where !plain.contains(where: \.exists) && !counted.exists {
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        if !plain.contains(where: \.exists), counted.exists { counted.tap() } else { openStudioTab(named: names[0], names[1]) }
        let card = buttons["create-upload"].firstMatch
        if card.waitForExistence(timeout: 5) { card.tap() }
    }

    /// Who can watch the uploads. A swipe stops where it likes, at times with these buttons under a bar.
    @MainActor
    func chooseUploadVisibility(_ name: String) {
        let choice = segmentedControls["upload-visibility"].buttons[name]
        SheetEnd.bringClear(choice, in: self, above: buttons["tab-create"].firstMatch)
        choice.tap()
        XCTAssertTrue(choice.wait(for: \.isSelected, toEqual: true, timeout: 5), "\(name) is not chosen")
    }
}
