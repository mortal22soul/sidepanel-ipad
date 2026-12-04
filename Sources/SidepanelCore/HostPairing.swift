import Foundation

struct DiscoveredHost: Hashable, Sendable, Identifiable {
    let address: String
    let fingerprint: String
    let name: String

    init?(address: String, fingerprint: String, name: String) {
        guard ConnectionLink.isLocalIPv4(address), fingerprint.utf8.count == 64,
              fingerprint.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        self.address = address
        self.fingerprint = fingerprint
        self.name = String(name.prefix(80))
    }

    var id: String { fingerprint + "@" + address }
    var nativeURL: URL { URL(string: "https://\(address):48081/")! }
}

struct SetupCode {
    let fingerprintPrefix: String
    let pin: String

    init?(_ input: String) {
        let value = input.lowercased().filter { !$0.isWhitespace && $0 != "-" }
        guard value.utf8.count == 22,
              value.utf8.prefix(16).allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              value.utf8.suffix(6).allSatisfy({ (48...57).contains($0) }) else { return nil }
        fingerprintPrefix = String(value.prefix(16))
        pin = String(value.suffix(6))
    }
}

struct PairedHost: Codable, Sendable {
    let address: String
    let fingerprint: String
    let name: String
    let credential: String

    init(host: DiscoveredHost, credential: String) {
        address = host.address
        fingerprint = host.fingerprint
        name = host.name
        self.credential = credential
    }
}
