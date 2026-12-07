import Foundation

struct DiscoveredHost: Hashable, Sendable, Identifiable {
    static let usbAddress = "192.168.240.1"

    let address: String
    let fingerprint: String
    let name: String
    let version: Int

    init?(address: String, fingerprint: String, name: String, version: Int = 1) {
        guard ConnectionLink.isLocalIPv4(address), fingerprint.utf8.count == 64,
              fingerprint.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        self.address = address
        self.fingerprint = fingerprint
        self.name = String(name.prefix(80))
        self.version = version
    }

    var id: String { fingerprint }
    var confirmation: String {
        let prefix = Array(fingerprint.prefix(16).uppercased())
        return stride(from: 0, to: 16, by: 4).map { String(prefix[$0..<$0 + 4]) }.joined(separator: "-")
    }
    var isUSB: Bool { address == Self.usbAddress }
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
    let lastLANAddress: String?
    private let advertisedLANAddresses: [String]?

    init(host: DiscoveredHost, credential: String, lastLANAddress: String? = nil, advertisedLANAddresses: [String]? = nil) {
        address = host.address
        fingerprint = host.fingerprint
        name = host.name
        self.credential = credential
        self.lastLANAddress = host.isUSB ? lastLANAddress : host.address
        self.advertisedLANAddresses = advertisedLANAddresses.map { Array($0.prefix(4)) }
    }

    var lanAddresses: [String] {
        var seen = Set<String>()
        let candidates = [lastLANAddress, address].compactMap { $0 } + (advertisedLANAddresses ?? [])
        return Array(candidates.filter {
            $0 != DiscoveredHost.usbAddress && ConnectionLink.isLocalIPv4($0) && seen.insert($0).inserted
        }.prefix(4))
    }
}

struct ReconnectAttempts {
    private static let limit = 6
    private var failures = 0

    var canRetry: Bool { failures <= Self.limit }
    var routeIndex: Int { min(failures, Self.limit) }

    mutating func recordFailure() -> Int? {
        failures += 1
        return canRetry ? min(failures * 2, 10) : nil
    }

    mutating func reset() {
        failures = 0
    }

    mutating func routesChanged(from previous: [DiscoveredHost], to current: [DiscoveredHost],
                                pairedFingerprint: String?) {
        guard !canRetry, let pairedFingerprint else { return }
        let seen = Set(previous.filter { $0.fingerprint == pairedFingerprint }.map(\.address))
        if current.contains(where: { $0.fingerprint == pairedFingerprint && !seen.contains($0.address) }) {
            reset()
        }
    }
}
