import AUNCoreBridge

extension StudioSession {
    /// Which screen the window shows.
    public internal(set) var phase: Phase {
        get { phaseState.value }
        set { phaseState.value = newValue }
    }
}
