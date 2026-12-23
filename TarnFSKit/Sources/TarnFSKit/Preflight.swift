import Foundation
import OpenAPIRuntime

/// Asks whether there is a drive at an address, before the browser is sent there.
public enum Preflight {
    /// How long a server on the local network that cannot be reached is asked again. macOS may refuse the
    /// first request while it still asks the person for permission.
    public struct Retry: Sendable {
        public var interval: Duration
        public var limit: Duration

        public init(interval: Duration = .seconds(1), limit: Duration = .seconds(30)) {
            self.interval = interval
            self.limit = limit
        }
    }

    /// Returns when the server answers like a drive. Throws a ``TarnFSError``, or `CancellationError`.
    public static func check(
        _ server: ServerAddress,
        transport: any ClientTransport = DriveTransport.shared,
        retry: Retry = Retry()
    ) async throws {
        let api = DriveAPI(serverURL: server.url, transport: transport, middleware: nil)
        let clock = ContinuousClock()
        let deadline = clock.now + retry.limit
        while true {
            try Task.checkCancellation()
            do {
                _ = try await api.me()
                // A drive tells nobody who they are without a token.
                throw TarnFSError.unexpectedAnswer
            } catch TarnFSError.unauthenticated {
                return
            } catch TarnFSError.serverUnreachable where server.isLocal && clock.now + retry.interval < deadline {
                try await Task.sleep(for: retry.interval)
            }
        }
    }
}
