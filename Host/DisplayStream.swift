import AppKit
import ScreenCaptureKit

protocol VideoSource: AnyObject {
    var target: CaptureTarget { get }
    var failureReason: String { get }
    func start(frame: @escaping (Data, @escaping () -> Void) -> Void, failed: @escaping () -> Void)
    func stop()
}

extension VideoSource {
    var failureReason: String { "Capture stopped." }
}

// ScreenCaptureKit and session state are serialized on the main queue. The
// encoder only takes a new frame when the previous send has completed.
final class DisplayStream: NSObject, VideoSource, SCStreamOutput, SCStreamDelegate {
    let target: CaptureTarget
    private(set) var failureReason = "The Mac session is inactive."
    private var stream: SCStream?
    private var encoder: VideoEncoder?
    private var output: ((Data, @escaping () -> Void) -> Void)?
    private var failure: (() -> Void)?
    private var busy = false
    private var latest: CMSampleBuffer?
    private var observations = [NSObjectProtocol]()
    private var sessionCheck: Timer?

    private static var unlocked: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return session["kCGSSessionOnConsoleKey"] as? Bool == true
            && session["CGSSessionScreenIsLocked"] as? Bool != true
    }

    init(_ target: CaptureTarget) { self.target = target }

    // macOS can list the small title-bar controls as a separate layer-zero window.
    static func calculatorCandidate(bundle: String?, size: CGSize, layer: Int, visible: Bool) -> Bool {
        bundle?.lowercased() == "com.apple.calculator" && visible && layer == 0
            && size.width >= 180 && size.height >= 240
    }

    func start(frame: @escaping (Data, @escaping () -> Void) -> Void, failed: @escaping () -> Void) {
        output = frame
        failure = failed
        guard Self.unlocked else { failed(); return }
        for name in [NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.screensDidSleepNotification] {
            observations.append(NSWorkspace.shared.notificationCenter.addObserver(
                forName: name, object: nil, queue: .main
            ) { [weak self] _ in self?.failure?() })
        }
        sessionCheck = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            if !Self.unlocked { self?.failure?() }
        }
        Task { @MainActor in
            do {
                self.failureReason = "Couldn’t list capture sources. Check screen recording access."
                let available = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
                guard self.output != nil else { return }
                let filter: SCContentFilter
                switch self.target {
                case .calculator:
                    self.failureReason = "Open exactly one visible Calculator window."
                    let matches = available.windows.filter {
                        Self.calculatorCandidate(bundle: $0.owningApplication?.bundleIdentifier,
                            size: $0.frame.size, layer: $0.windowLayer, visible: $0.isOnScreen)
                    }
                    guard matches.count == 1, let window = matches.first else { failed(); return }
                    filter = SCContentFilter(desktopIndependentWindow: window)
                case .display:
                    self.failureReason = "Main display unavailable."
                    guard let display = available.displays.first(where: { $0.displayID == CGMainDisplayID() })
                    else { failed(); return }
                    filter = SCContentFilter(display: display, excludingWindows: [])
                }
                let size = filter.contentRect.size
                guard size.width > 0 && size.height > 0 else { failed(); return }
                let scale = min(CGFloat(filter.pointPixelScale), 1920 / size.width, 1080 / size.height)
                let config = SCStreamConfiguration()
                config.width = max(2, Int(size.width * scale) / 2 * 2)
                config.height = max(2, Int(size.height * scale) / 2 * 2)
                config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
                config.queueDepth = 3
                config.capturesAudio = false
                config.showsCursor = self.target == .display
                self.failureReason = "Couldn’t create the H.264 encoder."
                self.encoder = try VideoEncoder(width: config.width, height: config.height)
                self.failureReason = "ScreenCaptureKit couldn’t start capture."
                let stream = SCStream(filter: filter, configuration: config, delegate: self)
                self.stream = stream
                try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: .main)
                try await stream.startCapture()
                self.failureReason = "Capture was interrupted."
                if self.output == nil { try? await stream.stopCapture() }
            } catch { self.failure?() }
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard stream === self.stream, type == .screen, sample.isValid,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                  as? [[SCStreamFrameInfo: Any]])?.first,
              let status = info[.status] as? Int else { return }
        guard status == SCFrameStatus.complete.rawValue else {
            if status != SCFrameStatus.idle.rawValue && status != SCFrameStatus.started.rawValue { failure?() }
            return
        }
        guard Self.unlocked else { failure?(); return }
        latest = sample
        encodeLatest()
    }

    private func encodeLatest() {
        guard !busy, let sample = latest, let image = sample.imageBuffer, let encoder else { return }
        busy = true
        latest = nil
        encoder.encode(image, time: sample.presentationTimeStamp) { [weak self] bytes in
            DispatchQueue.main.async {
                guard let self, let output = self.output else { return }
                guard let bytes else { self.failureReason = "Frame encoding failed."; self.failure?(); return }
                output(bytes) { [weak self] in
                    self?.busy = false
                    self?.encodeLatest()
                }
            }
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { [weak self] in self?.failure?() }
    }

    func stop() {
        observations.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observations.removeAll()
        sessionCheck?.invalidate()
        sessionCheck = nil
        output = nil
        failure = nil
        latest = nil
        encoder = nil
        stream?.stopCapture(completionHandler: nil)
        stream = nil
    }
}
