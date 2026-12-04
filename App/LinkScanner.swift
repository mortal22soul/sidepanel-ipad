import SwiftUI
import VisionKit

struct LinkScanner: UIViewControllerRepresentable {
    let onLink: (ConnectionLink) -> Void
    let onFailure: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onLink: onLink, onFailure: onFailure)
    }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])],
            qualityLevel: .balanced,
            recognizesMultipleItems: false,
            isHighlightingEnabled: true
        )
        scanner.delegate = context.coordinator
        do {
            try scanner.startScanning()
        } catch {
            // Finish the SwiftUI presentation before changing its state.
            Task { @MainActor in onFailure() }
        }
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onLink: (ConnectionLink) -> Void
        let onFailure: () -> Void
        private var finished = false

        init(onLink: @escaping (ConnectionLink) -> Void, onFailure: @escaping () -> Void) {
            self.onLink = onLink
            self.onFailure = onFailure
        }

        func dataScanner(
            _ scanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
            allItems: [RecognizedItem]
        ) {
            guard !finished else { return }
            for case let .barcode(item) in addedItems {
                if let text = item.payloadStringValue, let link = try? ConnectionLink(text) {
                    finished = true
                    scanner.stopScanning()
                    onLink(link)
                    return
                }
            }
        }

        func dataScanner(
            _ scanner: DataScannerViewController,
            becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable
        ) {
            guard !finished else { return }
            finished = true
            onFailure()
        }
    }
}
