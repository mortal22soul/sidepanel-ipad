import AVFoundation
import SwiftUI
import VisionKit

struct ViewerScreen: View {
    @ObservedObject var viewer: ViewerModel
    @State private var linkText = ""
    @State private var showingScanner = false
    @State private var selectedHost: DiscoveredHost?
    @State private var setupCode = ""

    var body: some View {
        Group {
            if viewer.status == .playing, let track = viewer.video {
                VideoSurface(track: track, send: viewer.send)
                    .ignoresSafeArea()
                    .overlay(alignment: .topTrailing) {
                        Button("Disconnect", systemImage: "xmark") { viewer.disconnect() }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderedProminent)
                            .tint(.black.opacity(0.70))
                            .foregroundStyle(.white)
                            .padding()
                    }
                    .statusBarHidden()
            } else {
                connectionScreen
            }
        }
        .preferredColorScheme(.dark)
        .sheet(item: $selectedHost) { host in
            NavigationStack {
                Form {
                    Section {
                        TextField("Setup code", text: $setupCode)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .privacySensitive()
                        Button("Pair and connect") {
                            let code = setupCode
                            selectedHost = nil
                            setupCode = ""
                            viewer.pair(with: host, code: code)
                        }
                        .disabled(SetupCode(setupCode) == nil)
                    } footer: {
                        Text("Enter the iPad app setup code from Sidepanel on Omarchy.")
                    }
                }
                .navigationTitle(host.name)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { selectedHost = nil }
                    }
                }
            }
        }
        .sheet(isPresented: $showingScanner) {
            NavigationStack {
                LinkScanner { link in
                    showingScanner = false
                    linkText = ""
                    viewer.connect(link)
                } onFailure: {
                    showingScanner = false
                    viewer.message = "The camera is unavailable. Paste the Sidepanel link to connect."
                }
                .ignoresSafeArea()
                .navigationTitle("Scan Sidepanel QR")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { showingScanner = false }
                    }
                }
            }
        }
    }

    private var connectionScreen: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    Image(systemName: "rectangle.on.rectangle")
                        .font(.system(size: 30, weight: .medium))
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                    Text("Sidepanel")
                        .font(.largeTitle.bold())
                    Text("Extend your Omarchy desktop to this iPad.")
                        .foregroundStyle(.secondary)
                }

                if viewer.status == .connecting {
                    HStack(spacing: 14) {
                        ProgressView("Connecting…")
                        Spacer()
                        Button("Cancel") { viewer.disconnect() }
                    }
                } else {
                    nearbyDisplays
                    DisclosureGroup("Use a link or QR code") {
                        legacyConnection
                            .padding(.top, 8)
                    }
                }

                if let message = viewer.message {
                    Label(message, systemImage: "exclamationmark.circle")
                        .foregroundStyle(.orange)
                        .accessibilityIdentifier("connection-error")
                }
            }
            .frame(maxWidth: 460, alignment: .leading)
            .padding(32)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color(uiColor: .systemGroupedBackground))
    }

    private var nearbyDisplays: some View {
        VStack(alignment: .leading, spacing: 12) {
            if viewer.availableHosts.isEmpty {
                Text("Looking for an active Sidepanel display…")
                    .foregroundStyle(.secondary)
            }
            ForEach(viewer.availableHosts) { host in
                HStack {
                    VStack(alignment: .leading) {
                        Text(host.name).font(.headline)
                        Text(host.address).font(.system(.callout, design: .monospaced)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(viewer.isPaired(host) ? "Connect" : "Pair") {
                        if viewer.isPaired(host) {
                            viewer.connect(to: host)
                        } else {
                            setupCode = ""
                            selectedHost = host
                        }
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(16)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
            if viewer.pairedHost != nil {
                Button("Forget paired computer") { viewer.forgetHost() }
                    .font(.callout)
            }
        }
    }

    private var legacyConnection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let savedLink = viewer.savedLink {
                VStack(alignment: .leading, spacing: 10) {
                    Text(savedLink.host)
                        .font(.system(.callout, design: .monospaced))
                        .foregroundStyle(.secondary)
                    HStack {
                        Button("Reconnect", systemImage: "arrow.right") {
                            viewer.connect(savedLink)
                        }
                        .buttonStyle(.borderedProminent)
                        Spacer()
                        Button("Forget link") { viewer.forgetLink() }
                    }
                }
                .padding(16)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }

            VStack(alignment: .leading, spacing: 12) {
                Text("Connection link").font(.headline)
                TextField("Paste the link from Sidepanel", text: $linkText)
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .privacySensitive()
                    .onSubmit(connectEnteredLink)

                HStack {
                    PasteButton(payloadType: String.self) { items in
                        if let text = items.first { linkText = text }
                    }
                    .buttonBorderShape(.capsule)
                    Spacer()
                    Button("Connect", action: connectEnteredLink)
                        .buttonStyle(.borderedProminent)
                        .disabled(linkText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if DataScannerViewController.isSupported {
                    Button("Scan QR code", systemImage: "qrcode.viewfinder", action: openScanner)
                        .buttonStyle(.bordered)
                }
            }
        }
    }

    private func connectEnteredLink() {
        viewer.connect(linkText)
        if viewer.status == .connecting { linkText = "" }
    }

    private func openScanner() {
        Task {
            guard await AVCaptureDevice.requestAccess(for: .video), DataScannerViewController.isAvailable else {
                viewer.message = "Allow camera access in Settings or paste the Sidepanel link."
                return
            }
            showingScanner = true
        }
    }
}
