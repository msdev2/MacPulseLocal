import AVFoundation
import CoreImage
import AppKit

@MainActor
final class CameraContext: ObservableObject {
    @Published private(set) var active = false
    @Published private(set) var frame: NSImage?
    @Published private(set) var error = ""
    private var capture: CameraCapture?

    func start() async {
        guard !active else { return }
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            error = "Camera permission Settings mein enable karein."
            return
        }
        let capture = CameraCapture()
        capture.onFrame = { [weak self] image in
            Task { @MainActor in
                guard self?.active == true else { return }
                self?.frame = NSImage(cgImage: image, size: .zero)
            }
        }
        do {
            try capture.start()
            self.capture = capture
            error = ""
            active = true
        } catch { self.error = "Camera start nahi hua: " + error.localizedDescription }
    }

    func stop() {
        active = false
        capture?.stop()
        capture = nil
        frame = nil
    }

    func snapshot() -> Data? {
        guard active, let frame, let tiff = frame.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        return bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.75])
    }
}

private final class CameraCapture: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    var onFrame: ((CGImage) -> Void)?
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "MacPulse.camera")
    private let context = CIContext()
    private var lastFrame = Date.distantPast

    func start() throws {
        guard let device = AVCaptureDevice.default(for: .video) else { throw CocoaError(.featureUnsupported) }
        let input = try AVCaptureDeviceInput(device: device)
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        session.beginConfiguration()
        if session.canSetSessionPreset(.vga640x480) { session.sessionPreset = .vga640x480 }
        guard session.canAddInput(input), session.canAddOutput(output) else {
            session.commitConfiguration()
            throw CocoaError(.featureUnsupported)
        }
        session.addInput(input)
        session.addOutput(output)
        session.commitConfiguration()
        queue.async { [session] in session.startRunning() }
    }

    func stop() {
        queue.async { [session] in if session.isRunning { session.stopRunning() } }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard Date().timeIntervalSince(lastFrame) > 0.5,
              let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastFrame = Date()
        let image = CIImage(cvPixelBuffer: buffer)
        if let cg = context.createCGImage(image, from: image.extent) { onFrame?(cg) }
    }
}
