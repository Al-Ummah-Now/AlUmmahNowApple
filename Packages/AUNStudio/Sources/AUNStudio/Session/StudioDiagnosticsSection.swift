import AUNCoreBridge
import AUNDesign
import SwiftUI

struct StudioDiagnosticsSection: View {
    let telemetry: any TelemetryServicing

    var body: some View {
        Section {
            DiagnosticsConsentView(telemetry: telemetry, identifier: "accounts-diagnostics")
                .padding(.vertical, 2)
        }
    }
}
