import AVFoundation
import SwiftUI

struct Scanner: UIViewRepresentable {
    @Binding var status: String
    let detected: (String) -> Void

    final class Preview: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    final class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate {
        let session = AVCaptureSession()
        let queue = DispatchQueue(label: "camera")
        let owner: Scanner
        var active = true

        init(owner: Scanner) { self.owner = owner }

        func start() {
            AVCaptureDevice.requestAccess(for: .video) { [weak self] allowed in
                DispatchQueue.main.async {
                    guard let self, self.active else { return }
                    guard allowed else { self.owner.status = "Camera access required"; return }
                    self.queue.async { self.configure() }
                }
            }
        }

        private func configure() {
            let output = AVCaptureMetadataOutput()
            guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                  let input = try? AVCaptureDeviceInput(device: camera),
                  session.canAddInput(input) else { unavailable(); return }
            session.addInput(input)
            guard session.canAddOutput(output) else { unavailable(); return }
            session.addOutput(output)
            guard output.availableMetadataObjectTypes.contains(.qr) else { unavailable(); return }
            output.setMetadataObjectsDelegate(self, queue: .main)
            output.metadataObjectTypes = [.qr]
            session.startRunning()
            let ready = session.isRunning
            DispatchQueue.main.async {
                guard self.active else { return }
                self.owner.status = ready ? "Camera ready" : "Camera unavailable"
            }
        }

        private func unavailable() {
            DispatchQueue.main.async {
                if self.active { self.owner.status = "Camera unavailable" }
            }
        }

        func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject],
                            from connection: AVCaptureConnection) {
            guard active, let code = objects.first as? AVMetadataMachineReadableCodeObject,
                  let payload = code.stringValue, payload.hasPrefix("mr1|") else { return }
            active = false
            owner.detected(payload)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(owner: self) }

    func makeUIView(context: Context) -> Preview {
        let view = Preview()
        view.preview.session = context.coordinator.session
        view.preview.videoGravity = .resizeAspect
        context.coordinator.start()
        return view
    }

    func updateUIView(_ uiView: Preview, context: Context) {}

    static func dismantleUIView(_ view: Preview, coordinator: Coordinator) {
        coordinator.active = false
        coordinator.queue.async { coordinator.session.stopRunning() }
    }
}
