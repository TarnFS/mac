import Foundation
import OpenAPIRuntime
import OpenAPIURLSession

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// The HTTP transport for talking to a drive.
///
/// Nothing is kept between requests (no cookies, cache or credentials), and no redirect is followed, so tokens
/// only ever go to the address that was typed. The `3xx` answer itself is returned to the caller.
public enum DriveTransport {
    /// The one transport of the app. Its session lives as long as the process.
    public static let shared: any ClientTransport = make()

    static func make() -> URLSessionTransport {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCredentialStorage = nil
        // Without an answer, and for a whole request. The API has no long transfers.
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 120
        // The transport's own task delegate does not handle redirects, so they reach the session's delegate.
        let session = URLSession(configuration: configuration, delegate: RedirectRefuser(), delegateQueue: nil)
        return URLSessionTransport(configuration: .init(session: session))
    }
}

private final class RedirectRefuser: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
