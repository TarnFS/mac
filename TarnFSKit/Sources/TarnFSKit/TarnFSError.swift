import Foundation
import HTTPTypes
import OpenAPIRuntime

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// What can go wrong when talking to a drive, as far as the UI cares.
public enum TarnFSError: Error, Equatable, Sendable {
    /// Signed out, or the server no longer accepts the sign-in.
    case unauthenticated
    /// The sign-in was not approved, or its code was refused.
    case signInDenied(reason: String)
    /// No answer.
    case serverUnreachable
    /// The server failed (5xx).
    case serverFailed
    /// The secure connection was not set up, because of a certificate.
    case untrustedCertificate
    /// Not a TarnFS server, or an answer that makes no sense.
    case unexpectedAnswer
    case rateLimited(retryAfter: Int?)
    /// The saved sign-in could not be written or deleted.
    case storage
}

extension TarnFSError {
    /// The error for an answer with a status the caller does not handle itself.
    static func status(_ code: Int, headers: HTTPFields = [:]) -> TarnFSError {
        switch code {
        case 401: .unauthenticated
        case 429: .rateLimited(retryAfter: headers[.retryAfter].flatMap { Int($0) })
        case 500...599: .serverFailed
        default: .unexpectedAnswer
        }
    }

    /// Turns whatever a generated operation threw into a `TarnFSError` or a `CancellationError`.
    ///
    /// The `ClientError` of the runtime holds the request, tokens included, so it must never get out.
    static func from(_ error: any Error) -> any Error {
        var cause = error
        var response: HTTPResponse?
        if let error = error as? ClientError {
            cause = error.underlyingError
            response = error.response
        }
        if cause is TarnFSError || cause is CancellationError {
            return cause
        }
        switch (cause as? URLError)?.code {
        case .cancelled:
            return CancellationError()
        case .secureConnectionFailed, .serverCertificateHasBadDate, .serverCertificateUntrusted,
            .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid, .clientCertificateRejected,
            .clientCertificateRequired:
            return TarnFSError.untrustedCertificate
        default:
            break
        }
        if let response {
            return status(response.status.code, headers: response.headerFields)
        }
        return TarnFSError.serverUnreachable
    }
}
