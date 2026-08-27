import AVFoundation
import Foundation

/// Takes webcam snapshots when the alarm fires. Photos land in
/// ~/Library/Application Support/Flytrap/Snapshots/.
final class SnapshotCamera: NSObject, AVCapturePhotoCaptureDelegate {
    static let shared = SnapshotCamera()

    private let queue = DispatchQueue(label: "flytrap.camera")
    private var session: AVCaptureSession?
    private var photoOutput: AVCapturePhotoOutput?

    static var snapshotsDirectory: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Flytrap/Snapshots", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Prompt for camera permission ahead of time so no dialog blocks a real alarm.
    func primePermission() {
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .video) { granted in
                EventLog.append(granted ? "CAMERA permission granted" : "CAMERA permission denied")
            }
        }
    }

    /// Capture `count` photos, one every `interval` seconds (first after a short warmup).
    func captureBurst(count: Int, interval: TimeInterval = 1.5) {
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            EventLog.append("SNAPSHOT skipped — no camera permission")
            return
        }
        queue.async {
            guard self.ensureSessionRunning() else { return }
            for i in 0..<count {
                self.queue.asyncAfter(deadline: .now() + 0.8 + Double(i) * interval) {
                    self.capturePhoto()
                }
            }
            // Tear the session down once the burst is finished.
            self.queue.asyncAfter(deadline: .now() + 0.8 + Double(count) * interval + 3.0) {
                self.stopSession()
            }
        }
    }

    private func ensureSessionRunning() -> Bool {
        if let session, session.isRunning { return true }
        let session = AVCaptureSession()
        session.sessionPreset = .photo
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            EventLog.append("SNAPSHOT failed — no camera device")
            return false
        }
        session.addInput(input)
        let output = AVCapturePhotoOutput()
        guard session.canAddOutput(output) else { return false }
        session.addOutput(output)
        session.startRunning()
        self.session = session
        self.photoOutput = output
        return true
    }

    private func capturePhoto() {
        guard let photoOutput, session?.isRunning == true else { return }
        photoOutput.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
    }

    private func stopSession() {
        session?.stopRunning()
        session = nil
        photoOutput = nil
    }

    func photoOutput(_ output: AVCapturePhotoOutput,
                     didFinishProcessingPhoto photo: AVCapturePhoto,
                     error: Error?) {
        guard error == nil, let data = photo.fileDataRepresentation() else {
            EventLog.append("SNAPSHOT failed — \(error?.localizedDescription ?? "no data")")
            return
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss.SSS"
        let url = Self.snapshotsDirectory
            .appendingPathComponent("tamper_\(formatter.string(from: Date())).jpg")
        do {
            try data.write(to: url)
            EventLog.append("SNAPSHOT saved \(url.lastPathComponent)")
        } catch {
            EventLog.append("SNAPSHOT write failed — \(error.localizedDescription)")
        }
    }
}
