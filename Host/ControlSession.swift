import Foundation

extension InputFailure {
    var reason: ControlReason {
        switch self {
        case .outsideBounds, .outsideArticle, .outsideEditor: .outside
        case .noWindow, .otherWindow, .windowLookup, .windowMismatch, .appLookup, .elementWindow,
             .unsafeElement, .webField, .systemLookup, .ownerMismatch, .elementMismatch, .dragAnchor,
             .listTarget, .listChanged: .target
        case .inactiveApp, .foreground, .focus, .windowRole, .windowChildren, .windowGeometry,
             .articleChanged, .editorChanged: .focus
        case .takeover: .takeover
        case .late, .dragTimeout, .deadline, .windowSettle: .timeout
        case .monitor, .permission, .locked, .secureInput, .unavailable, .listWrite, .listUnconfirmed: .unavailable
        case .notButton, .unsupported, .dragDestination: .unsupported
        default: .unknown
        }
    }
}

protocol InputSink: AnyObject {
    #if DEBUG
    var clickTarget: ClickTarget? { get }
    #endif
    var inventory: WindowInventory? { get }
    var inputMode: InputMode { get }
    var available: Bool { get }
    var failure: InputFailure? { get }
    var delivery: Delivery? { get }
    var interrupted: Bool { get }
    var movedWindow: DesktopInput.Foreground? { get }
    func perform(_ action: RemoteAction, before: ContinuousClock.Instant) -> Bool
    func releaseDrag()
}

// Main queue only. Sequence includes valid taps discarded before delivery.
// Every actual rejection still terminates the grant, including any drag.
final class ControlSession {
    let id = UUID()
    private let stream: UUID
    private let sink: InputSink
    let label = UInt64.random(in: .min ... .max)
    private(set) var sequence: UInt64 = 0
    private let selectedFrame: CGRect?
    private let desktopEditing: Bool
    private let fieldSkip: Bool
    private(set) var pendingTap: UUID?
    private(set) var needsFocus = false
    private(set) var outsideDeadline: ContinuousClock.Instant?
    var ignoredOutside: Bool { outsideDeadline != nil }
    private var lastDrag: ContinuousClock.Instant?
    private(set) var active = true

    init(stream: UUID, sink: InputSink, selectedFrame: CGRect? = nil, desktopEditing: Bool = false,
         fieldSkip: Bool = false, needsFocus: Bool = false) {
        self.needsFocus = needsFocus
        self.fieldSkip = fieldSkip
        self.desktopEditing = desktopEditing
        self.stream = stream
        self.sink = sink
        self.selectedFrame = selectedFrame
    }

    var interrupted: Bool { sink.interrupted }
    var canPause: Bool { active && !needsFocus && lastDrag == nil && !interrupted && rejection == nil }
    func stillMatches(_ inventory: WindowInventory) -> Bool {
        !interrupted && sink.available && sink.inventory == inventory && !interrupted
    }
    private(set) var delivery: Delivery?
    var movedWindow: DesktopInput.Foreground? { sink.movedWindow }

    private(set) var rejection: InputFailure?
    private(set) var releasedDrag = false
    #if DEBUG
    private(set) var dropBudget: PointerTiming.DropBudget?
    private(set) var clickTarget: ClickTarget?
    #endif

    func ineligible(at now: ContinuousClock.Instant = .now) -> InputFailure? {
        guard active else { return .inactive }
        guard sink.available else { return sink.failure ?? .unavailable }
        if (lastDrag?.duration(to: now) ?? .zero) >= .seconds(1) { return .dragTimeout }
        return nil
    }

    func eligible(at now: ContinuousClock.Instant = .now) -> Bool { ineligible(at: now) == nil }

    private func reject(_ failure: InputFailure) -> Bool {
        if rejection == nil { rejection = failure }
        stop()
        return false
    }

    func receive(_ packet: ControlPacket, now: Date = Date(), videoDeadline: ContinuousClock.Instant? = nil) -> Bool {
        delivery = nil
        outsideDeadline = nil
        #if DEBUG
        dropBudget = nil
        clickTarget = nil
        #endif
        let age = now.timeIntervalSince(packet.sent)
        guard (-0.5...1.0).contains(age) else { return reject(age < -0.5 ? .clockAhead : .late) }
        let received = ContinuousClock.now
        let actionDeadline = received.advanced(by: .seconds(min(0.5, 1 - age)))
        let deadline = min(actionDeadline, videoDeadline ?? actionDeadline)
        if let reason = ineligible() { return reject(reason) }
        guard packet.stream == stream, packet.grant == id else { return reject(.wrongGrant) }
        guard packet.sequence == sequence + 1 else { return reject(.outOfOrder) }
        guard packet.action.valid(dragging: lastDrag != nil) else { return reject(.invalidAction) }
        guard sink.inputMode.permits(packet.action, desktopEditing: desktopEditing) else { return reject(.unsupported) }
        // Queued input predating a skipped tap must never reach an old focus
        // or take the separate outside-window/Dock route.
        guard packet.afterSkip == pendingTap, pendingTap == nil || packet.action.clickMode == .single,
              !needsFocus || !packet.action.usesKeyboard else { return reject(.invalidAction) }
        pendingTap = nil
        if case .click(let point) = packet.action, let frame = selectedFrame, !frame.contains(point) {
            // The display sink verified the exact pinned foreground and display
            // geometry in ineligible(). No hit test or delivery has taken place.
            guard !frame.isEmpty, CGRect(x: 0, y: 0, width: 1, height: 1).contains(frame),
                  !sink.interrupted, ContinuousClock.now < deadline else { return reject(.unavailable) }
            outsideDeadline = deadline
            sequence = packet.sequence
            return true
        }
        #if DEBUG
        let eligibleAt = ContinuousClock.now
        #endif
        let handled = sink.perform(packet.action, before: deadline)
        #if DEBUG
        if packet.action.clickMode != nil { clickTarget = sink.clickTarget }
        if case .drop = packet.action {
            dropBudget = .init(videoLimited: deadline < actionDeadline, received: received.duration(to: deadline),
                               eligible: eligibleAt.duration(to: deadline), finished: ContinuousClock.now.duration(to: deadline))
        }
        #endif
        // A multi-click can stop after the first pair of native events.
        delivery = sink.delivery
        if !handled {
            let reason = sink.failure ?? .delivery
            guard reason == .webField, fieldSkip, case .click(let point) = packet.action,
                  selectedFrame?.contains(point) == true, sink.inputMode == .full, delivery == nil
            else { return reject(reason) }
            guard !interrupted else { return reject(.takeover) }
            guard sink.available else { return reject(sink.failure ?? .unavailable) }
            guard !interrupted else { return reject(.takeover) }
            guard ContinuousClock.now < deadline else { return reject(.deadline) }
            pendingTap = UUID()
            needsFocus = true
            sequence = packet.sequence
            return true
        }
        if case .click = packet.action, delivery == .focus { needsFocus = false }
        sequence = packet.sequence
        switch packet.action {
        case .begin, .move: lastDrag = .now
        case .end, .drop: lastDrag = nil
        default: break
        }
        return true
    }

    #if DEBUG
    var releasedMouseOnStop: Bool { (sink as? DesktopInput)?.releasedMouseOnStop == true }
    #endif
    #if DEBUG && LOCAL_CALCULATOR_SETUP
    var trialIssue: String? { (sink as? DesktopInput)?.trialIssue }
    #endif

    func stop() {
        active = false
        pendingTap = nil
        if lastDrag != nil {
            lastDrag = nil
            sink.releaseDrag()
            releasedDrag = true
        }
    }

    deinit { stop() }
}

// Prepare mouse-up before mouse-down. The watchdog runs even while a target
// application blocks the main thread in an accessibility query.
final class DragRelease {
    private let lock = NSLock()
    private var pending: (() -> Void)?
    private var generation = 0
    private var expired = false
    private let timeout: TimeInterval

    init(timeout: TimeInterval = 1) { self.timeout = timeout }

    var timedOut: Bool { lock.withLock { expired } }

    func post(_ action: RemoteAction, event: () -> Void, release: @escaping () -> Void) -> Bool {
        lock.withLock {
            guard !expired else { return false }
            switch action {
            case .click, .begin: guard pending == nil else { return false }
            case .move, .drop: guard pending != nil else { return false }
            default: return false
            }
            generation += 1
            let number = generation
            pending = release
            event()
            if case .drop = action {
                pending = nil
                release()
                return true
            }
            DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + timeout) { [weak self] in
                guard let self else { return }
                self.lock.withLock {
                    if number == self.generation, let pending = self.pending {
                        self.expired = true
                        self.pending = nil
                        pending()
                    }
                }
            }
            return true
        }
    }

    @discardableResult
    func finish() -> Bool {
        lock.withLock {
            guard let release = pending else { return false }
            release()
            pending = nil
            return true
        }
    }

    deinit { finish() }
}
