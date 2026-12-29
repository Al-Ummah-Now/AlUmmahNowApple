import Foundation

/// One answer of the fixtures that comes seconds after the app is on the screen, as over a slow line
/// (`-AUNFixtureLate channels|features`).
enum FixtureLate: String {
    case channels, features

    func wait() async {
        guard UserDefaults.standard.string(forKey: "AUNFixtureLate") == rawValue else { return }
        try? await Task.sleep(for: .seconds(6))
    }
}
