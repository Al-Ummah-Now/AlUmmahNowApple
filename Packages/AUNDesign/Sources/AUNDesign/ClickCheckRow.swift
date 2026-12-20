import Combine
import SwiftUI

extension View {
    /// Mac UI tests (`-AUNClickCheck YES`, Debug builds only): a row of small controls at the scroll view's trailing
    /// edge, above the page, and where AppKit draws each. The tests click each by its screen position and read which
    /// control took the click. Without the switch, and in every Release build, the page is unchanged.
    public func clickCheckRow() -> some View {
        #if os(macOS) && DEBUG
            modifier(ClickCheckModifier())
        #else
            self
        #endif
    }
}

#if os(macOS) && DEBUG
    import AppKit

    @MainActor @Observable final class ClickCheckLog {
        static let shared = ClickCheckLog()
        static var isOn: Bool { UserDefaults.standard.bool(forKey: "AUNClickCheck") }
        private(set) var count = 0
        private(set) var last = "none"
        @ObservationIgnored var frames: [String: () -> CGRect] = [:]

        func hit(_ name: String) {
            count += 1
            last = name
        }

        /// `count=<n> last=<name> <name>=<x>,<y>,<width>,<height> …`, in window points from the bottom left.
        var text: String {
            let drawn = frames.keys.sorted().map { key in
                let frame = frames[key]?() ?? .zero
                return "\(key)=\(frame.minX),\(frame.minY),\(frame.width),\(frame.height)"
            }
            return (["count=\(count)", "last=\(last)"] + drawn).joined(separator: " ")
        }
    }

    /// Where AppKit puts the control, which is where it is drawn; it never takes a click itself.
    private struct DrawnFrame: NSViewRepresentable {
        let name: String

        final class Marker: NSView {
            override func hitTest(_ point: NSPoint) -> NSView? { nil }
        }

        func makeNSView(context: Context) -> Marker {
            let view = Marker()
            ClickCheckLog.shared.frames[name] = { [weak view] in view.map { $0.convert($0.bounds, to: nil) } ?? .zero }
            return view
        }

        func updateNSView(_ view: Marker, context: Context) {}
    }

    private struct ClickCheckModifier: ViewModifier {
        func body(content: Content) -> some View {
            if ClickCheckLog.isOn {
                VStack(spacing: 0) {
                    ClickCheckStrip().padding(.top, 260)
                    content
                    Color.clear.frame(height: 900)
                }
            } else {
                content
            }
        }
    }

    private struct ClickCheckStrip: View {
        @State private var checked = false
        @State private var report = ""
        private let tick = Timer.publish(every: 0.25, on: .main, in: .common).autoconnect()

        var body: some View {
            HStack(spacing: 0) {
                TextField("", text: .constant(report)).font(.system(size: 6)).frame(width: 160, height: 12)
                    .accessibilityIdentifier("click-check-report")
                Spacer(minLength: 0)
                ForEach(0..<10, id: \.self) { index in
                    Button {
                        ClickCheckLog.shared.hit("cell\(index)")
                    } label: {
                        Rectangle().fill(index.isMultiple(of: 2) ? Color.red : Color.green).frame(width: 12, height: 20)
                    }
                    .buttonStyle(.plain)
                    .background(DrawnFrame(name: "cell\(index)"))
                    .accessibilityIdentifier("click-check-cell\(index)")
                }
                Button {
                    ClickCheckLog.shared.hit("icon")
                } label: {
                    Image(systemName: "trash").frame(width: 16, height: 20).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .background(DrawnFrame(name: "icon"))
                .accessibilityIdentifier("click-check-icon")
                Toggle(
                    isOn: Binding(
                        get: { checked },
                        set: {
                            checked = $0
                            ClickCheckLog.shared.hit("check")
                        })
                ) { EmptyView() }
                .toggleStyle(.checkbox).labelsHidden()
                .background(DrawnFrame(name: "check"))
                .accessibilityIdentifier("click-check-check")
            }
            .padding(.horizontal, 4)
            .onReceive(tick) { _ in report = ClickCheckLog.shared.text }
        }
    }
#endif
