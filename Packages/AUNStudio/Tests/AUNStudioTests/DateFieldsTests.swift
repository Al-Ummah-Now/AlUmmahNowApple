#if os(macOS)
    import AUNCoreBridge
    import AUNDesign
    import AppKit
    import SwiftUI
    import Testing

    @testable import AUNStudio

    /// The date fields of the Mac's sheets, without the window's language around them: a sheet does not pass it on.
    @MainActor
    struct DateFieldsTests {
        private func pickers(in view: NSView) -> [NSDatePicker] {
            if let picker = view as? NSDatePicker { return [picker] }
            return view.subviews.flatMap { pickers(in: $0) }
        }

        /// The date fields as AppKit shows them, in a window that never comes on screen.
        private func fields(of view: some View, _ language: AppLanguage) async throws -> [NSDatePicker] {
            let host = NSHostingView(
                rootView: view.environment(\.l10n, L10n(language)).environment(\.locale, Locale(identifier: "en_US"))
                    .environment(\.calendar, Calendar(identifier: .islamicUmmAlQura)))
            host.frame = NSRect(x: 0, y: 0, width: 600, height: 500)
            let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            for _ in 0..<200 where pickers(in: host).isEmpty {
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(25))
            }
            return pickers(in: host)
        }

        private func check(_ view: some View, count: Int = 1) async throws {
            for language in [AppLanguage.ar, .en] {
                let fields = try await fields(of: view, language)
                #expect(fields.count == count)
                for field in fields {
                    #expect(field.locale?.language.languageCode?.identifier == language.rawValue)
                    #expect(field.locale?.numberingSystem.identifier == (language == .ar ? "arab" : "latn"))
                    #expect(field.calendar?.identifier == .gregorian)
                }
            }
        }

        @Test func schedulingSeveralVideos() async throws {
            try await check(
                BulkScheduleView(model: ContentModel(channelID: "fixture-channel", services: .fixtures(signedIn: true))))
        }

        @Test func aNewPublishTime() async throws {
            let services = StudioServices.fixtures(signedIn: true)
            let queue = UploadQueue(
                studio: services.studio, transfer: ScriptedTransfer(), store: SlowUploads.store(),
                defaults: SlowUploads.defaults())
            try await check(PublishTimeView(job: SlowUploads.job(try SlowUploads.file(bytes: 10)), queue: queue))
        }

        @Test func theDaysOfTheAnalytics() async throws {
            let period = AnalyticsPeriod(preset: nil, from: Date(timeIntervalSinceNow: -86_400 * 7), to: Date())
            try await check(AnalyticsPeriodPicker(period: .constant(period)), count: 2)
        }
    }
#endif
