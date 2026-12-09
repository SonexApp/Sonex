//
//  AlbumCoverCameraView.swift
//  Sonex
//
//  Created by Assistant on 4/21/26.
//

import SwiftUI
import UIKit
import AVFoundation

/// The Sonex camera (full-screen capture with a hint label). Returns the raw
/// photo; cropping happens in `ImageCropView` (see `PhotoCaptureFlow`).
struct AlbumCoverCameraView: UIViewControllerRepresentable {
    var instruction = "Take a photo of the album cover"
    let onCapture: (UIImage) -> Void
    let onCancel: () -> Void

    func makeUIViewController(context: Context) -> AlbumCoverCameraViewController {
        let camera = AlbumCoverCameraViewController()
        camera.instruction = instruction
        camera.delegate = context.coordinator
        return camera
    }

    func updateUIViewController(_ uiViewController: AlbumCoverCameraViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, AlbumCoverCameraDelegate {
        let parent: AlbumCoverCameraView
        init(_ parent: AlbumCoverCameraView) { self.parent = parent }

        func didCaptureRawImage(_ image: UIImage, from viewController: AlbumCoverCameraViewController) {
            parent.onCapture(image)
        }

        func didCancelCapture() { parent.onCancel() }
    }
}

protocol AlbumCoverCameraDelegate: AnyObject {
    func didCaptureRawImage(_ image: UIImage, from viewController: AlbumCoverCameraViewController)
    func didCancelCapture()
}

class AlbumCoverCameraViewController: UIViewController {
    weak var delegate: AlbumCoverCameraDelegate?
    var instruction = "Take a photo of the album cover"
    
    private var captureSession: AVCaptureSession?
    private var photoOutput: AVCapturePhotoOutput?
    private var previewLayer: AVCaptureVideoPreviewLayer?
    
    private let shutterButton = UIButton(type: .system)
    private let cancelButton = UIButton(type: .system)
    private let flashButton = UIButton(type: .system)
    private let instructionLabel = UILabel()
    
    private var isFlashOn = false
    
    override func viewDidLoad() {
        super.viewDidLoad()
        setupNavigationBar()
        requestCameraPermission()
        setupUI()
        setupInstructions()
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        startCamera()
    }
    
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        stopCamera()
    }
    
    private func setupNavigationBar() {
        navigationController?.navigationBar.isHidden = true
    }
    
    private func requestCameraPermission() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            setupCamera()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    if granted {
                        self?.setupCamera()
                    } else {
                        self?.showCameraPermissionAlert()
                    }
                }
            }
        case .denied, .restricted:
            showCameraPermissionAlert()
        @unknown default:
            showCameraPermissionAlert()
        }
    }
    
    private func showCameraPermissionAlert() {
        let alert = UIAlertController(
            title: "Camera Access Required",
            message: "Please allow camera access in Settings to take photos.",
            preferredStyle: .alert
        )
        
        alert.addAction(UIAlertAction(title: "Settings", style: .default) { _ in
            if let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(settingsURL)
            }
        })
        
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { [weak self] _ in
            self?.delegate?.didCancelCapture()
        })
        
        present(alert, animated: true)
    }
    
    private func setupCamera() {
        captureSession = AVCaptureSession()
        // Use the highest quality preset available
        if captureSession?.canSetSessionPreset(.photo) == true {
            captureSession?.sessionPreset = .photo
        } else if captureSession?.canSetSessionPreset(.high) == true {
            captureSession?.sessionPreset = .high
        }
        
        guard let captureSession = captureSession,
              let backCamera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
            print("Unable to access back camera")
            DispatchQueue.main.async { [weak self] in
                self?.showCameraSetupError()
            }
            return
        }
        
        do {
            let input = try AVCaptureDeviceInput(device: backCamera)
            
            if captureSession.canAddInput(input) {
                captureSession.addInput(input)
            } else {
                throw CameraError.cannotAddInput
            }
            
            photoOutput = AVCapturePhotoOutput()
            
            guard let photoOutput = photoOutput else {
                throw CameraError.cannotCreatePhotoOutput
            }
            
            // Enable high resolution photo capture
            photoOutput.isHighResolutionCaptureEnabled = true
            
            if captureSession.canAddOutput(photoOutput) {
                captureSession.addOutput(photoOutput)
            } else {
                throw CameraError.cannotAddOutput
            }
            
            previewLayer = AVCaptureVideoPreviewLayer(session: captureSession)
            previewLayer?.videoGravity = .resizeAspectFill  // Keep fill for camera preview
            
            DispatchQueue.main.async { [weak self] in
                self?.setupPreviewLayer()
            }
            
        } catch {
            print("Error setting up camera: \(error)")
            DispatchQueue.main.async { [weak self] in
                self?.showCameraSetupError()
            }
        }
    }
    
    private func setupPreviewLayer() {
        guard let previewLayer = previewLayer else { return }
        view.layer.insertSublayer(previewLayer, at: 0)
        previewLayer.frame = view.bounds
    }
    
    private func showCameraSetupError() {
        let alert = UIAlertController(
            title: "Camera Error",
            message: "Unable to set up the camera. Please try again.",
            preferredStyle: .alert
        )
        
        alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak self] _ in
            self?.delegate?.didCancelCapture()
        })
        
        present(alert, animated: true)
    }
    
    private enum CameraError: Error {
        case cannotAddInput
        case cannotCreatePhotoOutput
        case cannotAddOutput
    }
    
    private func setupUI() {
        view.backgroundColor = .black
        
        // Cancel button
        cancelButton.setTitle("Cancel", for: .normal)
        cancelButton.setTitleColor(.white, for: .normal)
        cancelButton.titleLabel?.font = UIFont.systemFont(ofSize: 18, weight: .semibold)
        cancelButton.backgroundColor = UIColor.black.withAlphaComponent(0.7)
        cancelButton.layer.cornerRadius = 8
        cancelButton.contentEdgeInsets = UIEdgeInsets(top: 8, left: 16, bottom: 8, right: 16)
        cancelButton.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
        
        // Flash button
        updateFlashButtonAppearance()
        flashButton.tintColor = .white
        flashButton.backgroundColor = UIColor.black.withAlphaComponent(0.7)
        flashButton.layer.cornerRadius = 25
        flashButton.addTarget(self, action: #selector(flashTapped), for: .touchUpInside)
        
        // Shutter button
        shutterButton.backgroundColor = .white
        shutterButton.layer.cornerRadius = 35
        shutterButton.layer.borderWidth = 4
        shutterButton.layer.borderColor = UIColor.lightGray.cgColor
        shutterButton.addTarget(self, action: #selector(shutterTapped), for: .touchUpInside)
        
        // Add button press animation
        shutterButton.addTarget(self, action: #selector(shutterButtonPressed), for: .touchDown)
        shutterButton.addTarget(self, action: #selector(shutterButtonReleased), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        
        // Add to view
        view.addSubview(cancelButton)
        view.addSubview(flashButton)
        view.addSubview(shutterButton)
        
        setupConstraints()
    }
    
    private func setupInstructions() {
        instructionLabel.text = "  \(instruction)  "
        instructionLabel.textColor = .white
        instructionLabel.backgroundColor = UIColor.black.withAlphaComponent(0.7)
        instructionLabel.textAlignment = .center
        instructionLabel.font = UIFont.systemFont(ofSize: 16, weight: .medium)
        instructionLabel.layer.cornerRadius = 8
        instructionLabel.clipsToBounds = true
        instructionLabel.numberOfLines = 1
        instructionLabel.translatesAutoresizingMaskIntoConstraints = false
        
        view.addSubview(instructionLabel)
        
        NSLayoutConstraint.activate([
            instructionLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            instructionLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            instructionLabel.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 20),
            instructionLabel.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -20),
            instructionLabel.heightAnchor.constraint(equalToConstant: 44)
        ])
    }
    
    private func setupConstraints() {
        cancelButton.translatesAutoresizingMaskIntoConstraints = false
        flashButton.translatesAutoresizingMaskIntoConstraints = false
        shutterButton.translatesAutoresizingMaskIntoConstraints = false
        
        NSLayoutConstraint.activate([
            // Cancel button
            cancelButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 20),
            cancelButton.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            cancelButton.heightAnchor.constraint(equalToConstant: 44),
            
            // Flash button
            flashButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 20),
            flashButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            flashButton.widthAnchor.constraint(equalToConstant: 50),
            flashButton.heightAnchor.constraint(equalToConstant: 50),
            
            // Shutter button
            shutterButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -40),
            shutterButton.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            shutterButton.widthAnchor.constraint(equalToConstant: 70),
            shutterButton.heightAnchor.constraint(equalToConstant: 70)
        ])
    }
    
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }
    
    private func startCamera() {
        DispatchQueue.global(qos: .background).async { [weak self] in
            self?.captureSession?.startRunning()
        }
    }
    
    private func stopCamera() {
        DispatchQueue.global(qos: .background).async { [weak self] in
            self?.captureSession?.stopRunning()
        }
    }
    
    private func updateFlashButtonAppearance() {
        let imageName = isFlashOn ? "bolt.fill" : "bolt.slash"
        flashButton.setImage(UIImage(systemName: imageName), for: .normal)
    }
    
    @objc private func shutterButtonPressed() {
        UIView.animate(withDuration: 0.1) {
            self.shutterButton.transform = CGAffineTransform(scaleX: 0.9, y: 0.9)
        }
    }
    
    @objc private func shutterButtonReleased() {
        UIView.animate(withDuration: 0.1) {
            self.shutterButton.transform = .identity
        }
    }
    
    @objc private func shutterTapped() {
        print("Shutter button tapped")
        
        // Check if photo output is available
        guard let photoOutput = photoOutput else {
            print("Photo output is nil")
            return
        }
        
        // Check if capture session is running
        guard let captureSession = captureSession, captureSession.isRunning else {
            print("Capture session is not running")
            return
        }
        
        // Disable the shutter button temporarily
        shutterButton.isEnabled = false
        
        // Provide haptic feedback
        let impactGenerator = UIImpactFeedbackGenerator(style: .medium)
        impactGenerator.impactOccurred()
        
        // Create photo settings for full resolution capture
        var settings = AVCapturePhotoSettings()
        
        // Configure flash
        if isFlashOn && photoOutput.supportedFlashModes.contains(.on) {
            settings.flashMode = .on
        } else {
            settings.flashMode = .off
        }
        
        // Ensure we capture at full resolution
        if let firstFormat = photoOutput.availablePhotoCodecTypes.first {
            settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: firstFormat])
            
            // Re-apply flash setting
            if isFlashOn && photoOutput.supportedFlashModes.contains(.on) {
                settings.flashMode = .on
            } else {
                settings.flashMode = .off
            }
        }
        
        // Enable high resolution photo capture if available
        settings.isHighResolutionPhotoEnabled = photoOutput.isHighResolutionCaptureEnabled
        
        print("Capturing photo with settings: \(settings)")
        print("High resolution enabled: \(settings.isHighResolutionPhotoEnabled)")
        
        photoOutput.capturePhoto(with: settings, delegate: self)
    }
    
    @objc private func cancelTapped() {
        delegate?.didCancelCapture()
    }
    
    @objc private func flashTapped() {
        isFlashOn.toggle()
        updateFlashButtonAppearance()
        
        // Provide haptic feedback
        let impactGenerator = UIImpactFeedbackGenerator(style: .light)
        impactGenerator.impactOccurred()
    }
}

extension AlbumCoverCameraViewController: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        print("Photo capture completed")
        
        // Re-enable the shutter button
        DispatchQueue.main.async { [weak self] in
            self?.shutterButton.isEnabled = true
        }
        
        guard error == nil else {
            print("Error capturing photo: \(error!.localizedDescription)")
            return
        }
        
        guard let data = photo.fileDataRepresentation() else {
            print("Unable to get photo data representation")
            return
        }
        
        guard let image = UIImage(data: data) else {
            print("Unable to create UIImage from photo data")
            return
        }
        
        print("Photo captured successfully, size: \(image.size)")
        
        // Pass the raw image to the delegate for cropping in the next step
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.delegate?.didCaptureRawImage(image, from: self)
        }
    }
    
    func photoOutput(_ output: AVCapturePhotoOutput, didCapturePhotoFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        print("Photo capture initiated")
        if let error = error {
            print("Photo capture error: \(error.localizedDescription)")
        }
    }
}
