# Sidepanel Viewer for iPad

A native SwiftUI viewer for the Sidepanel Omarchy host. It uses the host’s existing H.264 WebRTC stream and touch data channel over USB Ethernet or Wi-Fi. The iPad viewer is a separate project from the Linux host.

## Connect

1. Open Sidepanel once on Omarchy. If you want touch control, enable **Allow iPad touch** before connecting.
2. Open the iPad app, allow Local Network access, and tap **Pair** beside your computer. Compare the host ID and request reference on the iPad and Omarchy. Approve the request in the desktop window or quick tray.
3. Open the iPad app again to connect to the saved host. The paired iPad can start a display while the host is idle if the desktop allows viewer starts. Use **Connect automatically** to control this on the iPad.
4. Turn the iPad sideways for a full 4:3 view. Tap, drag, or scroll with two fingers. The display controls offer connection details and **Disconnect**.

The viewer lists each discovered computer once and prefers the default USB address when that route is available. After a successful connection it saves the verified host's LAN addresses, including when you first connect over USB. It checks those addresses if Bonjour is unavailable. If the host's address changes and the network blocks Bonjour, use **Add a host by IP or name**. Older hosts require an active display and use the original setup code. Use **Use a link or QR code** for the legacy viewer flow.

The iPad stores its verified host identity and pairing credential in Keychain. If the host revokes access or changes identity, compare the new host ID and approve a new request. Use **Forget paired computer** if you want to clear the saved host manually. Tapping **Disconnect** pauses automatic connection across app relaunches. Tap **Connect** beside the paired host or turn **Connect automatically** off and on to resume.

To measure a paired launch, start with the Omarchy host already idle, fully close the viewer, and reopen it without tapping any connection controls. Open **Display controls** and select **Copy connection details** once video arrives. The report records the viewer build, iPadOS version, media route, and milliseconds from when the app became active to its first decoded video frame. Manual connects and retries are labeled **Connection attempt**. Record unsuccessful launches too. A failed attempt followed by a successful retry is not a successful first-launch sample.

## Build

Open [SidepanelViewer.xcodeproj](SidepanelViewer.xcodeproj) in Xcode and use the **SidepanelViewer** scheme. The project targets iPadOS 17 or later and pins the [WebRTC Swift package](https://github.com/stasel/WebRTC/tree/158.0.0) at version 158.0.0.

The [GitHub Actions workflow](.github/workflows/build.yml) runs the shared tests on a hosted Mac and uploads both a simulator app and an unsigned device IPA.

For personal installation from Linux, download the **SidepanelViewer-device-unsigned** artifact and extract `SidepanelViewer.ipa`. Connect and unlock your iPad over USB, then choose **Import IPA** in iLoader and sign in with your Apple Account there. Follow the iPad prompts to trust your developer account and enable Developer Mode. Free Apple Account signing expires after seven days, so refresh the app or reinstall it before then. [iLoader instructions](https://github.com/nab138/iloader#how-to-use), [Apple Personal Team details](https://developer.apple.com/help/account/basics/about-your-developer-account/)

To install directly from Xcode, choose your development team and a unique bundle identifier. To use TestFlight, sign a device archive with your distribution certificate and provisioning profile and upload it to App Store Connect. [Apple distribution guide](https://developer.apple.com/documentation/xcode/distributing-your-app-for-beta-testing-and-releases)

The signaling and gesture tests also run on Linux:

```sh
swift test
```
