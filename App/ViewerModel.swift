import SwiftUI
import WebRTC

@MainActor
final class ViewerModel: ObservableObject {
    enum Status { case ready, connecting, playing }

    @Published private(set) var status: Status = .ready
    @Published private(set) var video: RTCVideoTrack?
    @Published private(set) var savedLink = SavedLink.load()
    @Published var message: String?

    private var peer: PeerSession?
    private var negotiation: Task<Void, Never>?
    private var deadline: Task<Void, Never>?
    private var reconnectGrace: Task<Void, Never>?

    func connect(_ input: String) {
        do {
            connect(try ConnectionLink(input))
        } catch {
            message = error.localizedDescription
        }
    }

    func connect(_ link: ConnectionLink) {
        disconnect()
        status = .connecting
        message = nil

        let session = PeerSession()
        peer = session
        session.onVideo = { [weak self, weak session] video in
            guard let self, let session, self.peer === session else { return }
            self.video = video
            self.showVideoIfReady(for: session, link: link)
        }
        session.onStateChange = { [weak self, weak session] state in
            guard let self, let session, self.peer === session else { return }
            self.reconnectGrace?.cancel()
            switch state {
            case .connected:
                self.showVideoIfReady(for: session, link: link)
            case .disconnected:
                self.reconnectGrace = Task { [weak self, weak session] in
                    try? await Task.sleep(for: .seconds(5))
                    guard !Task.isCancelled, let self, let session, self.peer === session else { return }
                    self.fail(ConnectionError.peerDisconnected)
                }
            case .failed, .closed:
                self.fail(ConnectionError.peerDisconnected)
            default:
                break
            }
        }

        negotiation = Task { [weak self] in
            do {
                try await session.start(using: SidepanelSignaling(link: link))
            } catch {
                guard !Task.isCancelled, let self, self.peer === session else { return }
                self.fail(error)
            }
        }

        deadline = Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            guard !Task.isCancelled, let self, self.peer === session, self.status == .connecting else { return }
            self.fail(ConnectionError.timedOut)
        }
    }

    func disconnect() {
        negotiation?.cancel()
        deadline?.cancel()
        reconnectGrace?.cancel()
        let oldPeer = peer
        peer = nil
        oldPeer?.close()
        video = nil
        status = .ready
    }

    func forgetLink() {
        SavedLink.remove()
        savedLink = nil
    }

    func send(_ packet: TouchPacket) {
        peer?.send(packet)
    }

    private func showVideoIfReady(for session: PeerSession, link: ConnectionLink) {
        guard status == .connecting, session.state == .connected, video != nil else { return }
        deadline?.cancel()
        SavedLink.store(link)
        savedLink = link
        status = .playing
    }

    private func fail(_ error: Error) {
        disconnect()
        message = (error as? ConnectionError ?? .videoUnavailable).localizedDescription
    }
}
