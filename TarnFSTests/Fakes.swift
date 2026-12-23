import Foundation
import HTTPTypes
import OpenAPIRuntime
import Synchronization
import TarnFSKit

@testable import TarnFS

actor MemoryStore: CredentialStore {
    private(set) var saved: SavedSignIn?
    private(set) var loads = 0
    private var failsLoading = false
    private var failsDeleting = false

    init(_ saved: SavedSignIn? = nil) {
        self.saved = saved
    }

    func fail(loading: Bool = false, deleting: Bool = false) {
        failsLoading = loading
        failsDeleting = deleting
    }

    func load() throws -> SavedSignIn? {
        loads += 1
        guard !failsLoading else { throw TarnFSError.storage }
        return saved
    }

    func save(_ signIn: SavedSignIn) {
        saved = signIn
    }

    func delete() throws {
        guard !failsDeleting else { throw TarnFSError.storage }
        saved = nil
    }
}

/// A drive that signs everyone in as `ada`, unless told that the refresh token is spent.
actor FakeDrive: ClientTransport {
    private(set) var operations: [String] = []
    private var failure: URLError?
    private var meStatus = 200
    private var holdsMe = false
    private var blocked: CheckedContinuation<Void, Never>?

    /// Every request fails from now on; `nil` ends that.
    func fail(with code: URLError.Code?) {
        failure = code.map { URLError($0) }
    }

    /// What signed `me` requests are answered with.
    func answerMe(status: Int) {
        meStatus = status
    }

    /// Keeps the next signed `me` request waiting until ``releaseMe()``.
    func holdMe() {
        holdsMe = true
    }

    func releaseMe() {
        holdsMe = false
        blocked?.resume()
        blocked = nil
    }

    func send(
        _ request: HTTPRequest, body: HTTPBody?, baseURL: URL, operationID: String
    ) async throws -> (HTTPResponse, HTTPBody?) {
        operations.append(operationID)
        if let failure {
            throw failure
        }
        var status = 200
        var answer = ""
        switch operationID {
        case "token":
            let form = try await String(collecting: body ?? HTTPBody(), upTo: 64 * 1024)
            if form.contains("grant_type=refresh_token") {
                status = 400
                answer = #"{"error": "invalid_grant", "error_description": "x"}"#
            } else {
                answer = """
                    {"access_token": "secret-access-1", "token_type": "Bearer", "expires_in": 900,
                     "refresh_token": "secret-refresh-1"}
                    """
            }
        case "me" where request.headerFields[.authorization] == nil || meStatus != 200:
            status = request.headerFields[.authorization] == nil ? 401 : meStatus
            answer = #"{"code": "x", "detail": "x", "status": 401, "title": "x", "type": "x"}"#
        case "me":
            if holdsMe {
                await withCheckedContinuation { blocked = $0 }
            }
            answer = """
                {"auth_method": "device", "device_id": "device-1", "totp_enabled": false,
                 "user": {"id": "u", "kind": "person", "username": "ada", "display_name": "Ada",
                 "is_admin": false, "created_at": "2026-01-02T03:04:05Z", "disabled_at": null}}
                """
        default:
            status = 204
        }
        let type = status == 401 ? "application/problem+json" : "application/json"
        let response = HTTPResponse(status: .init(code: status), headerFields: [.contentType: type])
        return (response, HTTPBody(answer))
    }
}

/// A listener that answers when the test says so.
final class FakeListener: SignInListener {
    let port: UInt16 = 5000
    private let answers: AsyncStream<Result<String, SignInListenerError>>
    private let continuation: AsyncStream<Result<String, SignInListenerError>>.Continuation
    private let closed = Mutex(false)

    var isClosed: Bool { closed.withLock { $0 } }

    init() {
        (answers, continuation) = AsyncStream.makeStream()
    }

    func answer(_ answer: Result<String, SignInListenerError>) {
        continuation.yield(answer)
    }

    func code(for request: SignInRequest) async throws -> String {
        defer { closed.withLock { $0 = true } }
        for await answer in answers {
            return try answer.get()
        }
        throw CancellationError()
    }

    func close() {
        closed.withLock { $0 = true }
    }
}

@MainActor
final class FakeBrowser {
    var opened: [URL] = []
    var works = true
    var onOpen: (URL) -> Void = { _ in }

    func open(_ url: URL) -> Bool {
        opened.append(url)
        onOpen(url)
        return works
    }
}
