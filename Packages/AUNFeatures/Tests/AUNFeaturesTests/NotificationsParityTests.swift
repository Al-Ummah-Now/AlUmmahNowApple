import AUNCoreBridge
import AUNDesign
import Testing

@testable import AUNFeatures

struct NotificationsParityTests {
    /// Every key in `AlUmmahNow/packages/shared-types/src/notifications.ts` (`NOTIFICATION_KEYS`).
    static let allServerNotificationKeys: [String] = [
        "newVideo", "newPost", "liveStarted", "liveSoon", "premiereCancelled",
        "commentReply", "newComment", "newSubscriber", "postCommentHeld", "videoCommentHeld", "commentEditHeld",
        "uploadReady", "uploadFailed", "accountWarning",
        "reviewApproved", "reviewRejected", "reviewNeeded", "youtubeImportFinished",
        "channelInviteReceived", "channelInviteAccepted", "channelRoleChanged",
        "channelMemberRemoved", "channelMemberLeft",
        "tierRequestApproved", "tierRequestDeclined", "tierRequestReceived", "tierChanged",
        "channelMovedIn", "channelMovedOutByTeam", "channelMovedOutByTeamWithReason",
        "channelHandleChangedByTeam", "channelDesignResetByTeam", "channelMoveOffered", "channelMoveAccepted",
        "channelMoveDeclined", "channelMoveCancelled", "channelMoveStopped",
    ]

    @Test func serverKeyListMatchesNotificationKeysCount() {
        #expect(Self.allServerNotificationKeys.count == 37)
        #expect(Set(Self.allServerNotificationKeys).count == 37)
    }

    @Test func everyServerNotificationKeyIsLocalizedInEnAndAr() {
        for language in [AppLanguage.en, .ar] {
            let l10n = L10n(language)
            for key in Self.allServerNotificationKeys {
                let inboxKey = "notifications.item.\(key)"
                let pushKey = "notification.\(key)"
                let inboxValue = l10n(inboxKey)
                let pushValue = l10n(pushKey)
                #expect(!inboxValue.hasPrefix("⟦") && inboxValue != inboxKey, "Missing \(inboxKey) in \(language.rawValue)")
                #expect(!pushValue.hasPrefix("⟦") && pushValue != pushKey, "Missing \(pushKey) in \(language.rawValue)")
            }
        }
    }

    #if os(iOS) || os(macOS)
        @MainActor
        @Test func quietHoursPickersForbidEqualStartAndEnd() {
            #expect(!NotificationsSheetView.availableStartMinutes(excluding: 360).contains(360))
            #expect(!NotificationsSheetView.availableEndMinutes(excluding: 1320).contains(1320))
            #expect(NotificationsSheetView.availableStartMinutes(excluding: 360).count == 47)
            #expect(NotificationsSheetView.availableEndMinutes(excluding: 1320).count == 47)
        }

        @MainActor
        @Test func quietHoursPickersKeepAnOffGridStoredMinute() {
            let starts = NotificationsSheetView.availableStartMinutes(excluding: 360, current: 1325)
            #expect(starts.contains(1325))
            #expect(starts.count == 48)
            #expect(starts == starts.sorted())
            let ends = NotificationsSheetView.availableEndMinutes(excluding: 1325, current: 415)
            #expect(ends.contains(415))
            #expect(!ends.contains(1325))
        }
    #endif
}
