import AUNAdminWidgets
import AUNCoreBridge
import AUNDesign
import AUNStudio
import AUNWidgetParts
import SwiftUI

/// The account, the alerts, the checks, the widgets and how the app looks.
struct SettingsPage: View {
    @Environment(\.l10n) private var l10n
    @Environment(AppSettings.self) private var settings
    let model: BoardModel
    let session: AdminSession
    @State private var signsOut = false

    var body: some View {
        @Bindable var settings = settings
        BoardPage {
            BoardCard(title: l10n("admin.account"), icon: "person.crop.circle") {
                if let name = session.profile?.displayName ?? session.account?.label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).fanousFont(.title).foregroundStyle(Fanous.textPrimary)
                        Text(l10n(model.access.roleKey)).fanousFont(.label).foregroundStyle(Fanous.textSecondary)
                    }
                    .accessibilityElement(children: .combine)
                    BoardDivider()
                }
                if session.canAddPasskey {
                    BoardRow(
                        icon: "person.badge.key", title: l10n("passkey.add"), action: { Task { await session.addPasskey() } }
                    )
                    .disabled(session.isAddingPasskey)
                    .accessibilityIdentifier("account-add-passkey")
                    BoardDivider()
                }
                BoardRow(
                    icon: "rectangle.portrait.and.arrow.right", title: l10n("admin.signOut"), isAlert: true,
                    action: { signsOut = true }
                )
                .accessibilityIdentifier("sign-out")
            }
            BoardCard(title: l10n("admin.section.settings"), icon: "gearshape") {
                BoardRow(
                    icon: "bell", title: l10n("admin.alerts.title"), detail: l10n("admin.alerts.about"),
                    action: { model.show(.alerts) }
                )
                .accessibilityIdentifier("settings-alerts")
                BoardDivider()
                BoardRow(
                    icon: "checklist", title: l10n("admin.checks.title"), detail: checksSummary, action: { model.show(.checks) }
                )
                .accessibilityIdentifier("settings-checks")
                BoardDivider()
                BoardRow(
                    icon: "square.grid.2x2", title: l10n("widget.updates.title"),
                    detail: l10n("admin.widgets.summary", l10n(model.frequency.key)),
                    action: { model.show(.widgets) }
                )
                .accessibilityIdentifier("settings-widgets")
            }
            BoardCard(title: l10n("admin.settings.look"), icon: "paintbrush") {
                HStack {
                    Text(l10n("common.language")).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                    Spacer()
                    Picker(l10n("common.language"), selection: $settings.languageChoice) {
                        ForEach(LanguageChoice.allCases, id: \.self) { choice in
                            Text(choice.title(device: settings.deviceLanguage, l10n)).tag(choice)
                        }
                    }
                    .labelsHidden().pickerStyle(.menu).fixedSize()
                    .accessibilityIdentifier("settings-language")
                }
                Picker(l10n("common.theme"), selection: $settings.theme) {
                    Text(l10n("theme.light")).tag(AppTheme.light)
                    Text(l10n("theme.dark")).tag(AppTheme.dark)
                }
                .labelsHidden().pickerStyle(.segmented)
                .accessibilityIdentifier("settings-theme")
            }
            BoardCard(title: l10n("admin.settings.diagnostics"), icon: "stethoscope") {
                DiagnosticsConsentView(telemetry: session.services.telemetry, identifier: "admin-diagnostics")
            }
        }
        .sheet(isPresented: $signsOut) {
            BoardConfirm(
                title: l10n("admin.signOut.title"), message: l10n("admin.signOut.message"), actionTitle: l10n("admin.signOut")
            ) { Task { await session.signOut() } }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("page-settings")
    }

    /// Without the state of each until that has been read.
    private var checksSummary: String {
        DisplayFormat.meta(
            AdminCheck.Kind.allCases.map { kind in
                let name = l10n("admin.checks.\(kind.rawValue)")
                return model.decisions.state(kind).map {
                    l10n("admin.checks.summary", name, l10n("admin.checks.state.\($0.rawValue)"))
                } ?? name
            }, l10n.language)
    }
}

/// A question before something happens, hidden with the rest of the app while the screen is recorded.
struct BoardConfirm: View {
    @Environment(CaptureMonitor.self) private var capture
    let title: String
    let message: String
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        ConfirmSheet(title: title, message: message, actionTitle: actionTitle, action: action).adminPrivacy(capture)
    }
}

/// One of several choices, with what it means.
struct ChoiceRow: View {
    let title: String
    let about: String?
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: FanousScale.spacingMd) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected ? AnyShapeStyle(Fanous.accent) : AnyShapeStyle(Fanous.textMuted))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                    if let about {
                        Text(about).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The site's three automatic checks: what each does and whether it is on. Admins change them, others read them.
struct ChecksPage: View {
    @Environment(\.l10n) private var l10n
    let model: BoardModel
    @State private var asked: Change?

    private struct Change: Identifiable {
        let check: AdminCheck.Kind
        let state: AdminCheck.State
        var id: String { "\(check.rawValue)-\(state.rawValue)" }
    }

    private var decisions: DecisionsModel { model.decisions }

    var body: some View {
        BoardPage {
            if !model.access.isAdmin {
                Label(l10n("admin.checks.readOnly"), systemImage: "lock").fanousFont(.label).foregroundStyle(Fanous.textSecondary)
            }
            FetchedContent(source: decisions.checks, retry: decisions.loadChecks) { checks in
                ForEach(checks) { check in card(check) }
            }
        }
        .task {
            decisions.action.forgetRefusal()
            await decisions.loadChecks()
        }
        .sheet(item: $asked) { change in
            let state = l10n("admin.checks.state.\(change.state.rawValue)")
            BoardConfirm(
                title: l10n("admin.checks.change", l10n("admin.checks.\(change.check.rawValue)"), state),
                message: l10n("admin.checks.\(change.check.rawValue).\(change.state.rawValue)"),
                actionTitle: l10n("admin.checks.apply")
            ) { Task { await decisions.set(change.check, change.state, l10n) } }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("page-checks")
    }

    private func card(_ check: AdminCheck) -> some View {
        let name = check.kind.rawValue
        return BoardCard(
            title: l10n("admin.checks.\(name)"), icon: icon(check.kind),
            note: l10n("admin.checks.state.\(check.state.rawValue)")
        ) {
            Text(l10n("admin.checks.\(name).about")).fanousFont(.label).foregroundStyle(Fanous.textSecondary)
            if !check.isAllowedHere {
                Text(l10n("admin.checks.notHere")).fanousFont(.label).foregroundStyle(Fanous.textSecondary)
            }
            RefusalLine(id: name, action: decisions.action)
            ForEach(check.states, id: \.self) { state in
                BoardDivider()
                ChoiceRow(
                    title: l10n("admin.checks.state.\(state.rawValue)"), about: l10n("admin.checks.\(name).\(state.rawValue)"),
                    selected: check.state == state
                ) {
                    if check.state != state { asked = Change(check: check.kind, state: state) }
                }
                .disabled(!model.access.isAdmin || !check.isAllowedHere || decisions.action.sending != nil)
                .accessibilityIdentifier("check-\(name)-\(state.rawValue)")
            }
        }
    }

    private func icon(_ kind: AdminCheck.Kind) -> String {
        AdminDecision.Kind.allCases.first { $0.check == kind }?.icon ?? "checklist"
    }
}

/// What this person gets told about, on this device and by email.
struct AlertsPage: View {
    @Environment(\.l10n) private var l10n
    let model: BoardModel

    var body: some View {
        BoardPage {
            group("device")
            group("email")
            if model.access.figures.contains(.costs) { group("costs") }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("page-alerts")
    }

    @ViewBuilder private func group(_ name: String) -> some View {
        let alerts = model.access.alerts.filter { $0.group == name }
        if !alerts.isEmpty {
            BoardCard(title: l10n("admin.alerts.\(name)"), icon: Self.icons[name]) {
                Text(l10n("admin.alerts.\(name).about")).fanousFont(.label).foregroundStyle(Fanous.textSecondary)
                ForEach(alerts) { alert in
                    BoardDivider()
                    Toggle(isOn: binding(alert)) {
                        Text(l10n("admin.alert.\(alert.rawValue)")).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                    }
                    .tint(Fanous.link).frame(minHeight: 44)
                    .accessibilityIdentifier("alert-\(alert.rawValue)")
                }
            }
        }
    }

    private static let icons = ["device": "iphone.radiowaves.left.and.right", "email": "envelope", "costs": "creditcard"]

    private func binding(_ alert: AdminAlert) -> Binding<Bool> {
        Binding(get: { model.alerts.contains(alert) }) { isOn in
            if isOn { model.alerts.insert(alert) } else { model.alerts.remove(alert) }
        }
    }
}

/// How often the widgets get new numbers, what the system allows, and how to add one.
struct WidgetsPage: View {
    @Environment(\.l10n) private var l10n
    @Bindable var model: BoardModel

    var body: some View {
        BoardPage {
            BoardCard(title: l10n("widget.updates.heading"), icon: "arrow.clockwise") {
                ForEach(WidgetFrequency.allCases, id: \.self) { choice in
                    if choice != WidgetFrequency.allCases.first { BoardDivider() }
                    ChoiceRow(
                        title: l10n(choice == .whenOpen ? "admin.widgets.whenOpen" : choice.key),
                        about: l10n("admin.widgets.\(choice.rawValue).about"), selected: model.frequency == choice
                    ) { model.frequency = choice }
                    .accessibilityIdentifier("widgets-\(choice.rawValue)")
                }
            }
            BoardCard(title: l10n("admin.widgets.honest"), icon: "info.circle") {
                Text(l10n(Self.systemNote)).fanousFont(.label).foregroundStyle(Fanous.textSecondary)
                Text(l10n("admin.widgets.private")).fanousFont(.label).foregroundStyle(Fanous.textSecondary)
            }
            BoardCard(title: l10n("widget.add.heading"), icon: "plus.square.on.square") {
                Text(l10n(Self.howToAdd)).fanousFont(.label).foregroundStyle(Fanous.textSecondary)
            }
            BoardCard(title: l10n("admin.widgets.which"), icon: "square.grid.2x2") {
                DividedRows(items: AdminWidgetKind.allCases) { kind in
                    BoardRow(icon: kind.icon, title: l10n(kind.titleKey), detail: l10n("\(kind.titleKey).about"))
                }
            }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("page-widgets")
    }

    #if os(macOS)
        private static let systemNote = "admin.widgets.system.mac"
        private static let howToAdd = "admin.widgets.add.mac"
    #else
        private static let systemNote = "admin.widgets.system"
        private static let howToAdd = "admin.widgets.add"
    #endif
}
