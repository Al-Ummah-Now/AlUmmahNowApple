import AUNCoreBridge
import AUNDesign
import SwiftUI

/// What this person is told about, in the app and by email. A switch moves only once the server has taken it.
@MainActor @Observable
final class AlertsModel {
    let chosen = Fetched<AdminAlerts>()
    let action: ServerAction
    private let service: any AdminAlertServicing

    init(service: any AdminAlertServicing, action: ServerAction, onFailure: @escaping (AdminFailure) -> Void) {
        self.service = service
        self.action = action
        chosen.onFailure = onFailure
    }

    func load(reviewsOnly: Bool) async {
        await chosen.load { [service] in try await service.alerts(reviewsOnly: reviewsOnly) }
    }

    func set(_ alert: AdminAlert, isOn: Bool, _ language: AppLanguage) async {
        let done: Void? = await action.run(alert.id) { [service] in try await service.set(alert, isOn: isOn, language) }
        if done != nil { await load(reviewsOnly: false) }
    }

    func set(_ alert: AdminPushAlert, isOn: Bool, reviewsOnly: Bool) async {
        let done: Void? = await action.run(alert.id) { [service] in
            try await service.set(alert, isOn: isOn, reviewsOnly: reviewsOnly)
        }
        if done != nil { await load(reviewsOnly: reviewsOnly) }
    }
}

/// What this person gets told about, in the app and by email.
struct AlertsPage: View {
    @Environment(\.l10n) private var l10n
    @Environment(AdminPush.self) private var push
    let model: BoardModel

    private var alerts: AlertsModel { model.alerts }
    private var reviewsOnly: Bool { !model.access.isModerator }

    var body: some View {
        BoardPage {
            DeviceAlertsCard(push: push, action: alerts.action)
            FetchedContent(source: alerts.chosen, retry: { await alerts.load(reviewsOnly: reviewsOnly) }) { chosen in
                let emails = chosen.emails
                apps(chosen.pushes)
                card("email", "envelope", AdminAlert.allCases.filter { $0.isHourly && emails[$0] != nil }, emails)
                card("costs", "creditcard", AdminAlert.allCases.filter { !$0.isHourly && emails[$0] != nil }, emails)
            }
        }
        .task {
            alerts.action.forgetRefusal()
            await push.look()
            await alerts.load(reviewsOnly: reviewsOnly)
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("page-alerts")
    }

    /// What the app's alerts are about: the same on every device of this person.
    @ViewBuilder private func apps(_ pushes: [AdminPushAlert: Bool]) -> some View {
        if !pushes.isEmpty {
            BoardCard(title: l10n("admin.alerts.app"), icon: "bell.badge") {
                Text(l10n("admin.alerts.app.about")).fanousFont(.label).foregroundStyle(Fanous.textSecondary)
                ForEach(AdminPushAlert.allCases.filter { pushes[$0] != nil }) { alert in
                    BoardDivider()
                    AlertSwitch(id: alert.id, title: l10n("admin.alert.push.\(alert.rawValue)"), action: alerts.action) {
                        pushes[alert] ?? false
                    } set: { isOn in
                        await alerts.set(alert, isOn: isOn, reviewsOnly: reviewsOnly)
                    }
                }
            }
        }
    }

    @ViewBuilder private func card(
        _ name: String, _ icon: String, _ shown: [AdminAlert], _ emails: [AdminAlert: Bool]
    ) -> some View {
        if !shown.isEmpty {
            BoardCard(title: l10n("admin.alerts.\(name)"), icon: icon) {
                Text(l10n("admin.alerts.\(name).about")).fanousFont(.label).foregroundStyle(Fanous.textSecondary)
                ForEach(shown) { alert in
                    BoardDivider()
                    AlertSwitch(id: alert.id, title: l10n("admin.alert.\(alert.rawValue)"), action: alerts.action) {
                        emails[alert] ?? false
                    } set: { isOn in
                        await alerts.set(alert, isOn: isOn, l10n.language)
                    }
                }
            }
        }
    }
}

/// Whether this device takes the app's alerts at all.
private struct DeviceAlertsCard: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.openURL) private var openURL
    let push: AdminPush
    let action: ServerAction

    var body: some View {
        BoardCard(title: l10n("admin.alerts.device"), icon: "iphone.radiowaves.left.and.right") {
            Text(l10n("admin.alerts.device.about")).fanousFont(.label).foregroundStyle(Fanous.textSecondary)
            BoardDivider()
            if push.isBlocked {
                Text(l10n("admin.alerts.device.blocked")).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(l10n("admin.alerts.device.open")) { if let url = AdminPush.systemSettings { openURL(url) } }
                    .buttonStyle(FanousButtonStyle(.secondary)).accessibilityIdentifier("alerts-system-settings")
            } else {
                AlertSwitch(id: "device", title: l10n("admin.alerts.device.switch"), action: action) {
                    push.isOn
                } set: { isOn in
                    _ = await action.run("device") { try await push.turn(isOn) }
                    await push.look()
                }
            }
        }
    }
}

private struct AlertSwitch: View {
    let id: String
    let title: String
    let action: ServerAction
    let isOn: () -> Bool
    let set: (Bool) async -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
            Toggle(isOn: Binding(get: isOn) { wanted in Task { await set(wanted) } }) {
                HStack {
                    Text(title).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    if action.sending == id { ProgressView().controlSize(.small).tint(Fanous.accent) }
                }
            }
            .tint(Fanous.link).frame(minHeight: 44).disabled(action.sending != nil)
            .accessibilityIdentifier("alert-\(id)")
            RefusalLine(id: id, action: action)
        }
    }
}
