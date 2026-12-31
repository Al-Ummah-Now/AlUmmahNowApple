import AUNCoreBridge
import SwiftUI

/// The consent control and its disclosure stay together wherever an app offers opt-in.
public struct DiagnosticsConsentView: View {
    @Environment(\.l10n) private var l10n
    @Environment(AppSettings.self) private var settings
    @State private var message: String?
    private let telemetry: any TelemetryServicing
    private let identifier: String

    public init(telemetry: any TelemetryServicing, identifier: String) {
        self.telemetry = telemetry
        self.identifier = identifier
    }

    private var binding: Binding<Bool> {
        Binding(get: { settings.telemetryEnabled }) { enabled in
            let applied = telemetry.setConsent(enabled ? .full : .off)
            settings.telemetryEnabled = enabled && applied
            message = applied ? nil : l10n(enabled ? "diagnostics.enableError" : "diagnostics.purgeWarning")
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
            Toggle(isOn: binding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n("diagnostics.toggle")).fanousFont(.body)
                    Text(l10n(settings.telemetryEnabled ? "diagnostics.on" : "diagnostics.off"))
                        .fanousFont(.caption)
                        .foregroundStyle(Fanous.textSecondary)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .tint(Fanous.link)
            .accessibilityLabel(l10n("diagnostics.toggle"))
            .accessibilityIdentifier(identifier)
            Text(l10n("diagnostics.description"))
                .fanousFont(.caption)
                .foregroundStyle(Fanous.textSecondary)
                .accessibilityIdentifier("\(identifier)-description")
            if let message {
                Text(message)
                    .fanousFont(.caption)
                    .foregroundStyle(Fanous.errorText)
                    .accessibilityIdentifier("\(identifier)-warning")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("\(identifier)-section")
    }
}

/// A native menu can open this sheet on platforms where the menu shows commands only.
public struct DiagnosticsConsentSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.l10n) private var l10n
    private let telemetry: any TelemetryServicing
    private let identifier: String

    public init(telemetry: any TelemetryServicing, identifier: String) {
        self.telemetry = telemetry
        self.identifier = identifier
    }

    public var body: some View {
        #if os(macOS)
            DiagnosticsConsentView(telemetry: telemetry, identifier: identifier)
                // As in Search's filters: the empty checkbox could hardly be seen on the light page.
                .toggleStyle(.switch)
                .fixedSize(horizontal: false, vertical: true)
                .padding(FanousScale.spacingLg)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .fanousPage()
                .macSheetTitle(l10n("common.settings"))
                .macSheetDone(l10n("common.dismiss"), id: "\(identifier)-done") { dismiss() }
                .frame(width: 480)
                .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
        #else
            VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                DiagnosticsConsentView(telemetry: telemetry, identifier: identifier)
                Button(l10n("common.dismiss")) { dismiss() }
            }
            .padding(FanousScale.spacingLg)
            .frame(idealWidth: 360)
        #endif
    }
}
