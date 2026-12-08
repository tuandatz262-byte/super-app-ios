import SwiftUI
import AVFoundation
import CoreImage
import UIKit

/// Hiển thị luồng Camera iPhone thật (Trước / Sau) và xuất khung hình JPEG nén trực tiếp sang đầu dây bên kia.
struct CameraPreviewView: UIViewRepresentable {
    let isFrontCamera: Bool
    var onFrameCaptured: ((Data) -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> CameraContainerView {
        let view = CameraContainerView()
        context.coordinator.onFrameCaptured = onFrameCaptured
        context.coordinator.configure(in: view, front: isFrontCamera)
        return view
    }

    func updateUIView(_ uiView: CameraContainerView, context: Context) {
        context.coordinator.onFrameCaptured = onFrameCaptured
        context.coordinator.switchCameraIfNeeded(front: isFrontCamera)
    }

    static func dismantleUIView(_ uiView: CameraContainerView, coordinator: Coordinator) {
        coordinator.stop()
    }

    final class CameraContainerView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer {
            layer as! AVCaptureVideoPreviewLayer
        }
    }

    final class Coordinator: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
        private let session = AVCaptureSession()
        private let queue = DispatchQueue(label: "superapp.camera.session")
        private let outputQueue = DispatchQueue(label: "superapp.camera.frames", qos: .utility)
        private let videoOutput = AVCaptureVideoDataOutput()
        private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
        private var currentFront: Bool = true
        private var isConfigured = false
        private var lastFrameTime: CFAbsoluteTime = 0
        var onFrameCaptured: ((Data) -> Void)?

        func configure(in view: CameraContainerView, front: Bool) {
            currentFront = front
            view.previewLayer.session = session
            view.previewLayer.videoGravity = .resizeAspectFill

            guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { return }

            queue.async { [weak self] in
                guard let self else { return }
                self.session.beginConfiguration()
                if self.session.canSetSessionPreset(.hd1280x720) {
                    self.session.sessionPreset = .hd1280x720
                } else {
                    self.session.sessionPreset = .high
                }
                self.attachCamera(front: front)

                self.videoOutput.videoSettings = [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
                ]
                self.videoOutput.alwaysDiscardsLateVideoFrames = true
                self.videoOutput.setSampleBufferDelegate(self, queue: self.outputQueue)
                if self.session.canAddOutput(self.videoOutput) {
                    self.session.addOutput(self.videoOutput)
                }
                self.updateOutputOrientation(front: front)

                self.session.commitConfiguration()
                self.isConfigured = true
                if !self.session.isRunning {
                    self.session.startRunning()
                }
            }
        }

        func switchCameraIfNeeded(front: Bool) {
            guard isConfigured, front != currentFront else { return }
            currentFront = front
            queue.async { [weak self] in
                guard let self else { return }
                self.session.beginConfiguration()
                for input in self.session.inputs {
                    self.session.removeInput(input)
                }
                self.attachCamera(front: front)
                self.updateOutputOrientation(front: front)
                self.session.commitConfiguration()
            }
        }

        private func attachCamera(front: Bool) {
            let pos: AVCaptureDevice.Position = front ? .front : .back
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: pos),
                  let input = try? AVCaptureDeviceInput(device: device),
                  session.canAddInput(input) else { return }
            session.addInput(input)
        }

        private func updateOutputOrientation(front: Bool) {
            if let conn = videoOutput.connection(with: .video) {
                if conn.isVideoOrientationSupported {
                    conn.videoOrientation = .portrait
                }
                if conn.isVideoMirroringSupported {
                    conn.isVideoMirrored = front
                }
            }
        }

        func captureOutput(
            _ output: AVCaptureOutput,
            didOutput sampleBuffer: CMSampleBuffer,
            from connection: AVCaptureConnection
        ) {
            guard let callback = onFrameCaptured else { return }
            let now = CFAbsoluteTimeGetCurrent()
            guard now - lastFrameTime >= 0.22 else { return }
            lastFrameTime = now

            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
            let extent = ciImage.extent
            guard extent.width > 0 && extent.height > 0 else { return }

            let maxDim: CGFloat = 720.0
            let scale = min(1.0, maxDim / max(extent.width, extent.height))
            let scaled = scale < 1.0
                ? ciImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                : ciImage

            guard let cgImg = ciContext.createCGImage(scaled, from: scaled.extent) else { return }
            let uiImg = UIImage(cgImage: cgImg)
            if let jpeg = uiImg.jpegData(compressionQuality: 0.68) {
                callback(jpeg)
            }
        }

        func stop() {
            onFrameCaptured = nil
            queue.async { [weak self] in
                guard let self else { return }
                self.videoOutput.setSampleBufferDelegate(nil, queue: nil)
                if self.session.isRunning {
                    self.session.stopRunning()
                }
            }
        }
    }
}
