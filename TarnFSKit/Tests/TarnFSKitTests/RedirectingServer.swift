import Foundation
import Synchronization

#if canImport(Glibc)
    import Glibc
#elseif canImport(Darwin)
    import Darwin
#endif

/// A real HTTP server on the loopback interface. It redirects everything under `/api` to `/elsewhere`, and
/// records what it was asked for.
final class RedirectingServer: Sendable {
    struct Failure: Error {}

    struct Request: Sendable {
        var line: String
        var authorization: String?
    }

    let port: UInt16
    private let descriptor: Int32
    private let received = Mutex<[Request]>([])

    var requests: [Request] { received.withLock { $0 } }

    init(status: Int) throws {
        #if canImport(Glibc)
            let descriptor = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #else
            let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        #endif
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let listening = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, length) == 0 && listen(descriptor, 8) == 0
                    && getsockname(descriptor, $0, &length) == 0
            }
        }
        guard listening else { throw Failure() }
        self.descriptor = descriptor
        port = UInt16(bigEndian: address.sin_port)
        Thread.detachNewThread { [self] in serve(status: status) }
    }

    /// Ends the accept loop.
    func stop() {
        shutdown(descriptor, Int32(SHUT_RDWR))
        close(descriptor)
    }

    private func serve(status: Int) {
        while true {
            let connection = accept(descriptor, nil, nil)
            guard connection >= 0 else { return }
            let request = read(from: connection)
            received.withLock { $0.append(request) }
            let redirect = request.line.contains(" /api/")
            let head = redirect ? "\(status) Redirect\r\nLocation: http://127.0.0.1:\(port)/elsewhere" : "200 OK"
            let answer = Array("HTTP/1.1 \(head)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8)
            _ = answer.withUnsafeBytes { send(connection, $0.baseAddress, $0.count, 0) }
            close(connection)
        }
    }

    /// Reads the head and the body, so closing does not reset the connection.
    private func read(from connection: Int32) -> Request {
        var data = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            if let end = data.range(of: Data("\r\n\r\n".utf8)) {
                let lines = String(decoding: data[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
                func header(_ name: String) -> String? {
                    lines.first { $0.lowercased().hasPrefix("\(name): ") }.map { String($0.dropFirst(name.count + 2)) }
                }
                if data.count - end.upperBound >= header("content-length").flatMap({ Int($0) }) ?? 0 {
                    return Request(line: lines[0], authorization: header("authorization"))
                }
            }
            let count = recv(connection, &chunk, chunk.count, 0)
            guard count > 0 else { return Request(line: "", authorization: nil) }
            data.append(contentsOf: chunk[..<count])
        }
    }
}
