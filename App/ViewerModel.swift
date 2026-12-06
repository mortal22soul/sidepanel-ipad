import OSLog
import SwiftUI
import UIKit
import WebRTC

@MainActor
final class ViewerModel: ObservableObject {
    enum Status { case ready, connecting, playing }
    private static let playbackLog = Logger(subsystem: "org.sidepanel.viewer", category: "Playback")

    @Published private(set) var status: Status = .ready
    @Published private(set) var video: RTCVideoTrack?
    @Published private(set) var savedLink = SavedLink.load()
    @Published private(set) var pairedHost = SavedHost.load()
    @Published private(set) var availableHosts: [DiscoveredHost] = []
    @Published var message: String?
    @Published private(set) var approval: PairingClient.Approval?
    @Published private(set) var discoveryFailure: HostDiscovery.Failure?
    @Published private(set) var connectionDetails = ""
    @Published private(set) var autoConnectPreference = UserDefaults.standard.object(forKey: "autoConnect") as? Bool ?? true
    @Published private(set) var autoConnectPaused = UserDefaults.standard.bool(forKey: "autoConnectPaused") {
        didSet { UserDefaults.standard.set(autoConnectPaused, forKey: "autoConnectPaused") }
    }

    private var peer: PeerSession?
    private var negotiation: Task<Void, Never>?
    private var deadline: Task<Void, Never>?
    private var reconnectGrace: Task<Void, Never>?
    private let discovery = HostDiscovery()
    private var discoveryTask: Task<Void, Never>?
    private var advertisedHosts: [DiscoveredHost] = []
    private var probedHosts: [DiscoveredHost] = []
    private var finishedFirstUSBProbe = false
    private var userPaused = false
    private var reconnectTask: Task<Void, Never>?
    private var reconnectAttempts = ReconnectAttempts()
    private var routes: [DiscoveredHost] = []
    private var manualHosts: [DiscoveredHost] = []
    private var selectedRoute: DiscoveredHost?
    private var readyAction: (() -> Void)?
    private var receivedFrame = false
    private var foregroundAt: ContinuousClock.Instant?
    private var measurementStart: ContinuousClock.Instant?
    private var firstFrameMilliseconds: Int64?
    private var timingScope = "Connection attempt"
    private var pairingRequired = false
    private var allowsAutomaticConnection: Bool {
        autoConnectPreference && !autoConnectPaused && !userPaused
    }

    func enterForeground() {
        guard discoveryTask == nil else { return }
        foregroundAt = .now
        finishedFirstUSBProbe = false
        reconnectAttempts.reset()
        discovery.start { [weak self] hosts in
            guard let self else { return }
            let lan = hosts.filter { !$0.isUSB }
            self.reconnectAttempts.routesChanged(from: self.advertisedHosts, to: lan,
                                                 pairedFingerprint: self.pairedHost?.fingerprint)
            self.advertisedHosts = lan
            self.refreshHosts()
        } onFailure: { [weak self] failure in
            self?.discoveryFailure = failure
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
        discoveryFailure = nil
        advertisedHosts = []
        probedHosts = []
        availableHosts = []
        reconnectTask?.cancel()
        reconnectTask = nil
        resetConnection()
    }

    private func probeHosts() async {
        guard status == .ready else { return }
        let saved = pairedHost
        // Give the directly connected host time to respond before starting a LAN session.
        async let usb = PairingClient.probe(address: DiscoveredHost.usbAddress, name: "Sidepanel over USB", timeout: 0.75)
        async let previous = PairingClient.probeLAN(for: saved)
        let wired = await usb
        guard !Task.isCancelled else { return }
        // Bonjour may report Wi-Fi before the directly attached host responds.
        // Publish the bounded USB probe first without waiting for the saved LAN address.
        finishedFirstUSBProbe = true
        updateProbedHosts([wired].compactMap { $0 } + probedHosts.filter { !$0.isUSB })

        let lan = await previous
        guard !Task.isCancelled else { return }
        updateProbedHosts([wired].compactMap { $0 } + lan)
    }

    private func updateProbedHosts(_ hosts: [DiscoveredHost]) {
        // A returning cable or LAN address starts a new retry budget after an outage.
        reconnectAttempts.routesChanged(from: probedHosts, to: hosts, pairedFingerprint: pairedHost?.fingerprint)
        probedHosts = hosts
        refreshHosts()
    }

    private func refreshHosts() {
        var addresses = Set<String>()
        let candidates = probedHosts + advertisedHosts + manualHosts
        routes = (candidates.filter(\.isUSB) + candidates.filter { !$0.isUSB }).filter {
            addresses.insert($0.fingerprint + "@" + $0.address).inserted
        }
        var ids = Set<String>()
        availableHosts = routes.filter { ids.insert($0.fingerprint).inserted }
        tryAutoConnect()
    }

    private func tryAutoConnect() {
        guard discoveryTask != nil, finishedFirstUSBProbe, allowsAutomaticConnection, !pairingRequired,
              status == .ready, reconnectTask == nil, reconnectAttempts.canRetry, let pairedHost else { return }
        let candidates = routes.filter { $0.fingerprint == pairedHost.fingerprint }
        guard !candidates.isEmpty else { return }
        let launch = foregroundAt
        foregroundAt = nil
        connectRoute(candidates[reconnectAttempts.routeIndex % candidates.count], launch: launch)
    }

    func setAutoConnect(_ enabled: Bool) {
        autoConnectPreference = enabled
        UserDefaults.standard.set(enabled, forKey: "autoConnect")
        if enabled {
            autoConnectPaused = false
            userPaused = false
            reconnectAttempts.reset()
            tryAutoConnect()
        }
    }

    func addHost(_ address: String) {
        guard status == .ready else { return }
        userPaused = true
        status = .connecting
        connectionDetails = "Looking up the host…"
        message = nil
        negotiation = Task { [weak self] in
            let addresses = await PairingClient.resolve(address)
            for candidate in addresses {
                let host = await PairingClient.probe(address: candidate, name: "Sidepanel")
                guard !Task.isCancelled, let self else { return }
                if let host {
                    self.manualHosts.removeAll { $0.address == candidate }
                    self.manualHosts.append(host)
                    self.status = .ready
                    self.refreshHosts()
                    return
                }
            }
            guard !Task.isCancelled, let self else { return }
            self.fail(PairingClient.Failure.unreachable)
        }
    }

    func isPaired(_ host: DiscoveredHost) -> Bool {
        !pairingRequired && pairedHost?.fingerprint == host.fingerprint
    }

    func connect(to host: DiscoveredHost) {
        autoConnectPaused = false
        userPaused = false
        reconnectAttempts.reset()
        reconnectTask?.cancel()
        reconnectTask = nil
        connectRoute(host)
    }

    private func connectRoute(_ host: DiscoveredHost, launch: ContinuousClock.Instant? = nil) {
        guard let pairedHost, isPaired(host) else { return }
        connect(PairingClient.signaling(for: host, credential: pairedHost.credential), host: host, launch: launch) { [weak self] in
            let updated = PairedHost(host: host, credential: pairedHost.credential,
                                     lastLANAddress: pairedHost.lastLANAddress, advertisedLANAddresses: pairedHost.lanAddresses)
            SavedHost.store(updated)
            self?.pairedHost = updated
        }
    }

    func pair(with host: DiscoveredHost, code: String? = nil) {
        resetConnection()
        status = .connecting
        connectionDetails = "Requesting approval…"
        message = nil
        negotiation = Task { [weak self] in
            do {
                let paired: PairedHost
                if let code {
                    paired = try await PairingClient.pair(with: host, code: code)
                } else {
                    paired = try await PairingClient.approve(with: host, deviceName: UIDevice.current.model) { [weak self] in self?.approval = $0 }
                }
                guard !Task.isCancelled, let self else { return }
                guard SavedHost.store(paired) else {
                    self.fail(PairingClient.Failure.unavailable)
                    return
                }
                self.pairedHost = paired
                self.pairingRequired = false
                self.connect(to: host)
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.fail(error)
            }
        }
    }

    func forgetHost() {
        disconnect()
        autoConnectPaused = false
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
        userPaused = true
        connect(SidepanelSignaling(link: link), host: nil) { [weak self] in
            SavedLink.store(link)
            self?.savedLink = link
        }
    }

    private func connect(_ signaling: SidepanelSignaling, host: DiscoveredHost?,
                         launch: ContinuousClock.Instant? = nil, onReady: @escaping () -> Void) {
        resetConnection()
        status = .connecting
        message = nil

        foregroundAt = nil
        measurementStart = launch ?? .now
        timingScope = launch == nil ? "Connection attempt" : "App became active"
        selectedRoute = host
        connectionDetails = "Negotiating video…"
        readyAction = onReady
        let session = PeerSession()
        peer = session
        session.onVideo = { [weak self, weak session] video in
            guard let self, let session, self.peer === session else { return }
            self.video = video
            self.showVideoIfReady(for: session)
        }
        session.onStateChange = { [weak self, weak session] state in
            guard let self, let session, self.peer === session else { return }
            self.reconnectGrace?.cancel()
            switch state {
            case .connected:
                if self.status == .connecting {
                    self.connectionDetails = "Waiting for the first frame…"
                    self.showVideoIfReady(for: session)
                }
            case .disconnected:
                self.reconnectGrace = Task { [weak self, weak session] in
                    try? await Task.sleep(for: .seconds(5))
                    guard !Task.isCancelled, let self, let session, self.peer === session else { return }
                    self.fail(ConnectionError.peerDisconnected, retry: host != nil)
                }
            case .failed, .closed:
                self.fail(ConnectionError.peerDisconnected, retry: host != nil)
            default:
                break
            }
        }

        negotiation = Task { [weak self] in
            do {
                try await session.start(using: signaling) { phase in
                    guard let self, self.peer === session else { return }
                    switch phase {
                    case .awaitingDisplay:
                        self.connectionDetails = "Waiting for Omarchy to create the display…"
                    case .negotiatingMedia:
                        self.connectionDetails = "Negotiating video…"
                    }
                }
            } catch {
                guard !Task.isCancelled, let self, self.peer === session else { return }
                if host != nil, let failure = error as? ConnectionError, case .expiredLink = failure {
                    self.pairingRequired = true
                    self.resetConnection()
                    self.message = "This iPad is no longer authorized. Pair again on Omarchy."
                } else {
                    let retry: Bool
                    switch error as? ConnectionError {
                    case .hostStartsDisabled, .hostFailure:
                        self.userPaused = true
                        retry = false
                    default:
                        retry = host != nil
                    }
                    self.fail(error, retry: retry)
                }
            }
        }

        deadline = Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            guard !Task.isCancelled, let self, self.peer === session, self.status == .connecting else { return }
            self.fail(ConnectionError.timedOut, retry: host != nil)
        }
    }

    func disconnect() {
        if status == .playing || selectedRoute != nil {
            autoConnectPaused = true
        }
        userPaused = true
        reconnectTask?.cancel()
        reconnectTask = nil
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
        receivedFrame = false
        measurementStart = nil
        firstFrameMilliseconds = nil
        readyAction = nil
        approval = nil
        selectedRoute = nil
        status = .ready
    }

    func forgetLink() {
        SavedLink.remove()
        savedLink = nil
    }

    func send(_ packet: TouchPacket) {
        peer?.send(packet)
    }

    func firstFrame(for track: RTCVideoTrack) {
        guard video === track, let peer, status == .connecting else { return }
        if let measurementStart {
            let parts = measurementStart.duration(to: .now).components
            let elapsed = parts.seconds * 1000 + parts.attoseconds / 1_000_000_000_000_000
            firstFrameMilliseconds = elapsed
            Self.playbackLog.info("First decoded frame: \(elapsed, privacy: .public) ms (\(self.timingScope, privacy: .public))")
            self.measurementStart = nil
        }
        receivedFrame = true
        showVideoIfReady(for: peer)
    }

    private func showVideoIfReady(for session: PeerSession) {
        guard status == .connecting, session.state == .connected, receivedFrame else { return }
        deadline?.cancel()
        readyAction?()
        readyAction = nil
        reconnectAttempts.reset()
        if let host = selectedRoute {
            connectionDetails = "Host · " + host.address
            Task { [weak self, weak session] in
                guard let session, let route = await session.selectedRoute(),
                      let self, self.peer === session else { return }
                if let paired = self.pairedHost, let addresses = route.lanAddresses {
                    let updated = PairedHost(host: host, credential: paired.credential,
                                             lastLANAddress: paired.lastLANAddress, advertisedLANAddresses: addresses)
                    if SavedHost.store(updated) { self.pairedHost = updated }
                }
                guard !route.address.isEmpty else { return }
                let transport = route.transport.isEmpty ? "Media route" : route.transport
                self.connectionDetails += "\n" + transport + " · " + route.address
            }
        } else {
            connectionDetails = "Browser-link session"
        }
        status = .playing
    }

    func copyableDiagnostics() async -> String {
        guard let peer else { return "Sidepanel viewer · idle" }
        let bundle = Bundle.main
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
        var lines = ["Sidepanel Viewer \(version) (\(build))", "iPadOS \(UIDevice.current.systemVersion)",
                     status == .playing ? "Session: displaying video" : "Session: connecting", connectionDetails]
        if let firstFrameMilliseconds {
            lines.append("First decoded frame: \(firstFrameMilliseconds) ms (\(timingScope))")
        }
        let video = await peer.videoDiagnostics()
        return (lines + video).joined(separator: "\n")
    }

    private func fail(_ error: Error, retry: Bool = false) {
        resetConnection()
        message = ((error as? LocalizedError) ?? ConnectionError.videoUnavailable).localizedDescription
        guard retry, allowsAutomaticConnection, discoveryTask != nil,
              let delay = reconnectAttempts.recordFailure() else { return }
        reconnectTask?.cancel()
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.reconnectTask = nil
            self.tryAutoConnect()
        }
    }
}
