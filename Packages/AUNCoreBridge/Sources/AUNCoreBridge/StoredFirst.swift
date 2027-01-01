import Observation

/// An observed value that is stored before its observers are told. `@Observable` tells them first. SwiftUI can draw the
/// screen again at that very moment, when an earlier change still waits to be drawn: it reads the old value, and nothing
/// tells it of the new one. The Admin app then stayed on its loading screen for good. For state a whole screen hangs on.
@MainActor
public final class StoredFirst<Value: Equatable>: Observable {
    private let registrar = ObservationRegistrar()
    private var stored: Value

    public init(_ value: Value) { stored = value }

    public var value: Value {
        get {
            registrar.access(self, keyPath: \.value)
            return stored
        }
        set {
            guard newValue != stored else { return }
            stored = newValue
            registrar.withMutation(of: self, keyPath: \.value) {}
        }
    }
}
