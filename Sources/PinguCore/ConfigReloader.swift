import Foundation

/// Holds the daemon's current config and re-reads the config file when the
/// daemon gets SIGHUP.
///
/// A file that cannot be used never replaces a working config: `reload`
/// logs the error and keeps the current one. A missing file gives the
/// defaults, as it does at startup.
///
/// Forwards are not reloaded. Each forward has its own handler queue, which
/// pingud builds once at startup, so the reloaded config keeps the running
/// forwards and the reloader logs that a changed `forward` list waits for a
/// restart.
public final class ConfigReloader: @unchecked Sendable {
    private let url: URL
    private let platform: Platform
    private let log: @Sendable (String) -> Void
    private let lock = NSLock()
    private var stored: PinguConfig

    /// - Parameters:
    ///   - url: the config file.
    ///   - platform: picks the file's platform section.
    ///   - current: the config the daemon started with.
    ///   - log: where reload results and problems are reported, stderr by default.
    public init(
        url: URL,
        platform: Platform = .current,
        current: PinguConfig,
        log: @escaping @Sendable (String) -> Void = StandardError.write
    ) {
        self.url = url
        self.platform = platform
        self.stored = current
        self.log = log
    }

    /// The config the daemon is using.
    public var current: PinguConfig {
        lock.withLock { stored }
    }

    /// Re-reads the file. Returns the config to apply, or nil when the file
    /// could not be used and the current config stays.
    public func reload() -> PinguConfig? {
        lock.withLock {
            var (config, error) = PinguConfig.load(from: url, platform: platform)
            if let error {
                log("pingud: \(url.path): \(error); keeping the previous config")
                return nil
            }
            if config.forwards != stored.forwards {
                log("pingud: \(url.path): forward changes take effect after pingud restarts")
                config.forwards = stored.forwards
            }
            for warning in config.warnings {
                log("pingud: \(url.path): \(warning)")
            }
            log("pingud: reloaded \(url.path)")
            stored = config
            return config
        }
    }
}
