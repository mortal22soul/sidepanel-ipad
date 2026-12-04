# Sidepanel Viewer for iPad

A native SwiftUI viewer for the Sidepanel Omarchy host. It uses the host’s existing H.264 WebRTC stream and touch data channel over USB Ethernet or Wi-Fi. The iPad viewer is a separate project from the Linux host.

## Connect

1. Start a display in Sidepanel on Omarchy. Select **USB Ethernet** for the wired iPad or your LAN interface for Wi-Fi. Enable **Allow iPad touch** on the host if you want to control the display.
2. Open the iPad app, allow Local Network access, and tap **Pair** beside the discovered host. Enter the setup code from the Omarchy app or quick tray. The iPad saves the host identity and pairing credential in its Keychain. On later sessions, opening the app connects automatically when the host display is active.
3. Turn the iPad sideways for a full 4:3 view. Tap to click, drag with one finger, and scroll with two fingers. Use the on-screen disconnect button to return to the host picker.

The host publishes active sessions with Bonjour. The app also checks the default USB address and the last known address of the paired computer. Use **Use a link or QR code** with older hosts. Those links work for one session at a time.

## Build

Open [SidepanelViewer.xcodeproj](SidepanelViewer.xcodeproj) in Xcode and use the **SidepanelViewer** scheme. The project targets iPadOS 17 or later and pins the [WebRTC Swift package](https://github.com/stasel/WebRTC/tree/158.0.0) at version 158.0.0.

The [GitHub Actions workflow](.github/workflows/build.yml) runs the shared tests on a hosted Mac and uploads both a simulator app and an unsigned device IPA.

For personal installation from Linux, download the **SidepanelViewer-device-unsigned** artifact and extract `SidepanelViewer.ipa`. Connect and unlock your iPad over USB, then choose **Import IPA** in iLoader and sign in with your Apple Account there. Follow the iPad prompts to trust your developer account and enable Developer Mode. Free Apple Account signing expires after seven days, so refresh the app or reinstall it before then. [iLoader instructions](https://github.com/nab138/iloader#how-to-use), [Apple Personal Team details](https://developer.apple.com/help/account/basics/about-your-developer-account/)

To install directly from Xcode, choose your development team and a unique bundle identifier. To use TestFlight, sign a device archive with your distribution certificate and provisioning profile and upload it to App Store Connect. [Apple distribution guide](https://developer.apple.com/documentation/xcode/distributing-your-app-for-beta-testing-and-releases)

The signaling and gesture tests also run on Linux:

```sh
swift test
```
