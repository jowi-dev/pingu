/// The operating systems pingu runs on. The config file names them in its
/// per-platform sections, `"macos"` and `"linux"`.
public enum Platform: String, Sendable, CaseIterable {
    case macos
    case linux

    /// The platform this build runs on.
    public static var current: Platform {
        #if os(macOS)
            .macos
        #else
            .linux
        #endif
    }
}
