import Foundation

struct ConnectionLink: Equatable, Sendable {
    let host: String
    let token: String

    init(_ text: String) throws {
        guard let link = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              link.scheme == "http",
              link.user == nil, link.password == nil,
              link.path == "/" || link.path.isEmpty, link.query == nil,
              link.port == 48080,
              let host = link.host, Self.isLocalIPv4(host),
              let token = link.percentEncodedFragment, token.utf8.count == 64,
              token.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            throw ConnectionError.invalidLink
        }

        self.host = host
        self.token = token
    }

    var urlString: String { "http://\(host):48080/#\(token)" }

    func endpoint(_ path: String) -> URL {
        // The origin was validated at initialization and the endpoint is a fixed protocol path.
        URL(string: "http://\(host):48080/\(path)")!
    }

    private static func isLocalIPv4(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        let bytes = parts.compactMap { part -> UInt8? in
            guard let byte = UInt8(part), String(byte) == part else { return nil }
            return byte
        }
        guard bytes.count == 4 else { return false }
        switch (bytes[0], bytes[1]) {
        case (10, _), (172, 16...31), (192, 168), (169, 254), (100, 64...127):
            return true
        default:
            return false
        }
    }
}
