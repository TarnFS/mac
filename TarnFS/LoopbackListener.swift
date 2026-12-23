import Foundation
import Network
import TarnFSKit

/// Where the browser comes back to after the approve page.
protocol SignInListener: Sendable {
    var port: UInt16 { get }
    /// Waits for the browser to answer `request` and returns the code. Call once; it closes the listener
    /// however it ends. Throws a ``SignInListenerError``, or `CancellationError`.
    func code(for request: SignInRequest) async throws -> String
    func close() async
}

enum SignInListenerError: Error, Equatable {
    case unavailable
    case denied
    /// The code was approved by another server than the one signed in to.
    case otherIssuer
    /// The server does not say who it is, so its code cannot be trusted.
    case noIssuer
    case timedOut
}

/// A tiny HTTP server on `127.0.0.1`, on a port the system chooses, that lives for one sign-in.
final class LoopbackListener: SignInListener {
    static let maxRequestHead = 16 * 1024
    /// The oldest connection is dropped for one more, so the browser is never kept out.
    static let maxConnections = 32

    private enum Event: Sendable {
        case connection(NWConnection)
        case served(NWConnection)
        case outcome(Result<String, SignInListenerError>)
    }

    let port: UInt16
    private let listener: NWListener
    private let queue: DispatchQueue
    private let events: AsyncStream<Event>
    private let found: AsyncStream<Event>.Continuation
    /// Ends once the port is free again.
    private let closed: Task<Void, Never>
    private let waitLimit: Duration
    private let readLimit: Duration

    private init(
        port: UInt16, listener: NWListener, queue: DispatchQueue, events: AsyncStream<Event>,
        found: AsyncStream<Event>.Continuation, closed: Task<Void, Never>, waitLimit: Duration, readLimit: Duration
    ) {
        self.port = port
        self.listener = listener
        self.queue = queue
        self.events = events
        self.found = found
        self.closed = closed
        self.waitLimit = waitLimit
        self.readLimit = readLimit
    }

    /// - Parameters:
    ///   - waitLimit: How long to wait for the browser.
    ///   - readLimit: How long one connection may take.
    static func start(
        waitLimit: Duration = .seconds(300), readLimit: Duration = .seconds(5)
    ) async throws -> LoopbackListener {
        let parameters = NWParameters.tcp
        // Loopback only: nothing else on the network may reach the listener.
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        guard let listener = try? NWListener(using: parameters) else { throw SignInListenerError.unavailable }

        let queue = DispatchQueue(label: "com.tarnfs.mac.sign-in")
        let (events, found) = AsyncStream.makeStream(of: Event.self)
        let (readiness, ready) = AsyncStream.makeStream(of: Bool.self)
        let (closing, close) = AsyncStream.makeStream(of: Void.self)
        let closed = Task { for await _ in closing {} }
        listener.newConnectionHandler = { found.yield(.connection($0)) }
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready:
                ready.yield(true)
            case .waiting, .failed:
                ready.yield(false)
                found.yield(.outcome(.failure(.unavailable)))
            case .cancelled:
                ready.finish()
                found.finish()
                close.finish()
            default:
                break
            }
        }
        listener.start(queue: queue)

        for await isReady in readiness {
            guard isReady, let port = listener.port?.rawValue, port != 0 else { break }
            return LoopbackListener(
                port: port, listener: listener, queue: queue, events: events, found: found, closed: closed,
                waitLimit: waitLimit, readLimit: readLimit)
        }
        listener.cancel()
        try Task.checkCancellation()
        throw SignInListenerError.unavailable
    }

    func code(for request: SignInRequest) async throws -> String {
        let outcome = await outcome(for: request)
        await close()
        try Task.checkCancellation()
        return try outcome.get()
    }

    func close() async {
        listener.cancel()
        await closed.value
    }

    /// Serves connections side by side until one brings the answer, or the time is up.
    private func outcome(for request: SignInRequest) async -> Result<String, any Error> {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { [waitLimit, found] in
                try? await Task.sleep(for: waitLimit)
                if !Task.isCancelled {
                    found.yield(.outcome(.failure(.timedOut)))
                }
            }
            // The connections being served, oldest first.
            var open: [NWConnection] = []
            // Ends early when the calling task is cancelled.
            for await event in events {
                switch event {
                case .connection(let connection):
                    if open.count == Self.maxConnections {
                        open.removeFirst().cancel()
                    }
                    open.append(connection)
                    // Started here, so that it can only be dropped afterwards.
                    connection.start(queue: queue)
                    group.addTask {
                        await self.serve(connection, for: request)
                        self.found.yield(.served(connection))
                    }
                case .served(let connection):
                    open.removeAll { $0 === connection }
                case .outcome(let outcome):
                    group.cancelAll()
                    return outcome.mapError { $0 as any Error }
                }
            }
            group.cancelAll()
            return .failure(CancellationError())
        }
    }

    private func serve(_ connection: NWConnection, for request: SignInRequest) async {
        let timer = Task { [readLimit] in
            try await Task.sleep(for: readLimit)
            connection.cancel()
        }
        defer {
            timer.cancel()
            connection.cancel()
        }
        await withTaskCancellationHandler {
            guard let head = await Self.requestHead(of: connection) else { return }
            let callback = Callback.target(ofRequestHead: head).map { request.classify($0) } ?? .invalid
            await Self.send(Self.response(to: callback), on: connection)
            switch callback {
            case .code(let code): found.yield(.outcome(.success(code)))
            case .denied: found.yield(.outcome(.failure(.denied)))
            case .otherIssuer: found.yield(.outcome(.failure(.otherIssuer)))
            case .noIssuer: found.yield(.outcome(.failure(.noIssuer)))
            case .invalid, .other: break
            }
        } onCancel: {
            connection.cancel()
        }
    }

    /// The head of the request, or as much of it as fits, as long as that holds the first line.
    private static func requestHead(of connection: NWConnection) async -> Data? {
        var head = Data()
        while head.count < maxRequestHead {
            let (data, ended) = await receive(from: connection, atMost: maxRequestHead - head.count)
            head.append(data)
            if head.range(of: Data("\r\n\r\n".utf8)) != nil || ended { break }
        }
        return head.contains(UInt8(ascii: "\n")) ? head : nil
    }

    private static func receive(from connection: NWConnection, atMost count: Int) async -> (Data, ended: Bool) {
        await withCheckedContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: count) { data, _, isComplete, error in
                continuation.resume(returning: (data ?? Data(), isComplete || error != nil))
            }
        }
    }

    private static func send(_ data: Data, on connection: NWConnection) async {
        await withCheckedContinuation { continuation in
            connection.send(
                content: data, contentContext: .finalMessage, isComplete: true,
                completion: .contentProcessed { _ in continuation.resume() })
        }
    }

    /// A fixed page: nothing from the request goes into it.
    private static func response(to callback: Callback) -> Data {
        let (status, title, text) =
            switch callback {
            case .code:
                ("200 OK", "Approved", "Go back to TarnFS to finish.")
            case .denied:
                ("200 OK", "Sign-in cancelled", "You can close this tab and go back to TarnFS.")
            case .otherIssuer, .noIssuer:
                ("200 OK", "Sign-in did not work", "Go back to TarnFS to see why.")
            case .invalid:
                ("400 Bad Request", "Invalid request", "Start the sign-in again in TarnFS.")
            case .other:
                ("404 Not Found", "Not found", "There is nothing here.")
            }
        let body = """
            <!doctype html><meta charset="utf-8"><title>TarnFS</title>\
            <body style="font-family: -apple-system, sans-serif; margin: 3em"><h1>\(title)</h1><p>\(text)</p></body>
            """
        let head = [
            "HTTP/1.1 \(status)",
            "Content-Type: text/html; charset=utf-8",
            "Content-Length: \(body.utf8.count)",
            "Cache-Control: no-store",
            "Connection: close",
        ].joined(separator: "\r\n")
        return Data("\(head)\r\n\r\n\(body)".utf8)
    }
}
