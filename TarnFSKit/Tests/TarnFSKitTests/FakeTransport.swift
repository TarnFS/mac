import Foundation
import HTTPTypes
import OpenAPIRuntime

/// Records the requests and answers each one with the same JSON.
actor FakeTransport: ClientTransport {
    struct Sent: Sendable {
        var request: HTTPRequest
        var body: String
        var baseURL: URL
        var operationID: String
    }

    private(set) var sent: [Sent] = []
    private let responseJSON: String

    init(responseJSON: String) {
        self.responseJSON = responseJSON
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
        sent.append(Sent(request: request, body: text, baseURL: baseURL, operationID: operationID))
        let response = HTTPResponse(status: .ok, headerFields: [.contentType: "application/json"])
        return (response, HTTPBody(responseJSON))
    }
}
