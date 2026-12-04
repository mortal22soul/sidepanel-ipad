# Sidepanel Viewer for iPad

A native SwiftUI viewer for the Sidepanel Omarchy host. It uses the host’s existing H.264 WebRTC stream and touch data channel over USB Ethernet or Wi-Fi. The iPad viewer is a separate project from the Linux host.

## Connect

1. Start a display in Sidepanel on Omarchy. Select **USB Ethernet** for the wired iPad or your LAN interface for Wi-Fi. Enable **Allow iPad touch** on the host if you want to control the display.
2. In the iPad app, scan the host QR code or paste the complete link from **Copy link**. The app saves the successful session link in the iPad Keychain for reconnecting while that display is active. After **Stop display** or a host restart, use the new link.
3. Turn the iPad sideways for a full 4:3 view. Tap to click, drag with one finger, and scroll with two fingers. Use the on-screen disconnect button to return to the host picker.

This version uses the host’s current session authorization. A remembered device that can connect after a host restart requires a host pairing feature. Signaling uses local HTTP as in the Safari viewer. Use the private USB link or a trusted LAN.

## Build

Open [SidepanelViewer.xcodeproj](SidepanelViewer.xcodeproj) in Xcode and use the **SidepanelViewer** scheme. The project targets iPadOS 17 or later and pins the [WebRTC Swift package](https://github.com/stasel/WebRTC/tree/158.0.0) at version 158.0.0.

The [GitHub Actions workflow](.github/workflows/build.yml) runs the shared tests and builds an unsigned simulator app on a hosted Mac. The workflow can run from a GitHub repository even when development happens on Omarchy.

To run on a physical iPad, choose your development team and a unique bundle identifier in Xcode. For cloud delivery, sign a device archive using your Apple certificate and provisioning profile, then upload it to App Store Connect for TestFlight. [GitHub code signing guide](https://docs.github.com/en/actions/how-tos/deploy/deploy-to-third-party-platforms/sign-xcode-applications), [Apple distribution guide](https://developer.apple.com/documentation/xcode/distributing-your-app-for-beta-testing-and-releases)

The signaling and gesture tests also run on Linux:

```sh
swift test
```
