import SwiftUI

#if os(macOS)
import CoreImage
import CoreImage.CIFilterBuiltins

struct PairingQRImage: View {
    let invitation: PairingQR
    private static let context = CIContext()

    var body: some View {
        if let bytes = try? invitation.encoded(), let picture = render(bytes) {
            Image(decorative: picture, scale: 1)
                .interpolation(.none)
                .resizable()
                .frame(width: 192, height: 192)
                .padding(16)
                .background(.white, in: RoundedRectangle(cornerRadius: 10))
                .accessibilityLabel("One-time Bird Tracker pairing QR code")
        }
    }

    private func render(_ bytes: Data) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = bytes
        filter.correctionLevel = "M"
        guard let bitmap = filter.outputImage else { return nil }
        return Self.context.createCGImage(bitmap, from: bitmap.extent)
    }
}
#endif

#if os(iOS)
import AVFoundation
import Vision
import VisionKit

@MainActor
struct PairingQRScanner: UIViewControllerRepresentable {
    let onCode: (String) -> Void
    let onFailure: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])],
            qualityLevel: .balanced, recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false, isPinchToZoomEnabled: true,
            isGuidanceEnabled: true, isHighlightingEnabled: true
        )
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        guard !context.coordinator.didStart else { return }
        context.coordinator.didStart = true
        Task { @MainActor [weak scanner] in
            guard let scanner else { return }
            do { try scanner.startScanning() }
            catch { onFailure() }
        }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    static var isSupported: Bool { DataScannerViewController.isSupported }

    static func grantAccess() async -> Bool {
        guard isSupported, await AVCaptureDevice.requestAccess(for: .video) else { return false }
        return DataScannerViewController.isAvailable
    }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let parent: PairingQRScanner
        var didStart = false
        private var delivered = false
        init(_ parent: PairingQRScanner) { self.parent = parent }

        func dataScanner(_ scanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            guard !delivered else { return }
            for item in addedItems {
                if case .barcode(let barcode) = item, let value = barcode.payloadStringValue {
                    delivered = true
                    scanner.stopScanning()
                    parent.onCode(value)
                    break
                }
            }
        }

        func dataScanner(_ scanner: DataScannerViewController,
                         becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            if !delivered { parent.onFailure() }
        }
    }
}
#endif
