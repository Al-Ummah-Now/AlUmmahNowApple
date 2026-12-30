import AUNCoreBridge

/// The text for something that keeps a creator from going live, in the website's words. Capacity and budgets of the site
/// are never named.
enum LiveProblem {
    static func key(_ error: any Error) -> String {
        switch error as? CoreError {
        case .refused(let refusal): key(refusal)
        case .http(status: 502): "studio.live.error.service"
        case .http(status: 503), .featureOff, .http(status: 402): "studio.live.error.unavailable"
        default: StudioFailure.message(error)?.key ?? "studio.live.error.unavailable"
        }
    }

    private static func key(_ refusal: Refusal) -> String {
        switch refusal.code {
        case Refusal.liveHoursUsed: "studio.live.error.hoursUsed"
        case Refusal.liveConcurrentLimit: "studio.live.error.concurrent"
        case Refusal.liveStreamRemoved: "studio.live.error.removed"
        case Refusal.liveNotInTier: "studio.live.error.unavailable"
        case Refusal.accountPendingDeletion: "studio.live.error.pendingDeletion"
        default: StudioFailure.refusalMessage(refusal) ?? "studio.live.error.unavailable"
        }
    }

    static func key(_ failure: LiveFailure) -> String {
        switch failure {
        case .notFromThisDevice: "studio.live.error.notFromThisDevice"
        case .refused(let error): key(error)
        case .keyRefused, .rejected, .encoder: "studio.live.error.stopped"
        case .endNotConfirmed: "studio.live.error.end"
        case .source(.cameraDenied): "studio.live.error.camera"
        case .source(.microphoneDenied): "studio.live.error.microphone"
        case .source(.noCamera): "studio.live.error.noCamera"
        case .source(.system): "studio.live.error.cameraFailed"
        }
    }

    /// What is known before anything is asked: the account is being deleted, or this month's hours are used. The hours
    /// are the channel owner's, so they say nothing about another person's channel.
    static func standing(_ creator: CreatorAccess?, channel: StudioChannel?) -> String? {
        guard let creator else { return nil }
        if creator.pendingDeletion || creator.liveRefusal == .pendingDeletion { return "studio.live.error.pendingDeletion" }
        return creator.liveRefusal == .hoursUsed && channel?.role == .owner ? "studio.live.error.hoursUsed" : nil
    }

    /// Why the server did not take a chat message.
    static func chat(_ error: any Error) -> String {
        switch (error as? CoreError)?.refusal?.code {
        case Refusal.liveChatTooLong: "viewer.refusal.tooLong"
        case Refusal.liveChatLink: "viewer.chat.refusal.link"
        case Refusal.liveChatBlockedWord: "viewer.chat.refusal.blockedWord"
        case Refusal.liveChatDuplicate: "viewer.chat.refusal.duplicate"
        case Refusal.rateLimited: "viewer.chat.refusal.tooFast"
        default: "studio.live.chat.error"
        }
    }
}
