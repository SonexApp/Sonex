//
//  QRCode.swift
//  Sonex
//
//  SNX-83c / SNX-83d: draw a QR code (My Code) and scan one (Quick Swap).
//  The scanner is AVFoundation (QR only), which works on every supported
//  iPhone, so there's one code path instead of VisionKit plus a fallback.
//

import SwiftUI
@preconcurrency import AVFoundation
import CoreImage.CIFilterBuiltins

enum QRCodeImage {
    /// A crisp QR image for `string` (medium error correction).
    static func make(_ string: String, scale: CGFloat = 12) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: scale, y: scale)),
              let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// Live camera preview that reports the codes it reads: QR by default, or
/// retail barcodes for the Tap tab (SNX-92).
struct CodeScannerView: UIViewControllerRepresentable {
    var types: [AVMetadataObject.ObjectType] = [.qr]
    /// Called once per distinct code on the main actor.
    let onCode: (String) -> Void
    /// Camera unavailable or permission denied.
    var onFailure: (String) -> Void = { _ in }

    func makeUIViewController(context: Context) -> CodeScannerController {
        let controller = CodeScannerController()
        controller.types = types
        controller.onCode = onCode
        controller.onFailure = onFailure
        return controller
    }

    func updateUIViewController(_ controller: CodeScannerController, context: Context) {
        controller.onCode = onCode
    }
}

final class CodeScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var types: [AVMetadataObject.ObjectType] = [.qr]
    var onCode: (String) -> Void = { _ in }
    var onFailure: (String) -> Void = { _ in }

    private let session = AVCaptureSession()
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var lastCode: String?
    private var lastCodeAt = Date.distantPast

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        Task { await configure() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        let session = self.session
        DispatchQueue.global(qos: .userInitiated).async { session.stopRunning() }
    }

    private func configure() async {
        let granted: Bool
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: granted = true
        case .notDetermined: granted = await AVCaptureDevice.requestAccess(for: .video)
        default: granted = false
        }
        guard granted else {
            onFailure("Allow camera access in Settings → Sonex to scan a code.")
            return
        }
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            onFailure("The camera isn't available on this device.")
            return
        }
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else {
            onFailure("The camera can't scan codes right now.")
            return
        }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = types.filter(output.availableMetadataObjectTypes.contains)

        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        previewLayer = layer

        let session = self.session
        DispatchQueue.global(qos: .userInitiated).async { session.startRunning() }
    }

    nonisolated func metadataOutput(_ output: AVCaptureMetadataOutput,
                                    didOutput metadataObjects: [AVMetadataObject],
                                    from connection: AVCaptureConnection) {
        let value = (metadataObjects.first as? AVMetadataMachineReadableCodeObject)?.stringValue
        MainActor.assumeIsolated {
            guard let value else { return }
            // The same code is reported many times a second; pass it on once
            // (again after 3 s, so a retry after an error works).
            if value == lastCode && Date().timeIntervalSince(lastCodeAt) < 3 { return }
            lastCode = value
            lastCodeAt = Date()
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            onCode(value)
        }
    }
}

/// Where a `/u/<token>` link opened from outside the app is held until the
/// Exchanges tab opens the Quick Swap cart (SNX-83).
@Observable
final class QuickSwapLinks {
    static let shared = QuickSwapLinks()
    var pendingToken: String?
    private init() {}
}
