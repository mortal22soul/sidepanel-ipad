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

struct SidepanelOffer: Decodable {
    let id: String
    let type: String
    let sdp: String
}

final class SidepanelSignaling {
    private let baseURL: URL
    private let token: String
    private let session: URLSession

    convenience init(link: ConnectionLink, session: URLSession? = nil) {
        self.init(baseURL: link.endpoint(""), token: link.token, session: session ?? NoRedirects().session())
    }

    init(baseURL: URL, token: String, session: URLSession) {
        self.baseURL = baseURL
        self.token = token
        self.session = session
    }

    deinit { session.finishTasksAndInvalidate() }

    func offer() async throws -> SidepanelOffer {
        let data = try await post("offer")
        guard let offer = try? JSONDecoder().decode(SidepanelOffer.self, from: data),
              !offer.id.isEmpty, offer.type == "offer", !offer.sdp.isEmpty else {
            throw ConnectionError.invalidOffer
        }
        return offer
    }

    func answer(id: String, sdp: String) async throws {
        _ = try await post("answer", body: JSONEncoder().encode(Answer(id: id, sdp: sdp)))
    }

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
        case 409: throw ConnectionError.replacedRequest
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
