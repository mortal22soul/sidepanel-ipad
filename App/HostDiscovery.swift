import CryptoKit
import Foundation
import Network
import Security

@MainActor
final class HostDiscovery {
    private var browser: NWBrowser?

    func start(onChange: @escaping @MainActor ([DiscoveredHost]) -> Void) {
        guard browser == nil else { return }
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_sidepanel._tcp", domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let hosts = results.compactMap { result -> DiscoveredHost? in
                guard case let .service(name, _, _, _) = result.endpoint,
                      case let .bonjour(record) = result.metadata,
                      let ip = record["ip"], let id = record["id"] else { return nil }
                return DiscoveredHost(address: ip, fingerprint: id, name: name)
            }.sorted { $0.name < $1.name }
            Task { @MainActor in
                guard self?.browser != nil else { return }
                onChange(Array(hosts.prefix(16)))
            }
        }
        self.browser = browser
        browser.start(queue: .main)
    }

    func stop() {
        browser?.cancel()
        browser = nil
    }
}

enum PairingClient {
    enum Failure: LocalizedError {
        case wrongCode, unavailable

        var errorDescription: String? {
            switch self {
            case .wrongCode: "Check the full setup code shown on Omarchy."
            case .unavailable: "Pairing is unavailable. Restart the display and try its new setup code."
            }
        }
    }

    private struct Advertisement: Decodable { let id: String }
    private struct Enrollment: Encodable { let pin: String; let credential: String }

    static func probe(address: String, name: String) async -> DiscoveredHost? {
        guard ConnectionLink.isLocalIPv4(address), let url = URL(string: "http://\(address):48080/discover") else { return nil }
        let session = NoRedirects().session(timeout: 1.5)
        defer { session.finishTasksAndInvalidate() }
        guard let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200, data.count < 1024,
              let advertisement = try? JSONDecoder().decode(Advertisement.self, from: data) else { return nil }
        return DiscoveredHost(address: address, fingerprint: advertisement.id, name: name)
    }

    static func pair(with host: DiscoveredHost, code: String) async throws -> PairedHost {
        guard let setup = SetupCode(code), host.fingerprint.hasPrefix(setup.fingerprintPrefix) else {
            throw Failure.wrongCode
        }
        var random = Data(count: 32)
        let status = random.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, buffer.count, buffer.baseAddress!)
        }
        guard status == errSecSuccess else { throw Failure.unavailable }
        let credential = random.map { String(format: "%02x", $0) }.joined()
        let session = PinnedHost(host).session()
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: host.nativeURL.appendingPathComponent("pair"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(Enrollment(pin: setup.pin, credential: credential))
        let (_, response) = try await session.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 204: return PairedHost(host: host, credential: credential)
        case 401: throw Failure.wrongCode
        default: throw Failure.unavailable
        }
    }

    static func signaling(for host: DiscoveredHost, credential: String) -> SidepanelSignaling {
        SidepanelSignaling(baseURL: host.nativeURL, token: credential, session: PinnedHost(host).session())
    }
}

private final class PinnedHost: NoRedirects, @unchecked Sendable {
    let host: DiscoveredHost

    init(_ host: DiscoveredHost) { self.host = host }

    func urlSession(
        _ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        let space = challenge.protectionSpace
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              space.host == host.address, space.port == 48081, let trust = space.serverTrust,
              let certificate = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        let fingerprint = SHA256.hash(data: SecCertificateCopyData(certificate) as Data).map {
            String(format: "%02x", $0)
        }.joined()
        guard fingerprint == host.fingerprint else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
}
