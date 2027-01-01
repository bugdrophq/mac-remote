import AppKit
import Combine
import ScreenCaptureKit

// One source, one attempt to replace a failed SCStream. A sample of any
// status means that startup is no longer safe to repeat.
final class CaptureStartup {
    private var eligible: (() -> Bool)?
    private var recovering = false
    private(set) var expectedInventory: WindowInventory?

    func arm(until deadline: ContinuousClock.Instant, now: @escaping () -> ContinuousClock.Instant = { .now },
             valid: @escaping () -> Bool) {
        eligible = { now() < deadline && valid() && now() < deadline }
    }

    func observedSample() {
        if !recovering { eligible = nil }
    }

    static func interrupted(_ error: Error) -> Bool {
        let failure = error as NSError
        return failure.domain == NSCocoaErrorDomain && failure.code == CocoaError.Code.xpcConnectionInterrupted.rawValue
    }

    func retry(_ error: Error) -> Bool {
        guard !recovering, Self.interrupted(error), eligible?() == true else { return false }
        recovering = true
        return true
    }

    // A picture receipt can precede the grant. Guard every frame until
    // the original transfer completes, including after that first receipt.
    var transferValid: Bool { !recovering || eligible?() == true }

    // Guard the replacement from its first frame through grant publication.
    // A window recheck must never trigger a second startup attempt.
    func recheck(_ inventory: WindowInventory, until deadline: ContinuousClock.Instant, valid: @escaping () -> Bool) {
        expectedInventory = inventory
        arm(until: deadline, valid: valid)
        recovering = true
    }

    func didStop(_ stream: AnyObject, active: AnyObject?) -> Bool {
        guard stream === active else { return false }
        cancel()
        return true
    }

    func granted() {
        expectedInventory = nil
        eligible = nil
        recovering = false
    }

    func cancel() { eligible = nil }
}

protocol VideoSource: AnyObject {
    var startup: CaptureStartup { get }
    var staleInventory: WindowInventory? { get }
    var inventory: WindowInventory? { get }
    var entireDisplayID: CGDirectDisplayID? { get }
    var selectedFrame: CGRect? { get }
    var target: CaptureTarget { get }
    var failureReason: String { get }
    #if DEBUG
    var captureMiss: (CapturePhase, WindowMiss)? { get }
    #endif
    var canRequestControl: Bool { get }
    var foreground: DesktopInput.Foreground? { get }
    func retainFocusObserver(watching inventory: WindowInventory?, onChange: @escaping () -> Void) -> AnyCancellable?
    func makeInput(for focus: DesktopInput.Foreground?) -> InputSink?
    func start(frame: @escaping (Data, @escaping () -> Void) -> Void, failed: @escaping () -> Void)
    func stop()
}

extension VideoSource {
    var entireDisplayID: CGDirectDisplayID? { nil }
    var selectedFrame: CGRect? { nil }
    var failureReason: String { "Capture stopped." }
    #if DEBUG
    var captureMiss: (CapturePhase, WindowMiss)? { nil }
    #endif
    var foreground: DesktopInput.Foreground? { nil }
}

// ScreenCaptureKit and session state are serialized on the main queue. The
// encoder only takes a new frame when the previous send has completed.
final class DisplayStream: NSObject, VideoSource, SCStreamOutput, SCStreamDelegate {
    enum EncodedFrame {
        case failed, invalidContent, ready(Data)

        init(_ bytes: Data?, valid: @autoclosure () -> Bool) {
            // A simultaneous encoder error must never become a window retry.
            guard let bytes, !bytes.isEmpty else { self = .failed; return }
            self = valid() ? .ready(bytes) : .invalidContent
        }
    }
    let startup = CaptureStartup()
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

    private var articleSize = (width: 0, height: 0)
    private var trial: DesktopInput.ReadingTrial?
    private var captureBinding: DesktopInput?
    var inventory: WindowInventory? { captureBinding?.inventory }
    private(set) var staleInventory: WindowInventory?
    #if DEBUG
    var pointerTiming: PointerTiming?
    private(set) var captureMiss: (CapturePhase, WindowMiss)?
    #endif
    private var contentValid: Bool {
        #if DEBUG
        let start = ContinuousClock.now
        defer { pointerTiming?.checked(start.duration(to: .now)) }
        #endif
        // The capture binding already revalidates its retained
        // reading trial. Do not traverse the same AX tree twice per check.
        guard captureBinding?.captureValid != false else { return false }
        if let expected = startup.expectedInventory, captureBinding != nil, inventory != expected { return false }
        if let article = requiredFocus?.article, captureBinding?.validates(article) != true,
           !article.current { return false }
        if let displayID {
            guard displayID == CGMainDisplayID(), CGDisplayBounds(displayID) == capturedBounds,
                  requiredFocus == nil || originalFocus == requiredFocus else { return false }
            if let destination = desktopDestination {
                // The bound desktop input just queried the current AX and CG
                // foreground. Use that check once on every validation, both
                // before and after encoding. Never carry it across frames.
                guard stream != nil, expectedDisplayID == displayID, requiredFocus == nil,
                      destination.matchesCapture(original: originalFocus, bound: captureBinding?.boundDisplayFocus)
                else { return false }
            } else if originalFocus != nil && foreground == nil { return false }
        }
        return document?.current != false && trial?.current != false
    }
    private func invalidContent(_ reason: String, at phase: CapturePhase) {
        failureReason = reason
        if phase != .session, desktopDestination != nil, Self.unlocked {
            staleInventory = captureBinding?.staleInventory
        }
        #if DEBUG
        captureMiss = captureBinding?.captureMiss.map { (phase, $0) }
        if let check = captureBinding?.failure { failureReason += " (\(check.rawValue))" }
        #endif
        #if DEBUG && LOCAL_CALCULATOR_SETUP
        if let issue = captureBinding?.trialIssue { failureReason = issue }
        #endif
        failure?()
    }

    private var document: DesktopInput.ScratchDocument?
    private var capturedWindow: CGWindowID?
    private var capturedOwner: pid_t?
    private var capturedBounds: CGRect?

    private var displayID: CGDirectDisplayID?
    private var originalFocus: DesktopInput.Foreground?
    var selectedFrame: CGRect? {
        guard let bounds = capturedBounds, !bounds.isEmpty,
              let frame = foreground?.frame, bounds.contains(frame) else { return nil }
        return CGRect(x: (frame.minX - bounds.minX) / bounds.width,
                      y: (frame.minY - bounds.minY) / bounds.height,
                      width: frame.width / bounds.width, height: frame.height / bounds.height)
    }
    private var focusObserver: AXObserver?
    private var transferLostFocus: (() -> Void)?

    // A visible selection already has an exact focused document in the
    // destination app. Losing it, even briefly, invalidates the selection.
    static func watchSelection(_ focus: DesktopInput.Foreground, changed: @escaping () -> Void) -> AnyCancellable? {
        final class Callback {
            let run: () -> Void
            init(_ run: @escaping () -> Void) { self.run = run }
        }
        let callback = Callback(changed)
        var observer: AXObserver?
        guard AXObserverCreate(focus.owner, { _, _, _, context in
            guard let context else { return }
            Unmanaged<Callback>.fromOpaque(context).takeUnretainedValue().run()
        }, &observer) == .success, let observer,
              AXObserverAddNotification(observer, AXUIElementCreateApplication(focus.owner),
                  kAXFocusedWindowChangedNotification as CFString,
                  Unmanaged.passUnretained(callback).toOpaque()) == .success else { return nil }
        let center = NSWorkspace.shared.notificationCenter
        let events = [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.screensDidSleepNotification,
                      NSWorkspace.sessionDidResignActiveNotification].map {
            center.addObserver(forName: $0, object: nil, queue: .main) { _ in changed() }
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        return AnyCancellable {
            events.forEach { center.removeObserver($0) }
            withExtendedLifetime(callback) {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            }
        }
    }

    // A move stops the old stream before the replacement can be created.
    // Keep the original observer (and its unretained callback context) alive
    // through the new picture receipt, including events between focus polls.
    func retainFocusObserver(watching inventory: WindowInventory?, onChange: @escaping () -> Void) -> AnyCancellable? {
        guard let observer = focusObserver, let originalFocus else { return nil }
        if let inventory {
            let app = AXUIElementCreateApplication(originalFocus.owner)
            func watch(_ item: AXUIElement, _ name: String) -> Bool {
                AXObserverAddNotification(observer, item, name as CFString,
                    Unmanaged.passUnretained(self).toOpaque()) == .success
            }
            guard watch(app, kAXWindowCreatedNotification), watch(app, kAXMainWindowChangedNotification),
                  inventory.windows.allSatisfy({ watch($0, kAXUIElementDestroyedNotification) })
            else { return nil }
        }
        focusObserver = nil
        transferLostFocus = onChange
        return AnyCancellable { [self] in
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            transferLostFocus = nil
        }
    }

    var foreground: DesktopInput.Foreground? {
        guard target == .display, displayID == CGMainDisplayID(), stream != nil,
              let capturedBounds, let originalFocus,
              DesktopInput.Foreground.current(on: capturedBounds) == originalFocus else { return nil }
        return originalFocus
    }

    // Pin eligibility before the first video frame. Neither an application
    // switch nor a different window in the same app may inherit its receipt.
    // Without both observers the stream is view-only.
    private func watchFocus(on display: CGRect) {
        guard let focus = DesktopInput.Foreground.current(on: display) else { return }
        var observer: AXObserver?
        guard AXObserverCreate(focus.owner, { _, _, _, context in
            guard let context else { return }
            Unmanaged<DisplayStream>.fromOpaque(context).takeUnretainedValue().lostFocus()
        }, &observer) == .success, let observer,
              AXObserverAddNotification(observer, AXUIElementCreateApplication(focus.owner),
                  kAXFocusedWindowChangedNotification as CFString,
                  Unmanaged.passUnretained(self).toOpaque()) == .success else { return }
        focusObserver = observer
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        observations.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.lostFocus() })
        if DesktopInput.Foreground.current(on: display) == focus { originalFocus = focus }
    }

    private func lostFocus() {
        if let transferLostFocus { transferLostFocus(); return }
        guard originalFocus != nil else { return }
        originalFocus = nil
        failureReason = "Foreground window changed. Share again to allow control."
        failure?()
    }

    // A request only shows a prompt. The normal grant still creates and
    // validates the input sink against the exact offer at approval time.
    var canRequestControl: Bool {
        guard stream != nil, AXIsProcessTrusted(), Self.unlocked, contentValid else { return false }
        if target == .display { return foreground != nil }
        guard let capturedOwner, let capturedWindow, let capturedBounds,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == capturedOwner else { return false }
        return DesktopInput.Foreground.current(on: CGDisplayBounds(CGMainDisplayID())).map {
            $0.owner == capturedOwner && $0.window == capturedWindow && $0.frame == capturedBounds
        } == true
    }

    func makeInput(for focus: DesktopInput.Foreground?) -> InputSink? {
        guard stream != nil, let capturedBounds, target == .display || capturedWindow != nil else { return nil }
        if let captureBinding { return focus == (requiredFocus ?? desktopDestination) ? captureBinding.freshInput() : nil }
        return DesktopInput(window: capturedWindow, owner: capturedOwner, bounds: capturedBounds,
                            document: document, trial: trial, foreground: focus)
    }

    static var unlocked: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return session["kCGSSessionOnConsoleKey"] as? Bool == true
            && session["CGSSessionScreenIsLocked"] as? Bool != true
    }

    private let requiredFocus: DesktopInput.Foreground?
    private let desktopDestination: DesktopInput.Foreground?
    private let expectedDisplayID: CGDirectDisplayID?
    var entireDisplayID: CGDirectDisplayID? { target == .display && requiredFocus == nil ? displayID : nil }

    init(_ target: CaptureTarget, requiredFocus: DesktopInput.Foreground? = nil,
         desktopDestination: DesktopInput.Foreground? = nil, expectedDisplayID: CGDirectDisplayID? = nil) {
        self.target = target
        self.requiredFocus = requiredFocus
        self.desktopDestination = desktopDestination
        self.expectedDisplayID = expectedDisplayID
    }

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
            if !Self.unlocked || self?.contentValid == false { self?.invalidContent("Session or window changed.", at: .session) }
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
                    self.capturedWindow = window.windowID
                    self.capturedOwner = window.owningApplication?.processID
                    self.capturedBounds = window.frame
                    filter = SCContentFilter(desktopIndependentWindow: window)
                case .textEdit:
                    self.failureReason = "Focus one empty local Scratch.rtf in TextEdit."
                    let matches = available.windows.filter {
                        $0.owningApplication?.bundleIdentifier == "com.apple.TextEdit" &&
                            $0.isOnScreen && $0.windowLayer == 0 && $0.frame.width >= 200 && $0.frame.height >= 120
                    }
                    guard matches.count == 1, let window = matches.first, let owner = window.owningApplication,
                          let document = DesktopInput.ScratchDocument(window: window.windowID,
                              owner: owner.processID, bounds: window.frame) else { failed(); return }
                    self.document = document
                    self.capturedWindow = window.windowID
                    self.capturedOwner = owner.processID
                    self.capturedBounds = window.frame
                    filter = SCContentFilter(desktopIndependentWindow: window)
                case .reading:
                    self.failureReason = "Keep just the local reading trial open in Safari."
                    let matches = available.windows.filter {
                        $0.owningApplication?.bundleIdentifier == "com.apple.Safari" &&
                            $0.isOnScreen && $0.windowLayer == 0 && $0.frame.width >= 200 && $0.frame.height >= 120
                    }
                    guard matches.count == 1, let window = matches.first, let owner = window.owningApplication,
                          let trial = DesktopInput.ReadingTrial(window: window.windowID,
                              owner: owner.processID, bounds: window.frame) else { failed(); return }
                    if let issue = trial.issue { self.failureReason = issue; failed(); return }
                    self.trial = trial
                    self.capturedWindow = window.windowID
                    self.capturedOwner = owner.processID
                    self.capturedBounds = window.frame
                    filter = SCContentFilter(desktopIndependentWindow: window)
                case .display:
                    self.failureReason = "Main display unavailable."
                    guard let display = available.displays.first(where: { $0.displayID == CGMainDisplayID() })
                    else { failed(); return }
                    let bounds = CGDisplayBounds(display.displayID)
                    self.displayID = display.displayID
                    self.capturedBounds = bounds
                    self.watchFocus(on: bounds)
                    if let destination = self.desktopDestination {
                        // Bind the destination (including any disposable-content
                        // restrictions) before the first frame, and recheck it
                        // on the same path as filtered window switches.
                        self.failureReason = "Couldn’t validate the desktop destination."
                        guard self.expectedDisplayID == display.displayID, self.originalFocus == destination,
                              self.requiredFocus == nil, destination.validDestination,
                              let input = DesktopInput(window: nil, owner: nil, bounds: bounds,
                                                       document: nil, trial: nil, foreground: destination, captureOnly: true),
                              input.captureValid, self.startup.expectedInventory.map({ $0 == input.inventory }) ?? true
                        else { failed(); return }
                        self.captureBinding = input
                    }
                    if let focus = self.requiredFocus {
                        // Keep desktop coordinates but exclude every other window,
                        // even during a Space animation.
                        self.failureReason = "Switched window no longer in front."
                        guard self.originalFocus == focus, focus.soleApplication != nil,
                              focus.article?.current != false,
                              let window = available.windows.first(where: {
                                  $0.windowID == focus.window && $0.owningApplication?.processID == focus.owner
                                      && $0.frame == focus.frame && $0.isOnScreen && $0.windowLayer == 0
                              }) else { failed(); return }
                        // Bind restricted content before any pixels can leave
                        // this Mac. The sink remains inactive until the receipt.
                        guard let input = DesktopInput(window: nil, owner: nil, bounds: bounds,
                                                       document: nil, trial: nil, foreground: focus, captureOnly: true),
                              input.captureValid else { failed(); return }
                        self.captureBinding = input
                        filter = SCContentFilter(display: display, including: [window])
                        guard filter.contentRect.size == bounds.size else { failed(); return }
                    } else {
                        filter = SCContentFilter(display: display, excludingWindows: [])
                    }
                }
                let size = filter.contentRect.size
                guard size.width > 0 && size.height > 0 else { failed(); return }
                let scale = min(CGFloat(filter.pointPixelScale), 1920 / size.width, 1080 / size.height)
                let config = SCStreamConfiguration()
                config.width = max(2, Int(size.width * scale) / 2 * 2)
                config.height = max(2, Int(size.height * scale) / 2 * 2)
                if let trial = self.trial {
                    config.ignoreShadowsSingleWindow = true
                    self.articleSize = (Int(trial.viewport.width * scale) / 2 * 2,
                                        Int(trial.viewport.height * scale) / 2 * 2)
                }
                config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
                #if DEBUG && LOCAL_CALCULATOR_SETUP
                // The disposable article adds synchronous single-tab checks
                // to every frame. Limit work at the source so Stop and input
                // can run without skipping validation or retaining old frames.
                if self.trial != nil || self.captureBinding?.inputMode == .reading {
                    config.minimumFrameInterval = CMTime(value: 1, timescale: 10)
                }
                #endif
                config.queueDepth = 3
                config.capturesAudio = false
                config.showsCursor = self.target == .display
                self.failureReason = "Couldn’t create the H.264 encoder."
                self.encoder = try VideoEncoder(width: self.trial == nil ? config.width : self.articleSize.width,
                                                height: self.trial == nil ? config.height : self.articleSize.height)
                self.failureReason = "ScreenCaptureKit couldn’t start capture."
                while true {
                    let stream = SCStream(filter: filter, configuration: config, delegate: self)
                    self.stream = stream
                    try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: .main)
                    do {
                        try await stream.startCapture()
                    } catch {
                        guard self.stream === stream, self.output != nil else { return }
                        #if DEBUG
                        NSLog(CaptureStartup.interrupted(error) ? "Capture startup service interruption." :
                              "Other capture startup failure.")
                        #endif
                        guard self.desktopDestination != nil, Self.unlocked, self.contentValid,
                              self.startup.retry(error) else { throw error }
                        // Replace only the underlying stream. Keep the same binding,
                        // observers, video session, transfer deadline and receipt gate.
                        self.retireFailedStream(stream)
                        guard self.output != nil, self.startup.transferValid else { throw error }
                        #if DEBUG
                        NSLog("Capture service interrupted before first sample. Replacing stream once.")
                        #endif
                        continue
                    }
                    guard self.stream === stream, self.output != nil else {
                        try? await stream.stopCapture()
                        return
                    }
                    self.failureReason = "Capture was interrupted."
                    break
                }
            } catch { self.failure?() }
        }
    }

    private func retireFailedStream(_ failed: SCStream) {
        stream = nil
        try? failed.removeStreamOutput(self, type: .screen)
        // Never wait on an interrupted service before checking the deadline.
        failed.stopCapture(completionHandler: nil)
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard stream === self.stream, type == .screen else { return }
        startup.observedSample()
        guard sample.isValid,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                  as? [[SCStreamFrameInfo: Any]])?.first,
              let status = info[.status] as? Int else { return }
        guard status == SCFrameStatus.complete.rawValue else {
            if status != SCFrameStatus.idle.rawValue && status != SCFrameStatus.started.rawValue {
                failureReason = "Screen capture no longer active."
                failure?()
            }
            return
        }
        #if DEBUG
        pointerTiming?.sample()
        #endif
        guard Self.unlocked, contentValid else { invalidContent("Window or focus changed.", at: .beforeEncode); return }
        if trial != nil {
            func rect(_ key: SCStreamFrameInfo) -> CGRect? {
                if let value = info[key] as? CGRect { return value }
                guard let data = info[key] as? [String: Any] else { return nil }
                return CGRect(dictionaryRepresentation: data as CFDictionary)
            }
            guard let image = sample.imageBuffer, let capturedBounds,
                  let screen = rect(.screenRect), let content = rect(.contentRect),
                  let scale = (info[.scaleFactor] as? NSNumber)?.doubleValue,
                  let contentScale = (info[.contentScale] as? NSNumber)?.doubleValue else {
                failureReason = "Missing page geometry."
                failure?()
                return
            }
            let pixels = CGSize(width: CVPixelBufferGetWidth(image), height: CVPixelBufferGetHeight(image))
            guard DesktopInput.ReadingTrial.validFrame(bounds: capturedBounds, pixels: pixels, screen: screen,
                    content: content, scale: scale, contentScale: contentScale) else {
                failureReason = "Page geometry changed."
                #if DEBUG && LOCAL_CALCULATOR_SETUP
                failureReason += " Frame " + String(describing: pixels) + " screen " + String(describing: screen)
                    + " content " + String(describing: content) + " scales " + String(describing: scale)
                    + " " + String(describing: contentScale)
                #endif
                failure?()
                return
            }
        }
        latest = sample
        encodeLatest()
    }

    private func encodeLatest() {
        guard !busy, let sample = latest, let image = sample.imageBuffer, let encoder else { return }
        busy = true
        latest = nil
        let content: CVPixelBuffer
        if let trial {
            guard let page = trial.article(image, width: articleSize.width, height: articleSize.height)
            else { failure?(); return }
            content = page
        } else { content = image }
        #if DEBUG
        pointerTiming?.encode()
        #endif
        encoder.encode(content, time: sample.presentationTimeStamp) { [weak self] bytes in
            DispatchQueue.main.async {
                guard let self, let output = self.output else { return }
                let frame: Data
                switch EncodedFrame(bytes, valid: self.contentValid) {
                case .failed: self.failureReason = "Frame encoding failed."; self.failure?(); return
                case .invalidContent: self.invalidContent("Window changed during encoding.", at: .afterEncode); return
                case .ready(let data): frame = data
                }
                #if DEBUG
                self.pointerTiming?.validatedFrame()
                #endif
                output(frame) { [weak self] in
                    self?.busy = false
                    self?.encodeLatest()
                }
            }
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.startup.didStop(stream, active: self.stream) else { return }
            #if DEBUG
            NSLog("Capture stream stopped by delegate.")
            #endif
            self.failure?()
        }
    }

    private func removeObservers() {
        originalFocus = nil
        if let observer = focusObserver {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            focusObserver = nil
        }
        observations.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observations.removeAll()
        sessionCheck?.invalidate()
        sessionCheck = nil
    }

    deinit { removeObservers() }

    func stop() {
        removeObservers()
        output = nil
        captureBinding = nil
        failure = nil
        latest = nil
        encoder = nil
        stream?.stopCapture(completionHandler: nil)
        stream = nil
    }
}
