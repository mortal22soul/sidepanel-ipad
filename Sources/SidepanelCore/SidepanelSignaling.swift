import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum ConnectionError: LocalizedError {
    case invalidLink
    case expiredLink
    case replacedRequest
    case networkUnavailable
    case invalidOffer
    case rejected(Int)
    case hostStarting
    case hostStartsDisabled
    case hostFailure(String)
    case videoUnavailable
    case timedOut
    case peerDisconnected

    var errorDescription: String? {
        switch self {
        case .invalidLink:
            "Use the full Sidepanel connection link, including the session code."
        case .expiredLink:
            "This link has expired. Open Sidepanel on Omarchy and use the current link."
        case .replacedRequest:
            "Another viewer started connecting. Try again."
        case .networkUnavailable:
            "Sidepanel is unreachable. Check the USB or Wi-Fi connection and start the display on Omarchy."
        case .invalidOffer:
            "The host returned an invalid WebRTC offer."
        case .hostStarting:
            "Waiting for Omarchy to create the display."
        case .hostStartsDisabled:
            "Automatic starts are paused. Allow them in the Sidepanel tray or start the display manually."
        case .hostFailure(let message):
            message
        case .rejected(let status):
            "The host rejected the connection (HTTP \(status)). Try again from Sidepanel."
        case .videoUnavailable:
            "Could not set up the video stream."
        case .timedOut:
            "The video connection timed out."
        case .peerDisconnected:
            "The display disconnected. Tap Connect to retry."
        }
    }
}

struct SidepanelRoute: Decodable {
    let address: String
    let transport: String
    let lanAddresses: [String]?
}

struct SidepanelOffer: Decodable {
    let id: String
    let type: String
    let sdp: String
}

final class SidepanelSignaling {
    private let baseURL: URL
    private let token: String
    private let session: URLSession
    private let supportsRelease: Bool

    convenience init(link: ConnectionLink, session: URLSession? = nil) {
        self.init(baseURL: link.endpoint(""), token: link.token, session: session ?? NoRedirects().session())
    }

    init(baseURL: URL, token: String, session: URLSession, supportsRelease: Bool = false) {
        self.supportsRelease = supportsRelease
        self.baseURL = baseURL
        self.token = token
        self.session = session
    }

    deinit { session.finishTasksAndInvalidate() }

    func offer(onHostStarting: @MainActor () -> Void = {}) async throws -> SidepanelOffer {
        let deadline = ContinuousClock.now + .seconds(12)
        var data: Data
        while true {
            do {
                data = try await post("offer")
                break
            } catch ConnectionError.hostStarting where ContinuousClock.now < deadline {
                try Task.checkCancellation()
                await onHostStarting()
                try await Task.sleep(for: .milliseconds(350))
            }
        }
        guard let offer = try? JSONDecoder().decode(SidepanelOffer.self, from: data),
              !offer.id.isEmpty, offer.type == "offer", !offer.sdp.isEmpty else {
            throw ConnectionError.invalidOffer
        }
        return offer
    }

    func answer(id: String, sdp: String) async throws {
        _ = try await post("answer", body: JSONEncoder().encode(Answer(id: id, sdp: sdp)))
    }

    func release(id: String) async {
        guard supportsRelease, let body = try? JSONEncoder().encode(Release(id: id)) else { return }
        _ = try? await post("release", body: body)
    }

    func route(id: String) async -> SidepanelRoute? {
        guard supportsRelease, let body = try? JSONEncoder().encode(Release(id: id)),
              let data = try? await post("route", body: body) else { return nil }
        return try? JSONDecoder().decode(SidepanelRoute.self, from: data)
    }

    private struct Release: Encodable { let id: String }

    private struct Answer: Encodable {
        let id: String
        let sdp: String
    }

    private func post(_ path: String, body: Data? = nil) async throws -> Data {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            try Task.checkCancellation()
            throw ConnectionError.networkUnavailable
        }
        guard let response = response as? HTTPURLResponse else {
            throw ConnectionError.networkUnavailable
        }
        switch response.statusCode {
        case 200...299: return data
        case 401: throw ConnectionError.expiredLink
        case 403: throw ConnectionError.hostStartsDisabled
        case 409: throw ConnectionError.replacedRequest
        case 425: throw ConnectionError.hostStarting
        case 503:
            let message = String(decoding: data.prefix(320), as: UTF8.self)
            throw ConnectionError.hostFailure(message.isEmpty ? "The host is unavailable." : message)
        default: throw ConnectionError.rejected(response.statusCode)
        }
    }
}

class NoRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func session(timeout: TimeInterval = 8) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
