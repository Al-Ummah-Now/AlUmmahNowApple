import AUNAccount
import AUNCoreBridge
import Foundation
import Observation

/// A control the server can switch off (`feature_off`): it disappears and nothing is said.
public enum ViewerControl: Hashable, Sendable { case like, subscribe, bell, save, report, history }

/// The signed-in viewer's actions on any screen: the services, the sign-in a guest is asked for first, and the one
/// notice that says why the server refused (an L10n key; never "something went wrong" when the server gave a code).
@MainActor @Observable
public final class ViewerActions {
    public let engagement: any EngagementServicing
    public let library: any LibraryServicing
    /// The L10n key of the last refusal, until dismissed.
    public var notice: String?
    public private(set) var hidden: Set<ViewerControl> = []
    @ObservationIgnored private let signedIn: @MainActor () -> Bool
    @ObservationIgnored private let signIn: @MainActor () async -> Void
    @ObservationIgnored private let sessionEnded: @MainActor () async -> Void

    public init(
        engagement: any EngagementServicing, library: any LibraryServicing, isSignedIn: @escaping @MainActor () -> Bool,
        signIn: @escaping @MainActor () async -> Void, sessionEnded: @escaping @MainActor () async -> Void = {}
    ) {
        self.engagement = engagement
        self.library = library
        self.signedIn = isSignedIn
        self.signIn = signIn
        self.sessionEnded = sessionEnded
    }

    /// The app's viewer session: a guest's like, subscribe, save or report opens the same Auth sign-in as the header.
    public convenience init(core: CoreBridge, session: ViewerSession) {
        self.init(
            engagement: core.engagement, library: core.library, isSignedIn: { session.isSignedIn },
            signIn: { await session.signIn() }, sessionEnded: { await session.sessionEnded() })
    }

    public var isSignedIn: Bool { signedIn() }

    public func isHidden(_ control: ViewerControl) -> Bool { hidden.contains(control) }

    /// True when the viewer is signed in, asking a guest to sign in first; false when they cancelled.
    public func ensureSignedIn() async -> Bool {
        if signedIn() { return true }
        await signIn()
        return signedIn()
    }

    /// Hides the control the server switched off, ends a session it refused, or says why the action failed.
    public func failed(_ error: any Error, _ control: ViewerControl) async {
        let core = error as? CoreError
        if core?.hidesEntryPoint == true {
            hidden.insert(control)
            return
        }
        switch core {
        case .signInRequired?:
            await sessionEnded()
        case .cancelled?:
            break
        default:
            notice = Self.notice(for: error)
        }
    }

    /// Optional reads have no notice, but can disable a control or invalidate its session.
    func failedRead(_ error: any Error, _ control: ViewerControl) async {
        guard let core = error as? CoreError, core.hidesEntryPoint || core == .signInRequired else { return }
        await failed(core, control)
    }

    /// The L10n key that explains a refusal.
    public nonisolated static func notice(for error: any Error) -> String {
        switch error as? CoreError {
        case .offline?: return "viewer.refusal.offline"
        case .refused(let refusal)?:
            switch refusal.code {
            case Refusal.banned: return "viewer.refusal.banned"
            case Refusal.accountPendingDeletion: return "viewer.refusal.pendingDeletion"
            case Refusal.rateLimited: return "viewer.refusal.rateLimited"
            case Refusal.watchLaterFull: return "viewer.refusal.watchLaterFull"
            case Refusal.playlistFull: return "viewer.refusal.playlistFull"
            case Refusal.notSubscribed: return "viewer.refusal.notSubscribed"
            case Refusal.alreadyReported: return "viewer.report.already"
            default: return "viewer.refusal.failed"
            }
        default: return "viewer.refusal.failed"
        }
    }
}
