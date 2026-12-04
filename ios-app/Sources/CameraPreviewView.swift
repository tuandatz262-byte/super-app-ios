import SwiftUI
import AVFoundation

/// Hiển thị luồng Camera iPhone thật (Trước / Sau) trong cuộc gọi Video Call HD.
struct CameraPreviewView: UIViewRepresentable {
    let isFrontCamera: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> CameraContainerView {
        let view = CameraContainerView()
        context.coordinator.configure(in: view, front: isFrontCamera)
        return view
    }

    func updateUIView(_ uiView: CameraContainerView, context: Context) {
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

    final class Coordinator {
        private let session = AVCaptureSession()
        private let queue = DispatchQueue(label: "superapp.camera.session")
        private var currentFront: Bool = true
        private var isConfigured = false

        func configure(in view: CameraContainerView, front: Bool) {
            currentFront = front
            view.previewLayer.session = session
            view.previewLayer.videoGravity = .resizeAspectFill

            guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { return }

            queue.async { [weak self] in
                guard let self else { return }
                self.session.beginConfiguration()
                self.session.sessionPreset = .medium
                self.attachCamera(front: front)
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

        func stop() {
            queue.async { [weak self] in
                if self?.session.isRunning == true {
                    self?.session.stopRunning()
                }
            }
        }
    }
}
