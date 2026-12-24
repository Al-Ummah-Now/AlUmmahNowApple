import AUNCoreBridge
import AUNDesign
import AUNStudioWidgets
import AUNWidgetParts
import SwiftUI

/// The way to the widgets page in Studio's settings; nothing in a build without widgets.
struct WidgetUpdatesRow: View {
    @Environment(StudioWidgetUpdater.self) private var updater: StudioWidgetUpdater?
    @Environment(\.l10n) private var l10n

    var body: some View {
        if let updater {
            Section {
                NavigationLink {
                    WidgetUpdatesView(updater: updater)
                } label: {
                    LabeledContent {
                        Text(l10n(updater.frequency.key)).foregroundStyle(Fanous.textSecondary)
                    } label: {
                        Label(l10n("widget.updates.title"), systemImage: "square.grid.2x2").foregroundStyle(Fanous.textPrimary)
                    }
                    .fanousFont(.body)
                }
                .accessibilityIdentifier("accounts-widgets")
            }
        }
    }
}

/// How often the widgets get new numbers. A choice counts at once, for every widget on this device.
struct WidgetUpdatesView: View {
    @Environment(\.l10n) private var l10n
    @Bindable var updater: StudioWidgetUpdater

    var body: some View {
        List {
            Section {
                ForEach(WidgetFrequency.allCases, id: \.self) { choice in row(choice) }
            } header: {
                Text(l10n("widget.updates.heading")).fanousFont(.label).fanousSectionText()
            } footer: {
                Text(l10n(Self.systemNote)).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
            }
            .studioRows()
            Section {
                Button {
                    Task { await updater.refresh(force: true) }
                } label: {
                    HStack {
                        Label(l10n("widget.updates.now"), systemImage: "arrow.clockwise")
                        Spacer()
                        if updater.isReading { ProgressView().controlSize(.small) }
                    }
                    .fanousFont(.body)
                }
                .foregroundStyle(Fanous.link)
                .disabled(updater.isReading)
                .accessibilityIdentifier("widgets-update-now")
            } footer: {
                Text(status).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                    .accessibilityIdentifier("widgets-status")
            }
            .studioRows()
            Section {
                Text(l10n(updater.hasSeveralChannels ? Self.howToAdd : "\(Self.howToAdd).one")).fanousFont(.body).foregroundStyle(
                    Fanous.textSecondary)
            } header: {
                Text(l10n("widget.add.heading")).fanousFont(.label).fanousSectionText()
            }
            .studioRows()
        }
        .scrollContentBackground(.hidden)
        .fanousPage()
        .navigationTitle(l10n("widget.updates.title"))
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    #if os(macOS)
        private static let systemNote = "widget.updates.system.mac"
        private static let howToAdd = "widget.add.mac"
    #else
        private static let systemNote = "widget.updates.system"
        private static let howToAdd = "widget.add.ios"
    #endif

    private func row(_ choice: WidgetFrequency) -> some View {
        let selected = updater.frequency == choice
        return Button {
            updater.frequency = choice
        } label: {
            HStack(spacing: FanousScale.spacingMd) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n(choice.key)).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                    Text(l10n("\(choice.key).about")).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "checkmark").foregroundStyle(Fanous.link).opacity(selected ? 1 : 0).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("widgets-\(choice.rawValue)")
    }

    private var status: String {
        if updater.hasNoWidgets { return l10n("widget.updates.none") }
        let time = updater.lastRead.map {
            l10n("widget.updated", DisplayFormat.date($0, .dateTime.hour().minute(), l10n.language))
        }
        if updater.hasFailed { return [l10n("widget.updates.failed"), time].compactMap(\.self).joined(separator: " ") }
        return time ?? l10n("widget.updates.waiting")
    }
}
