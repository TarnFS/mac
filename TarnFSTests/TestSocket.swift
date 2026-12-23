import Darwin
import Foundation

/// A plain TCP connection, for saying exactly what the listener gets.
struct TestSocket: Sendable {
    private let descriptor: Int32

    /// `nil` when nothing accepts the connection.
    init?(port: UInt16, host: String = "127.0.0.1") {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var timeout = timeval(tv_sec: 10, tv_usec: 0)
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr(host)
        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard connected == 0 else {
            Darwin.close(descriptor)
            return nil
        }
        self.descriptor = descriptor
    }

    func write(_ text: String) {
        let bytes = Array(text.utf8)
        _ = bytes.withUnsafeBytes { send(descriptor, $0.baseAddress, $0.count, 0) }
    }

    /// Everything until the other side closes. `nil` if it has not closed after 10 seconds.
    func readToEnd() async -> String? {
        await withCheckedContinuation { continuation in
            // Blocking, so not on the concurrency pool.
            DispatchQueue.global().async {
                var data = Data()
                var chunk = [UInt8](repeating: 0, count: 4096)
                while true {
                    let count = recv(descriptor, &chunk, chunk.count, 0)
                    if count <= 0 {
                        let timedOut = count < 0 && errno == EAGAIN
                        continuation.resume(returning: timedOut ? nil : String(decoding: data, as: UTF8.self))
                        return
                    }
                    data.append(contentsOf: chunk[..<count])
                }
            }
        }
    }

    /// Whether the other side has not closed and has sent nothing.
    func isOpen() -> Bool {
        var byte: UInt8 = 0
        return recv(descriptor, &byte, 1, MSG_DONTWAIT) < 0 && errno == EAGAIN
    }

    func close() {
        Darwin.close(descriptor)
    }

    /// The first IPv4 address of this machine that is not loopback or link-local.
    static func networkAddress() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        var next = list
        while let entry = next?.pointee {
            next = entry.ifa_next
            let up = entry.ifa_flags & UInt32(IFF_UP) != 0
            let loopback = entry.ifa_flags & UInt32(IFF_LOOPBACK) != 0
            guard up, !loopback, let address = entry.ifa_addr, address.pointee.sa_family == sa_family_t(AF_INET)
            else { continue }
            var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard
                getnameinfo(
                    address, socklen_t(address.pointee.sa_len), &name, socklen_t(name.count), nil, 0, NI_NUMERICHOST)
                    == 0
            else { continue }
            let text = String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            if !text.hasPrefix("169.254.") {
                return text
            }
        }
        return nil
    }
}
