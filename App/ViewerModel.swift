import SwiftUI
import WebRTC

@MainActor
final class ViewerModel: ObservableObject {
    enum Status { case ready, connecting, playing }

    @Published private(set) var status: Status = .ready
    @Published private(set) var video: RTCVideoTrack?
    @Published private(set) var savedLink = SavedLink.load()
    @Published private(set) var pairedHost = SavedHost.load()
    @Published private(set) var availableHosts: [DiscoveredHost] = []
    @Published var message: String?

    private var peer: PeerSession?
    private var negotiation: Task<Void, Never>?
    private var deadline: Task<Void, Never>?
    private var reconnectGrace: Task<Void, Never>?
    private let discovery = HostDiscovery()
    private var discoveryTask: Task<Void, Never>?
    private var advertisedHosts: [DiscoveredHost] = []
    private var probedHosts: [DiscoveredHost] = []
    private var autoConnect = true
    private var pairingRequired = false

    func enterForeground() {
        guard discoveryTask == nil else { return }
        autoConnect = true
        discovery.start { [weak self] hosts in
            self?.advertisedHosts = hosts
            self?.refreshHosts()
        }
        discoveryTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.probeHosts()
                try? await Task.sleep(for: .seconds(4))
            }
        }
    }

    func enterBackground() {
        discoveryTask?.cancel()
        discoveryTask = nil
        discovery.stop()
        advertisedHosts = []
        probedHosts = []
        availableHosts = []
        disconnect()
    }

    private func probeHosts() async {
        guard status == .ready else { return }
        if let saved = pairedHost, advertisedHosts.contains(where: { $0.fingerprint == saved.fingerprint }) {
            probedHosts = []
            refreshHosts()
            return
        }
        if pairedHost == nil && !advertisedHosts.isEmpty { return }
        let saved = pairedHost
        let usbAddress = "192.168.240.1"
        async let usb = PairingClient.probe(address: usbAddress, name: "Sidepanel over USB")
        let previous = saved?.address == usbAddress ? nil : await PairingClient.probe(
            address: saved?.address ?? "", name: saved?.name ?? "Sidepanel"
        )
        let hosts = [await usb, previous].compactMap { $0 }
        guard !Task.isCancelled else { return }
        probedHosts = hosts
        refreshHosts()
    }

    private func refreshHosts() {
        var ids = Set<String>()
        availableHosts = (advertisedHosts + probedHosts).filter { ids.insert($0.id).inserted }
        if autoConnect, !pairingRequired, status == .ready, let pairedHost,
           let host = availableHosts.first(where: { $0.fingerprint == pairedHost.fingerprint }) {
            connect(to: host)
        }
    }

    func isPaired(_ host: DiscoveredHost) -> Bool {
        !pairingRequired && pairedHost?.fingerprint == host.fingerprint
    }

    func connect(to host: DiscoveredHost) {
        guard let pairedHost, isPaired(host) else { return }
        connect(PairingClient.signaling(for: host, credential: pairedHost.credential), paired: true) { [weak self] in
            let updated = PairedHost(host: host, credential: pairedHost.credential)
            SavedHost.store(updated)
            self?.pairedHost = updated
        }
    }

    func pair(with host: DiscoveredHost, code: String) {
        resetConnection()
        status = .connecting
        message = nil
        negotiation = Task { [weak self] in
            do {
                let paired = try await PairingClient.pair(with: host, code: code)
                guard !Task.isCancelled, let self else { return }
                guard SavedHost.store(paired) else {
                    self.fail(PairingClient.Failure.unavailable)
                    return
                }
                self.pairedHost = paired
                self.pairingRequired = false
                self.autoConnect = true
                self.connect(to: host)
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.fail(error)
            }
        }
    }

    func forgetHost() {
        disconnect()
        SavedHost.remove()
        pairedHost = nil
        pairingRequired = false
        message = nil
    }

    func connect(_ input: String) {
        do {
            connect(try ConnectionLink(input))
        } catch {
            message = error.localizedDescription
        }
    }

    func connect(_ link: ConnectionLink) {
        autoConnect = false
        connect(SidepanelSignaling(link: link), paired: false) { [weak self] in
            SavedLink.store(link)
            self?.savedLink = link
        }
    }

    private func connect(_ signaling: SidepanelSignaling, paired: Bool, onReady: @escaping () -> Void) {
        resetConnection()
        status = .connecting
        message = nil

        let session = PeerSession()
        peer = session
        session.onVideo = { [weak self, weak session] video in
            guard let self, let session, self.peer === session else { return }
            self.video = video
            self.showVideoIfReady(for: session, onReady: onReady)
        }
        session.onStateChange = { [weak self, weak session] state in
            guard let self, let session, self.peer === session else { return }
            self.reconnectGrace?.cancel()
            switch state {
            case .connected:
                self.showVideoIfReady(for: session, onReady: onReady)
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
                try await session.start(using: signaling)
            } catch {
                guard !Task.isCancelled, let self, self.peer === session else { return }
                if paired, let failure = error as? ConnectionError, case .expiredLink = failure {
                    self.pairingRequired = true
                    self.resetConnection()
                    self.message = "Pair this iPad again using the setup code on Omarchy."
                } else {
                    self.fail(error)
                }
            }
        }

        deadline = Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            guard !Task.isCancelled, let self, self.peer === session, self.status == .connecting else { return }
            self.fail(ConnectionError.timedOut)
        }
    }

    func disconnect() {
        autoConnect = false
        resetConnection()
    }

    private func resetConnection() {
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

    private func showVideoIfReady(for session: PeerSession, onReady: () -> Void) {
        guard status == .connecting, session.state == .connected, video != nil else { return }
        deadline?.cancel()
        onReady()
        status = .playing
    }

    private func fail(_ error: Error) {
        resetConnection()
        message = ((error as? LocalizedError) ?? ConnectionError.videoUnavailable).localizedDescription
    }
}
