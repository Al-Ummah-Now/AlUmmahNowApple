#if os(iOS) || os(macOS)
    import AUNCoreBridge
    import WidgetKit

    #if os(iOS)
        import BackgroundTasks
    #endif

    /// An app's side of its widgets, on iPhone, iPad and the Mac.
    @MainActor
    public enum WidgetSystem {
        /// The name iOS wakes the app under (`BGTaskSchedulerPermittedIdentifiers`).
        public static let wakeID = "\(Bundle.main.bundleIdentifier ?? "app").widgets"

        /// The widgets this person placed, so the app reads only what they show.
        public static func placed() async -> [WidgetInfo] {
            await withCheckedContinuation { continuation in
                WidgetCenter.shared.getCurrentConfigurations { continuation.resume(returning: (try? $0.get()) ?? []) }
            }
        }

        /// Has the system draw all of them again.
        public static func reload() { WidgetCenter.shared.reloadAllTimelines() }

        /// iOS picks the moment, at `date` or later; nil takes the request back. A Mac app is not woken: it reads while it
        /// runs.
        public static func wake(at date: Date?) {
            #if os(iOS)
                guard let date else { return BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: wakeID) }
                let request = BGAppRefreshTaskRequest(identifier: wakeID)
                request.earliestBeginDate = date
                do {
                    try BGTaskScheduler.shared.submit(request)
                } catch {
                    AUNLog.widgets.error("Asking for a background refresh failed: \(error)")
                }
            #endif
        }
    }

    extension [WidgetSize] {
        /// The same sizes as WidgetKit names them; the Lock Screen's only exist on iPhone and iPad.
        public var families: [WidgetFamily] {
            compactMap { size in
                switch size {
                case .small: .systemSmall
                case .medium: .systemMedium
                case .large: .systemLarge
                #if os(iOS)
                    case .circular: .accessoryCircular
                    case .rectangular: .accessoryRectangular
                    case .inline: .accessoryInline
                #else
                    case .circular, .rectangular, .inline: nil
                #endif
                }
            }
        }
    }
#endif
