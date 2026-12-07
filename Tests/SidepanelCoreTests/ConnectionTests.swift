import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import SidepanelCore

final class ConnectionTests: XCTestCase {
    func testSetupCodeBindsToHostCertificateAndKeepsPINLeadingZeroes() throws {
        let code = try XCTUnwrap(SetupCode(" ABCD-0123-4567-89EF 009876\n"))
        XCTAssertEqual(code.fingerprintPrefix, "abcd0123456789ef")
        XCTAssertEqual(code.pin, "009876")
        XCTAssertNil(SetupCode("ABCD-0123-4567-89EF-ABCDE0"))
        XCTAssertNil(SetupCode("009876"))
    }

    func testDiscoveredHostsRequireALocalAddressAndFullFingerprint() throws {
        let fingerprint = String(repeating: "1", count: 64)
        let host = try XCTUnwrap(DiscoveredHost(address: "192.168.240.1", fingerprint: fingerprint, name: "Host"))
        XCTAssertEqual(host.nativeURL.absoluteString, "https://192.168.240.1:48081/")
        XCTAssertNil(DiscoveredHost(address: "8.8.8.8", fingerprint: fingerprint, name: "Host"))
        XCTAssertNil(DiscoveredHost(address: host.address, fingerprint: "1234", name: "Host"))
    }

    func testHostIdentityAndConfirmationAreStableAcrossInterfaces() throws {
        let identity = "abcd0123456789ef" + String(repeating: "a", count: 48)
        let usb = try XCTUnwrap(DiscoveredHost(address: "192.168.240.1", fingerprint: identity, name: "Host", version: 2))
        let lan = try XCTUnwrap(DiscoveredHost(address: "192.168.1.2", fingerprint: identity, name: "Host", version: 2))
        XCTAssertEqual(usb.id, lan.id)
        XCTAssertEqual(usb.confirmation, "ABCD-0123-4567-89EF")
        XCTAssertTrue(usb.isUSB)
        XCTAssertFalse(lan.isUSB)
        XCTAssertEqual(PairedHost(host: usb, credential: "key", lastLANAddress: lan.address).lastLANAddress, lan.address)
    }

    func testUSBPairingKeepsLocalLANAddressesForReconnect() throws {
        let fingerprint = String(repeating: "a", count: 64)
        let usb = try XCTUnwrap(DiscoveredHost(address: DiscoveredHost.usbAddress, fingerprint: fingerprint, name: "Host"))
        let paired = PairedHost(host: usb, credential: "key", lastLANAddress: "192.168.1.2",
                                advertisedLANAddresses: ["10.0.0.4", usb.address, "8.8.8.8", "192.168.1.2"])
        let restored = try JSONDecoder().decode(PairedHost.self, from: JSONEncoder().encode(paired))
        XCTAssertEqual(restored.lanAddresses, ["192.168.1.2", "10.0.0.4"])

        let original = Data(#"{"address":"192.168.1.2","fingerprint":"abc","name":"Host","credential":"old"}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(PairedHost.self, from: original).lanAddresses, ["192.168.1.2"])
        let oldRoute = Data(#"{"address":"192.168.240.1","transport":"USB Ethernet"}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(SidepanelRoute.self, from: oldRoute).lanAddresses)
    }

    func testExhaustedReconnectsRestartWhenPairedRouteReturns() throws {
        let identity = String(repeating: "a", count: 64)
        let wired = try XCTUnwrap(DiscoveredHost(address: DiscoveredHost.usbAddress, fingerprint: identity, name: "Host"))
        let lan = try XCTUnwrap(DiscoveredHost(address: "192.168.1.2", fingerprint: identity, name: "Host"))
        let other = try XCTUnwrap(DiscoveredHost(address: wired.address, fingerprint: String(repeating: "b", count: 64),
                                                  name: "Other host"))
        var retries = ReconnectAttempts()
        let delays = (1...6).compactMap { _ in retries.recordFailure() }
        XCTAssertEqual(delays, [2, 4, 6, 8, 10, 10])
        XCTAssertNil(retries.recordFailure())
        XCTAssertFalse(retries.canRetry)

        retries.routesChanged(from: [lan], to: [lan, other], pairedFingerprint: identity)
        XCTAssertFalse(retries.canRetry)

        retries.routesChanged(from: [lan, other], to: [lan, wired], pairedFingerprint: identity)
        XCTAssertTrue(retries.canRetry)
        XCTAssertEqual(retries.routeIndex, 0)
        XCTAssertEqual(retries.recordFailure(), 2)
    }

    func testAcceptsTheHostsSessionLink() throws {
        let url = "http://192.168.240.1:48080/#" + String(repeating: "a", count: 64)
        let link = try ConnectionLink(" \(url)\n")
        XCTAssertEqual(link.urlString, url)
        XCTAssertEqual(link.host, "192.168.240.1")
        XCTAssertEqual(link.endpoint("offer").absoluteString, "http://192.168.240.1:48080/offer")
    }

    func testRejectsAnInvalidLinkOrNonLocalDestination() {
        let token = String(repeating: "a", count: 64)
        for url in [
            "http://192.168.240.1:48080/",
            "http://192.168.240.1:48080/#short",
            "http://192.168.240.1:48081/#\(token)",
            "http://8.8.8.8:48080/#\(token)",
            "http://sidepanel.local:48080/#\(token)",
            "http://user:pass@192.168.240.1:48080/#\(token)",
            "http://192.168.240.1:48080/offer#\(token)",
            "http://192.168.240.1:48080/?token=\(token)"
        ] {
            XCTAssertThrowsError(try ConnectionLink(url))
        }
    }

    func testOfferAndAnswerUseTheExistingHostProtocol() async throws {
        let client = try makeClient(token: "a")
        let offer = try await client.offer()
        XCTAssertEqual(offer.id, "test-peer")
        XCTAssertEqual(offer.type, "offer")
        XCTAssertEqual(offer.sdp, "v=0")
        try await client.answer(id: offer.id, sdp: "v=0")
    }

    func testOfferReportsWhenTheHostIsCreatingTheDisplay() async throws {
        let client = try makeClient(token: "c")
        let awaitingDisplay = expectation(description: "Host is creating the display")
        let offer = Task {
            try await client.offer {
                awaitingDisplay.fulfill()
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        do {
            _ = try await offer.value
            XCTFail("The attempt should be cancelled while the display is starting.")
        } catch is CancellationError {
            await fulfillment(of: [awaitingDisplay], timeout: 1)
        }
    }

    func testExpiredLinkReturnsARecoverableError() async throws {
        let client = try makeClient(token: "b")
        do {
            _ = try await client.offer()
            XCTFail("An expired link should fail.")
        } catch ConnectionError.expiredLink {
            // The user can replace the saved link from the host.
        }
    }

    private func makeClient(token: String) throws -> SidepanelSignaling {
        let link = try ConnectionLink("http://192.168.240.1:48080/#" + String(repeating: token, count: 64))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HostProtocol.self]
        return SidepanelSignaling(link: link, session: URLSession(configuration: configuration))
    }
}

private final class HostProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        XCTAssertEqual(request.url?.host, "192.168.240.1")
        XCTAssertNil(request.url?.fragment)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")

        let authorized = request.value(forHTTPHeaderField: "Authorization") ==
            "Bearer " + String(repeating: "a", count: 64)
        let response: (status: Int, data: Data)
        switch (authorized, request.url?.path) {
        case (true, "/offer"):
            response = (200, Data(#"{"id":"test-peer","type":"offer","sdp":"v=0"}"#.utf8))
        case (true, "/answer"):
            response = (204, Data())
        case (false, "/offer") where request.value(forHTTPHeaderField: "Authorization") ==
            "Bearer " + String(repeating: "c", count: 64):
            response = (425, Data())
        default:
            response = (401, Data())
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(
            url: request.url!, statusCode: response.status, httpVersion: nil, headerFields: nil
        )!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: response.data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
