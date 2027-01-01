import Foundation

// Local detail only. Never encode the underlying system error or element.
enum InputFailure: String, Error {
    case late, clockAhead, inactive, unavailable, dragTimeout, wrongGrant, outOfOrder, invalidAction, delivery
    case articleChanged, editorChanged, takeover, monitor, permission, locked, secureInput, inactiveApp
    case modifier, foreground, focus, windowRole, windowChildren, windowGeometry
    case dragAnchor, dragDestination, windowWrite, windowSettle
    case outsideBounds, noWindow, otherWindow, windowLookup, windowMismatch
    case appLookup, elementWindow, unsafeElement, webField, systemLookup, ownerMismatch, elementMismatch
    case deadline, outsideEditor, outsideArticle, unsupported, notButton, buttonSetup, buttonPress, buttonUnconfirmed
    case listTarget, listChanged, listWrite, listUnconfirmed
}

// First failed element check, independent of the input refusal sent to the phone.
enum ElementCheck: String {
    case role, subroleRead, subroleType, secure, textArea, comboBox
    case addressApp, addressOwner, addressRole, addressWindow, addressGroup, addressToolbar
    case toolbarWindow, addressIdentifier, addressSubrole
    case clickRole, linkParent, fieldRegion, fieldFocus, fieldCover, fieldPresentation
    case focusFrame, focusTimeout, focusWritable, focusTarget, focusHit, focusIdentity, focusGeometry
}

// Mac-local classification of a failed window check during selection or
// capture. A successful Dock fallback discards the preliminary miss.
enum WindowMiss: String {
    case currentUnavailable, currentMismatch
    case lookup, application, focus, geometry, localHit, systemHit, hitMismatch, document
    case main, changed, children, inventory, occlusion
    case windowList, noDocument, multipleDocuments, differentDocument
    case pinnedCannotComplete, pinnedInvalid, pinnedMissing, pinnedError, pinnedType, pinnedUnexpectedRole
    case siblingCannotComplete, siblingInvalid, siblingMissing, siblingError, siblingType, siblingUnexpectedRole
    case siblingInvalidFocus, siblingInvalidModal, siblingInvalidMain
    case pinnedFocused, pinnedModal, pinnedMain, siblingFocused, siblingModal, siblingMain
}

// A Dock tap can first miss the exposed-window check. Keep both stages.
struct SelectionMiss {
    enum Dock: String { case hit, launch, application, window, geometry, inventory, occlusion }
    var window: WindowMiss?
    var dock: Dock?
}

enum CapturePhase: String { case session, beforeEncode, afterEncode }

enum ControlReason: String, Codable {
    case outside, target, focus, takeover, timeout, unavailable, unsupported, unknown
    case disabled, context, switching, stopped, disconnected, suspended, captureFailed, switchFailed

    var explanation: String {
        switch self {
        case .outside: "That point was outside the approved window."
        case .target: "The Mac couldn’t verify the click target."
        case .focus: "The approved window changed or lost focus."
        case .takeover: "The Mac detected local input."
        case .timeout: "Remote input timed out."
        case .unavailable: "Mac input is unavailable."
        case .unsupported: "That action isn’t allowed here."
        case .disabled: "Control was turned off on the Mac."
        case .context: "Control ended after the right-click."
        case .switching: "Switching windows…"
        default: "Control ended."
        }
    }

    var normal: Bool {
        switch self {
        case .disabled, .context, .switching, .stopped: true
        default: false
        }
    }
}

// This optional field can explain a transition but can never authorize one.
// Even a future, malformed notice must allow a nil grant to take effect.
struct ControlNotice: Codable, Equatable {
    let label: UInt64?
    let reason: ControlReason?
    let trigger: UInt64?

    init(label: UInt64?, reason: ControlReason? = nil, trigger: UInt64? = nil) {
        self.label = label
        self.reason = reason
        self.trigger = trigger
    }

    init(from decoder: Decoder) throws {
        let fields = try? decoder.container(keyedBy: CodingKeys.self)
        label = try? fields?.decode(UInt64.self, forKey: .label)
        reason = try? fields?.decode(ControlReason.self, forKey: .reason)
        trigger = try? fields?.decode(UInt64.self, forKey: .trigger)
    }

    func matched(to expected: UInt64?, sent: UInt64) -> ControlNotice {
        guard let expected, expected == label, let reason,
              trigger.map({ $0 > 0 && $0 <= sent }) ?? true else {
            return ControlNotice(label: expected, reason: .unknown)
        }
        return ControlNotice(label: expected, reason: reason, trigger: trigger)
    }
}

enum Delivery: String { case posted, press, focus, scrollbar, reposition, selection }

enum GestureKind: String { case tap, pan, pinch, drag, scroll, aim, contact }
enum GestureResult: String { case ended, cancelled, multiple, margin, viewOnly, unavailable }
struct GestureSummary {
    var kind: GestureKind = .contact
    var result: GestureResult = .ended
    var fingers = 1
    var overlay = false
    var landscape = false
    var zoomed = false
    var trackpad = false
    var margin = false
    var revision = 0
    var clampedX = false
    var clampedY = false
}

#if DEBUG
// Reading and switched desktop grants. Sample the queue independently of input, without
// recording event times, coordinates, page data or keyboard cadence.
final class PointerTiming {
    struct DropBudget {
        let videoLimited: Bool
        let received, eligible, finished: Duration
    }
    var drop: DropBudget?
    private var due: ContinuousClock.Instant?
    private var queueDelay = Duration.zero
    private var longestCheck = Duration.zero
    private var oldestScroll: Duration?
    private var oldestClick: Duration?
    private var longestClickBody: Duration?
    private(set) var samples = 0
    private(set) var encoded = 0
    private var validated = 0

    func start() {
        due = ContinuousClock.now.advanced(by: .milliseconds(200))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self else { return }
            self.measureQueue(at: .now)
            self.start()
        }
    }

    private func measureQueue(at time: ContinuousClock.Instant) {
        if let due { queueDelay = max(queueDelay, due.duration(to: time)) }
    }

    func checked(_ duration: Duration) { longestCheck = max(longestCheck, duration) }
    func sample() { samples = min(9999, samples + 1) }
    func encode() { encoded = min(9999, encoded + 1) }
    func validatedFrame() { validated = min(9999, validated + 1) }

    func scroll(age: TimeInterval, received: ContinuousClock.Instant) {
        // A packet can be dequeued before the overdue probe itself.
        measureQueue(at: received)
        let value = Duration.seconds(min(2, max(-1, age)))
        oldestScroll = max(oldestScroll ?? value, value)
    }

    func click(age: TimeInterval, received: ContinuousClock.Instant, bodyDelay: Duration?) {
        measureQueue(at: received)
        let value = Duration.seconds(min(2, max(-1, age)))
        oldestClick = max(oldestClick ?? value, value)
        if let bodyDelay { longestClickBody = max(longestClickBody ?? .zero, bodyDelay) }
    }

    var captureSummary: String {
        "complete=\(samples) encodeStarts=\(encoded) validated=\(validated)"
    }

    var summary: String? {
        guard oldestScroll != nil || oldestClick != nil || drop != nil else { return nil }
        func band(_ d: Duration) -> String {
            if d < .zero { return "ahead" }
            for ms in [50, 100, 250, 500, 1000] where d < .milliseconds(ms) { return "<\(ms)ms" }
            return "1s+"
        }
        let click = oldestClick.map { "peakClickAge=\(band($0)) " } ?? ""
        let body = longestClickBody.map { "peakClickBody=\(band($0)) " } ?? ""
        let scroll = oldestScroll.map { "peakScrollAge=\(band($0)) " } ?? ""
        func remaining(_ duration: Duration) -> String { duration <= .zero ? "expired" : band(duration) }
        let budget = drop.map {
            "dropLimit=\($0.videoLimited ? "video" : "input") remainingAtReceipt=\(remaining($0.received)) " +
            "afterEligibility=\(remaining($0.eligible)) afterDeliveryCheck=\(remaining($0.finished)) "
        } ?? ""
        return click + body + scroll + budget + "peakQueueDelay=\(band(queueDelay)) " +
            "peakCaptureCheck=\(band(longestCheck)) " + captureSummary
    }
}

// Per click, with the existing grant and sequence. No element values, app
// identifiers, coordinates, accessibility objects or strings from the target.
struct ClickTarget {
    enum App: String { case safari, textEdit, calculator, finder, other }
    enum Region: String { case unknown, toolbar, web, window }
    enum Element: String { case unknown, field, text, document, button, checkbox, link, group, other }

    let app: App
    var region: Region = .unknown
    var element: Element = .unknown
    var failed: ElementCheck?
    private(set) var address = false

    // Rechecks can encounter a different field at the same point.
    mutating func verifiedAddress(original: Bool) {
        guard original, app == .safari, region == .toolbar, element == .text || element == .field else { return }
        address = true
    }

    var summary: String {
        " app=\(app.rawValue) region=\(region.rawValue) element=\(element.rawValue)" +
            (address ? " address=verified" : "") +
            (failed.map { " failed=\($0.rawValue)" } ?? "")
    }
}

// Main queue. Only closed categories and numbers cross the recording boundary.
// No per-key or per-ack entries, even temporarily.
final class ControlHistory {
    enum Event: String {
        case drawerOpen, drawerClosed, direct, trackpad, fit, stale, backpressure, switching, dock, windowSelection
        case stopped, disconnected, suspended, picture, viewing, switchFailed, captureFailed
    }
    enum Origin: String { case packet, timer, operatorAction, peer, lifecycle, transition }
    private var events = [String]()
    private var dropped = 0
    private var started = ContinuousClock.now
    private var frame: ContinuousClock.Instant?
    private var count = 0
    private var ignored: UInt64 = 0
    private var fields: UInt64 = 0
    private var keyboard = 0
    private var gestures = 0
    private var lastMotion: (kind: String, start: UInt64)?
    private(set) var incidents = [String]()
    private(set) var normal: String?
    private var lifecycle: String?
    private(set) var recheck: String?
    func recordRecheck(_ label: UInt64, handled: UInt64) {
        recheck = "recheck " + String(label, radix: 16) + " handled=\(handled)"
    }
    private var boundaries = [String]()
    var report: String {
        (incidents + [lifecycle, normal, recheck].compactMap { $0 } + [boundaries.joined(separator: " ")]).joined(separator: "\n")
    }
    var hasReport: Bool { !incidents.isEmpty || normal != nil || lifecycle != nil }

    func picture() {
        if frame == nil { note(.picture) }
        frame = .now
    }

    private func band(_ age: Duration) -> String {
        age < .seconds(1) ? "<1s" : age < .seconds(5) ? "1-5s" : "5s+"
    }

    private func append(_ item: String) {
        if events.count == 256 { events.removeFirst(); dropped += 1 }
        events.append("\(band(started.duration(to: .now))) \(item)")
        lastMotion = nil
    }

    func note(_ event: Event) {
        switch event {
        case .viewing, .stopped, .disconnected, .suspended, .switching, .switchFailed, .captureFailed:
            frame = nil
            boundaries = Array((boundaries + [event.rawValue]).suffix(8))
        default: break
        }
        append(event.rawValue)
    }

    func begin(_ scope: CaptureTarget?, switching: Bool) {
        started = .now
        events.removeAll(keepingCapacity: true)
        dropped = 0
        count = 0
        ignored = 0
        fields = 0
        gestures = 0
        keyboard = 0
        append("grant \(scope?.rawValue ?? "unknown") switch=\(switching)")
    }

    func action(_ action: RemoteAction, sequence: UInt64, age: TimeInterval? = nil,
                delivery: Delivery? = nil, handled: Bool = true, target: ClickTarget? = nil) {
        count += 1
        let kind: String
        switch action {
        case .delete, .text, .key: keyboard += 1; lastMotion = nil; return
        case .click: kind = "click"
        case .modifiedClick(_, let mode): kind = mode.rawValue
        case .move: kind = "move"
        case .scroll: kind = "scroll"
        case .begin: kind = "begin"
        case .end: kind = "end"
        case .drop: kind = "drop"
        }
        let motion = kind == "move" || kind == "scroll"
        let start = motion && lastMotion?.kind == kind ? lastMotion?.start : nil
        if start != nil { events.removeLast() }
        let span = start.map { "\($0)-" } ?? ""
        let delay = age.map { $0 < -0.5 ? " ahead" : $0 > 1 ? " late" : " timely" } ?? ""
        let method = delivery.map { (handled ? " " : " attempted=") + $0.rawValue } ?? ""
        let detail = action.clickMode != nil ? target?.summary ?? "" : ""
        append("\(kind)#\(span)\(sequence)\(delay)\(method)\(detail)")
        if motion { lastMotion = (kind, start ?? sequence) }
    }

    func skipField(_ sequence: UInt64) {
        fields += 1
        append("skippedField#\(sequence)")
    }

    func ignoreOutside(_ sequence: UInt64, miss: SelectionMiss = SelectionMiss()) {
        ignored += 1
        append("ignoredOutside#\(sequence)" + (miss.window.map { " window=\($0.rawValue)" } ?? "") +
               (miss.dock.map { " dock=\($0.rawValue)" } ?? ""))
    }

    func captureMiss(_ phase: CapturePhase, _ window: WindowMiss) {
        append("capture=\(phase.rawValue) window=\(window.rawValue)")
    }

    func gesture(_ g: GestureSummary, before: UInt64, after: UInt64) {
        gestures += 1
        let commands = after > before ? "\(before + 1)-\(after)" : "none"
        let clamps = (g.clampedX ? "X" : "") + (g.clampedY ? "Y" : "")
        append("g\(gestures) \(g.trackpad ? "trackpad" : "direct") \(g.kind.rawValue) \(g.result.rawValue) " +
               "fingers=\(g.fingers) overlay=\(g.overlay) \(g.landscape ? "wide" : "tall") " +
               "v\(g.revision) \(g.zoomed ? "zoom" : "fit") \(g.margin ? "margin" : "image") " +
               "clamp=\(clamps.isEmpty ? "none" : clamps) commands=\(commands)")
    }

    func finish(_ notice: ControlNotice, origin: Origin, handled: UInt64, releaseRequested: Bool? = nil,
                check: InputFailure? = nil, pointerTiming: PointerTiming? = nil) {
        let reason = notice.reason ?? .unknown
        let tag = notice.label.map { String($0, radix: 16) } ?? "unmatched"
        let trigger = notice.trigger.map(String.init) ?? "none"
        let age = frame.map { band($0.duration(to: .now)) } ?? "unknown"
        let detail = check.map { " check=\($0.rawValue)" } ?? ""
        let release = releaseRequested.map { " releaseRequested=\($0)" } ?? ""
        let skipped = ignored == 0 ? "" : " ignored=\(ignored)"
        let missed = fields == 0 ? "" : " fields=\(fields)"
        let header = "v1 \(tag) \(origin.rawValue) \(reason.rawValue)\(detail) trigger=\(trigger) " +
            "actions=\(count) handled=\(handled - min(handled, ignored + fields))\(skipped)\(missed) keyboard=\(keyboard)\(release) " +
            "frame=\(age) eventsDropped=\(dropped)"
        let timing = pointerTiming?.summary ?? (count == 0 ? pointerTiming?.captureSummary : nil)
        let snapshot = ([header] + [timing].compactMap { $0 } + events).joined(separator: "\n")
        if reason == .disconnected || reason == .suspended { lifecycle = snapshot }
        else if reason.normal { normal = snapshot }
        else { incidents = Array((incidents + [snapshot]).suffix(2)) }
    }
}
#endif
