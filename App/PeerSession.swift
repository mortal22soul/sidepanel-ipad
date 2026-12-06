import Foundation
@preconcurrency import WebRTC

@MainActor
final class PeerSession: NSObject {
    enum NegotiationPhase { case awaitingDisplay, negotiatingMedia }

    private static let factory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        return RTCPeerConnectionFactory(
            encoderFactory: RTCDefaultVideoEncoderFactory(),
            decoderFactory: RTCDefaultVideoDecoderFactory()
        )
    }()

    private var connection: RTCPeerConnection?
    private var touchChannel: RTCDataChannel?
    private var signaling: SidepanelSignaling?
    private var offerID: String?
    var onStateChange: ((RTCPeerConnectionState) -> Void)?
    var onVideo: ((RTCVideoTrack) -> Void)?

    func start(using signaling: SidepanelSignaling, onPhase: @MainActor (NegotiationPhase) -> Void) async throws {
        let configuration = RTCConfiguration()
        configuration.sdpSemantics = .unifiedPlan
        configuration.iceServers = []

        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        guard let peer = Self.factory.peerConnection(with: configuration, constraints: constraints, delegate: self) else {
            throw ConnectionError.videoUnavailable
        }
        connection = peer

        let offer = try await signaling.offer { onPhase(.awaitingDisplay) }
        if Task.isCancelled {
            await signaling.release(id: offer.id)
            throw CancellationError()
        }
        self.signaling = signaling
        offerID = offer.id
        onPhase(.negotiatingMedia)
        let remote = RTCSessionDescription(type: .offer, sdp: offer.sdp)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            peer.setRemoteDescription(remote) { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            }
        }

        if let video = peer.receivers.compactMap({ $0.track as? RTCVideoTrack }).first {
            onVideo?(video)
        }

        try Task.checkCancellation()
        let answer: RTCSessionDescription = try await withCheckedThrowingContinuation { continuation in
            peer.answer(for: constraints) { answer, error in
                if let answer { continuation.resume(returning: answer) }
                else { continuation.resume(throwing: error ?? ConnectionError.videoUnavailable) }
            }
        }

        try Task.checkCancellation()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            peer.setLocalDescription(answer) { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            }
        }

        // Sidepanel exchanges complete SDP messages without a trickle-ICE endpoint.
        let deadline = ContinuousClock.now + .milliseconds(2500)
        while peer.iceGatheringState != .complete, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        try Task.checkCancellation()
        guard let local = peer.localDescription else { throw ConnectionError.videoUnavailable }
        try await signaling.answer(id: offer.id, sdp: local.sdp)
    }

    var state: RTCPeerConnectionState? { connection?.connectionState }

    func selectedRoute() async -> SidepanelRoute? {
        guard let signaling, let offerID else { return nil }
        return await signaling.route(id: offerID)
    }

    func videoDiagnostics() async -> [String] {
        guard let connection else { return [] }
        return await withCheckedContinuation { continuation in
            connection.statistics { report in
                let stats = report.statistics
                guard let video = stats.values.first(where: {
                    $0.type == "inbound-rtp" && $0.values["kind"] as? String == "video"
                }) else {
                    continuation.resume(returning: [])
                    return
                }
                let values = video.values
                var details: [String] = []
                if let width = values["frameWidth"] as? NSNumber, let height = values["frameHeight"] as? NSNumber {
                    details.append("Video: \(width.intValue) × \(height.intValue)")
                }
                if let codecID = values["codecId"] as? String, let codec = stats[codecID]?.values["mimeType"] as? String {
                    details.append("Codec: \(codec)")
                }
                if let fps = values["framesPerSecond"] as? NSNumber {
                    details.append(String(format: "Decoded fps: %.1f", fps.doubleValue))
                }
                continuation.resume(returning: details)
            }
        }
    }

    func send(_ packet: TouchPacket) {
        guard let channel = touchChannel, channel.readyState == .open else { return }
        if packet.kind == .move, channel.bufferedAmount > 1024 { return }
        if let data = try? JSONEncoder().encode(packet) {
            channel.sendData(RTCDataBuffer(data: data, isBinary: false))
        }
    }

    func close() {
        if let signaling, let offerID {
            Task { await signaling.release(id: offerID) }
        }
        signaling = nil
        offerID = nil
        send(TouchPacket(.cancel))
        touchChannel?.close()
        touchChannel = nil
        connection?.close()
        connection = nil
    }
}

extension PeerSession: RTCPeerConnectionDelegate {
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    nonisolated func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}

    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {
        guard let video = stream.videoTracks.first else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.connection === peerConnection else { return }
            self.onVideo?(video)
        }
    }

    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didAdd receiver: RTCRtpReceiver, streams: [RTCMediaStream]) {
        guard let video = receiver.track as? RTCVideoTrack else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.connection === peerConnection else { return }
            self.onVideo?(video)
        }
    }

    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {
        guard dataChannel.label == "sidepanel-touch" else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.connection === peerConnection else { return }
            self.touchChannel = dataChannel
        }
    }

    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCPeerConnectionState) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.connection === peerConnection else { return }
            self.onStateChange?(newState)
        }
    }
}
