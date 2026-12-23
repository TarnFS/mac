import Foundation
import HTTPTypes
import OpenAPIRuntime

/// Answers each request with what the handler returns, and records it.
actor StubTransport: ClientTransport {
    struct Request: Sendable {
        var path: String
        var operationID: String
        var authorization: String?
        var body: String
        /// The form fields of a token request.
        var form: [String: String] {
            Dictionary(
                uniqueKeysWithValues: body.split(separator: "&").map { pair in
                    let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                    return (String(parts[0]), String(parts[1]).removingPercentEncoding ?? "")
                })
        }
    }

    struct Answer: Sendable {
        var status = 200
        var body = ""
        var contentType = "application/json"
        var retryAfter: Int?
    }

    private(set) var requests: [Request] = []
    private let handler: @Sendable (Request) async throws -> Answer

    init(handler: @escaping @Sendable (Request) async throws -> Answer) {
        self.handler = handler
    }

    func requests(to operationID: String) -> [Request] {
        requests.filter { $0.operationID == operationID }
    }

    func send(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID: String
    ) async throws -> (HTTPResponse, HTTPBody?) {
        var text = ""
        if let body {
            text = try await String(collecting: body, upTo: 64 * 1024)
        }
        let recorded = Request(
            path: request.path ?? "", operationID: operationID,
            authorization: request.headerFields[.authorization], body: text)
        requests.append(recorded)
        let answer = try await handler(recorded)
        var headers: HTTPFields = [.contentType: answer.contentType]
        if let retryAfter = answer.retryAfter {
            headers[.retryAfter] = String(retryAfter)
        }
        return (HTTPResponse(status: .init(code: answer.status), headerFields: headers), HTTPBody(answer.body))
    }
}
