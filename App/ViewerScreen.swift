import AVFoundation
import SwiftUI
import VisionKit

struct ViewerScreen: View {
    @ObservedObject var viewer: ViewerModel
    @State private var linkText = ""
    @State private var showingScanner = false
    @State private var selectedHost: DiscoveredHost?
    @State private var setupCode = ""
    @State private var hostAddress = ""

    var body: some View {
        Group {
            if let track = viewer.video {
                VideoSurface(track: track, send: viewer.send) { viewer.firstFrame(for: track) }
                    .ignoresSafeArea()
                    .overlay(alignment: .topTrailing) {
                        Menu {
                            Text(viewer.connectionDetails)
                            Button("Copy connection details", systemImage: "doc.on.doc") {
                                Task { UIPasteboard.general.string = await viewer.copyableDiagnostics() }
                            }
                            Button("Disconnect", systemImage: "xmark") { viewer.disconnect() }
                        } label: {
                            Label("Display controls", systemImage: "ellipsis.circle.fill")
                                .labelStyle(.iconOnly)
                                .font(.title)
                                .foregroundStyle(.white)
                                .padding()
                        }
                    }
                    .overlay {
                        if viewer.status == .connecting {
                            ProgressView(viewer.connectionDetails)
                                .padding()
                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                        }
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
                        ProgressView(viewer.connectionDetails)
                        Spacer()
                        Button("Cancel") { viewer.disconnect() }
                    }
                    if let approval = viewer.approval {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Approve this iPad in Sidepanel on Omarchy only if both values match.")
                            Text("Host ID: \(approval.code)").monospaced()
                            Text("Request: \(approval.reference)").monospaced()
                        }
                        .accessibilityElement(children: .combine)
                    }
                } else {
                    nearbyDisplays
                    DisclosureGroup("Add a host by IP or name") {
                        TextField("Host address", text: $hostAddress)
                            .textFieldStyle(.roundedBorder)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .onSubmit { viewer.addHost(hostAddress) }
                        Button("Find host") { viewer.addHost(hostAddress) }
                            .disabled(hostAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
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
            if viewer.discoveryFailure == .permissionDenied {
                Text("Allow Local Network access in Settings to find or connect to Sidepanel.")
                    .foregroundStyle(.orange)
            } else if viewer.discoveryFailure == .unavailable, !viewer.availableHosts.contains(where: \.isUSB) {
                Text("Automatic discovery is unavailable. Add your host by IP or hostname.")
                    .foregroundStyle(.secondary)
            } else if viewer.availableHosts.isEmpty {
                Text("Looking for Sidepanel hosts. If your host is missing, add its IP or hostname.")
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
                        } else if host.version >= 2 {
                            viewer.pair(with: host)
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
                Toggle("Connect automatically", isOn: Binding(
                    get: { viewer.autoConnectPreference }, set: viewer.setAutoConnect))
                if viewer.autoConnectPreference && viewer.autoConnectPaused {
                    Text("Automatic connection is paused. Tap Connect to resume.")
                        .foregroundStyle(.secondary)
                }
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
