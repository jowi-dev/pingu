#if canImport(AppKit)
    import AppKit
    import PinguCore

    /// Plays the system sound `SoundChoice` picks for each event kind.
    @MainActor
    public final class SoundPlayer {
        private let config: PinguConfig
        /// The playing sound. NSSound stops when it is released, so the player keeps it.
        private var current: NSSound?

        public init(config: PinguConfig) {
            self.config = config
        }

        public func play(for kind: EventKind) {
            guard let name = SoundChoice.name(for: kind, config: config) else { return }
            guard let sound = NSSound(named: NSSound.Name(name)) else {
                StandardError.write("pingud: no system sound named \(name)")
                return
            }
            current?.stop()
            sound.volume = Float(config.soundVolume)
            sound.play()
            current = sound
        }
    }
#endif
