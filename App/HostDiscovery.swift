import CryptoKit
import Darwin
import Foundation
import Network
import Security

@MainActor
final class HostDiscovery {
    enum Failure: Equatable { case permissionDenied, unavailable }

    private var browser: NWBrowser?
    private var networkMonitor: NWPathMonitor?
    private var browserFailure: Failure?
    private var hasLocalPath = true
    private var failure: Failure? { browserFailure ?? (hasLocalPath ? nil : .unavailable) }

    func start(onChange: @escaping @MainActor ([DiscoveredHost]) -> Void,
               onFailure: @escaping @MainActor (Failure?) -> Void) {
        guard browser == nil else { return }
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_sidepanel._tcp", domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self, weak browser] results, _ in
            let hosts = results.compactMap { result -> DiscoveredHost? in
                guard case let .service(name, _, _, _) = result.endpoint,
                      case let .bonjour(record) = result.metadata,
                      let ip = record["ip"], let id = record["id"] else { return nil }
                return DiscoveredHost(address: ip, fingerprint: id, name: record["name"] ?? name,
                                      version: Int(record["v"] ?? "") ?? 1)
            }.sorted { $0.name < $1.name }
            Task { @MainActor in
                guard let browser, self?.browser === browser else { return }
                onChange(Array(hosts.prefix(16)))
            }
        }
        browser.stateUpdateHandler = { [weak self, weak browser] state in
            let failure: Failure?
            switch state {
            case .waiting(.dns(let code)), .failed(.dns(let code)):
                failure = code == -65570 ? .permissionDenied : .unavailable // kDNSServiceErr_PolicyDenied
            case .waiting, .failed:
                failure = .unavailable
            default:
                failure = nil
            }
            Task { @MainActor in
                guard let self, let browser, self.browser === browser else { return }
                self.browserFailure = failure
                onFailure(self.failure)
            }
        }
        let monitor = NWPathMonitor(prohibitedInterfaceTypes: [.cellular, .loopback])
        monitor.pathUpdateHandler = { [weak self, weak monitor] path in
            let available = path.status == .satisfied
            Task { @MainActor in
                guard let self, let monitor, self.networkMonitor === monitor else { return }
                self.hasLocalPath = available
                onFailure(self.failure)
            }
        }
        self.browser = browser
        networkMonitor = monitor
        browser.start(queue: .main)
        monitor.start(queue: .main)
    }

    func stop() {
        browser?.cancel()
        browser = nil
        networkMonitor?.cancel()
        networkMonitor = nil
        browserFailure = nil
        hasLocalPath = true
    }
}

enum PairingClient {
    enum Failure: LocalizedError {
        case wrongCode, unavailable, hostBusy, denied, approvalExpired, unreachable

        var errorDescription: String? {
            switch self {
            case .wrongCode: "Check the full setup code shown on Omarchy."
            case .unavailable: "Pairing is unavailable. Check Sidepanel on Omarchy and try again."
            case .hostBusy: "The host has a pending pairing request. Approve or deny it on Omarchy first."
            case .denied: "The pairing request was denied on Omarchy."
            case .approvalExpired: "The pairing request expired. Try again."
            case .unreachable: "The host is unreachable. Check its address and that Sidepanel is running."
            }
        }
    }

    private struct Advertisement: Decodable {
        let id: String
        let version: Int?
        let name: String?
    }
    struct Approval: Decodable, Sendable {
        let id: String
        let code: String
        let reference: String
    }
    private struct Claim: Encodable { let id: String }
    private struct ApprovalRequest: Encodable { let device: String }
    private struct Enrollment: Encodable { let pin: String; let credential: String }

    static func probe(address: String, name: String, timeout: TimeInterval = 1.5) async -> DiscoveredHost? {
        guard ConnectionLink.isLocalIPv4(address), let url = URL(string: "http://\(address):48080/discover") else { return nil }
        let session = NoRedirects().session(timeout: timeout)
        defer { session.finishTasksAndInvalidate() }
        guard let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200, data.count < 1024,
              let advertisement = try? JSONDecoder().decode(Advertisement.self, from: data) else { return nil }
        return DiscoveredHost(address: address, fingerprint: advertisement.id, name: advertisement.name ?? name,
                              version: advertisement.version ?? 1)
    }

    static func probeLAN(for saved: PairedHost?) async -> [DiscoveredHost] {
        guard let saved else { return [] }
        let addresses = saved.lanAddresses
        return await withTaskGroup(of: DiscoveredHost?.self) { group in
            for address in addresses {
                group.addTask { await probe(address: address, name: saved.name) }
            }
            var reachable: [String: DiscoveredHost] = [:]
            for await host in group {
                if let host { reachable[host.address] = host }
            }
            return addresses.compactMap { reachable[$0] }
        }
    }

    static func pair(with host: DiscoveredHost, code: String) async throws -> PairedHost {
        guard let setup = SetupCode(code), host.fingerprint.hasPrefix(setup.fingerprintPrefix) else {
            throw Failure.wrongCode
        }
        let credential = try randomCredential()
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

    static func resolve(_ input: String) async -> [String] {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.utf8.count <= 253,
              name.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) ||
                  (97...122).contains($0) || $0 == 45 || $0 == 46 }) else { return [] }
        if ConnectionLink.isLocalIPv4(name) { return [name] }
        return await Task.detached(priority: .userInitiated) { () -> [String] in
            var hints = addrinfo()
            hints.ai_family = AF_INET
            hints.ai_socktype = SOCK_STREAM
            var result: UnsafeMutablePointer<addrinfo>?
            guard getaddrinfo(name, nil, &hints, &result) == 0, let result else { return [] }
            defer { freeaddrinfo(result) }
            var current: UnsafeMutablePointer<addrinfo>? = result
            var addresses: [String] = []
            while let entry = current, addresses.count < 8 {
                defer { current = entry.pointee.ai_next }
                var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(entry.pointee.ai_addr, entry.pointee.ai_addrlen, &text,
                               socklen_t(text.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let address = String(decoding: text.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                    if ConnectionLink.isLocalIPv4(address), !addresses.contains(address) {
                        addresses.append(address)
                    }
                }
            }
            return addresses
        }.value
    }

    static func approve(
        with host: DiscoveredHost, deviceName: String, onRequest: @MainActor (Approval) -> Void
    ) async throws -> PairedHost {
        let credential = try randomCredential()
        let session = PinnedHost(host).session()
        defer { session.finishTasksAndInvalidate() }

        func post(_ path: String, body: Data? = nil) async throws -> (Data, Int) {
            var request = URLRequest(url: host.nativeURL.appendingPathComponent(path))
            request.httpMethod = "POST"
            request.setValue("Bearer \(credential)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
            do {
                let (data, response) = try await session.data(for: request)
                return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
            } catch {
                try Task.checkCancellation()
                throw Failure.unreachable
            }
        }

        let enrollment = try JSONEncoder().encode(ApprovalRequest(device: deviceName))
        let (data, status) = try await post("enrollment", body: enrollment)
        if status == 409 || status == 429 { throw Failure.hostBusy }
        guard status == 202, let approval = try? JSONDecoder().decode(Approval.self, from: data),
              approval.code == host.confirmation else { throw Failure.unavailable }
        await onRequest(approval)
        let body = try JSONEncoder().encode(Claim(id: approval.id))
        let deadline = ContinuousClock.now + .seconds(90)
        while ContinuousClock.now < deadline {
            try await Task.sleep(for: .seconds(1))
            let (_, status) = try await post("enrollment/claim", body: body)
            switch status {
            case 204: return PairedHost(host: host, credential: credential)
            case 202: continue
            case 403: throw Failure.denied
            case 404: throw Failure.approvalExpired
            default: throw Failure.unavailable
            }
        }
        throw Failure.approvalExpired
    }

    private static func randomCredential() throws -> String {
        var random = Data(count: 32)
        let status = random.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, buffer.count, buffer.baseAddress!)
        }
        guard status == errSecSuccess else { throw Failure.unavailable }
        return random.map { String(format: "%02x", $0) }.joined()
    }

    static func signaling(for host: DiscoveredHost, credential: String) -> SidepanelSignaling {
        SidepanelSignaling(baseURL: host.nativeURL, token: credential, session: PinnedHost(host).session(),
                           supportsRelease: host.version >= 2)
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
