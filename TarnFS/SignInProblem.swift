import TarnFSKit

/// Why the app is signed out, in words for the person using it.
enum SignInProblem: Error, Equatable {
    case address(ServerAddressError)
    case drive(TarnFSError)
    /// Signed out here, but the server may still list this Mac.
    case serverNotTold
    case otherServer
    case serverTooOld
    case timedOut
    case browserNotOpened
    case listenerUnavailable

    var message: String {
        switch self {
        case .address(.invalid):
            "That is not a server address. Enter something like drive.example.com."
        case .address(.unsupportedScheme):
            "Only https and http addresses work."
        case .address(.userInfoNotAllowed):
            "Remove the user name and password from the address. You sign in in your browser."
        case .address(.queryOrFragmentNotAllowed):
            "Remove everything from the ? or # onwards."
        case .address(.insecureHTTP):
            "http only works on your local network. Use https for this address."
        case .drive(.unauthenticated):
            "You are no longer signed in. Sign in again."
        case .drive(.signInDenied(reason: "invalid_grant")):
            "The server did not accept the sign-in. Try again."
        case .drive(.signInDenied):
            "The sign-in was not approved in the browser."
        case .drive(.serverUnreachable):
            "The server could not be reached. Check the address and your connection."
        case .drive(.serverFailed):
            "The server has a problem. Try again later."
        case .drive(.untrustedCertificate):
            "The server's certificate is not trusted on this Mac."
        case .drive(.unexpectedAnswer):
            "The server gave an unexpected answer. Check that this is the address of a TarnFS drive."
        case .drive(.rateLimited(let seconds?)):
            "Too many attempts. Try again in \(seconds) seconds."
        case .drive(.rateLimited(nil)):
            "Too many attempts. Try again later."
        case .drive(.storage):
            "TarnFS could not use your Keychain."
        case .serverNotTold:
            "Signed out on this Mac. The server could not be told, so remove this Mac under Devices in the web app."
        case .otherServer:
            "The sign-in was approved by a different server than the one you entered."
        case .serverTooOld:
            "The server is too old to say who it is. Update the server, then sign in again."
        case .timedOut:
            "The sign-in took too long. Try again."
        case .browserNotOpened:
            "Your browser could not be opened."
        case .listenerUnavailable:
            "TarnFS could not get ready for the sign-in on this Mac. Try again."
        }
    }
}
