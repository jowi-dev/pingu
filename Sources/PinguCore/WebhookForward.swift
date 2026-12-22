import Foundation

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Forwards each event to a webhook as an HTTP POST whose body is the event
/// JSON, sent with `Content-Type: application/json`.
///
/// The handler waits for the response before it takes the next event, so a
/// forward sends one request at a time. A request fails when it takes longer
/// than `timeout`, cannot connect, or gets a status outside 200-299.
/// Failures are logged and dropped, never retried. Log lines name the full
/// URL and the reason, never the event's content.
public struct WebhookForwardHandler: OutputHandler {
    public let url: URL
    private let timeout: Duration
    private let session: URLSession
    private let log: @Sendable (String) -> Void

    /// - Parameters:
    ///   - url: the http or https URL to POST to.
    ///   - timeout: how long a request may take before it fails.
    ///   - log: where failures are reported, stderr by default.
    public init(
        url: URL,
        timeout: Duration = Forward.defaultTimeout,
        log: @escaping @Sendable (String) -> Void = StandardError.write
    ) {
        self.url = url
        self.timeout = timeout
        self.log = log
        let seconds = Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18
        let configuration = URLSessionConfiguration.ephemeral
        // The request timeout limits idle time between packets, and the
        // resource timeout limits the whole request, so set both.
        configuration.timeoutIntervalForRequest = seconds
        configuration.timeoutIntervalForResource = seconds
        self.session = URLSession(configuration: configuration)
    }

    public func handle(_ event: Event) async {
        let name = "pingud: forward webhook \(url.absoluteString)"
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        do {
            request.httpBody = try event.encodedLine()
            let (_, response) = try await session.data(for: request)
            guard let status = (response as? HTTPURLResponse)?.statusCode else {
                log("\(name) failed: response is not HTTP")
                return
            }
            if !(200..<300).contains(status) {
                log("\(name) failed: HTTP status \(status)")
            }
        } catch let error as URLError where error.code == .timedOut {
            log("\(name) failed: timed out after \(timeout)")
        } catch let error as URLError {
            log("\(name) failed: \(error.localizedDescription)")
        } catch {
            log("\(name) failed: \(error)")
        }
    }
}
