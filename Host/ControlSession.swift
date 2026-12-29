import Foundation

protocol InputSink: AnyObject {
    var available: Bool { get }
    var interrupted: Bool { get }
    var movedWindow: DesktopInput.Foreground? { get }
    func perform(_ action: RemoteAction, before: ContinuousClock.Instant) -> Bool
    func releaseDrag()
}

// Main queue only. A new stream or a fresh owner decision always changes
// the grant. A rejected packet terminates this grant, including any drag.
final class ControlSession {
    let id = UUID()
    private let stream: UUID
    private let sink: InputSink
    private var sequence: UInt64 = 0
    private var lastDrag: ContinuousClock.Instant?
    private(set) var active = true

    init(stream: UUID, sink: InputSink) {
        self.stream = stream
        self.sink = sink
    }

    var interrupted: Bool { sink.interrupted }
    var movedWindow: DesktopInput.Foreground? { sink.movedWindow }

    func eligible(at now: ContinuousClock.Instant = .now) -> Bool {
        active && sink.available && (lastDrag?.duration(to: now) ?? .zero) < .seconds(1)
    }

    func receive(_ packet: ControlPacket, now: Date = Date(), videoDeadline: ContinuousClock.Instant? = nil) -> Bool {
        let age = now.timeIntervalSince(packet.sent)
        guard (-0.5...1.0).contains(age) else {
            #if DEBUG && LOCAL_CALCULATOR_SETUP
            refusal = age < -0.5 ? "Input timestamp ahead of Mac." : "Input arrived too late."
            #endif
            stop()
            return false
        }
        let actionDeadline = ContinuousClock.now.advanced(by: .seconds(min(0.5, 1 - age)))
        let deadline = min(actionDeadline, videoDeadline ?? actionDeadline)
        guard eligible() else {
            #if DEBUG && LOCAL_CALCULATOR_SETUP
            refusal = (sink as? DesktopInput)?.trialIssue ?? "Input target no longer eligible."
            #endif
            stop()
            return false
        }
        guard packet.stream == stream, packet.grant == id, packet.sequence == sequence + 1,
              packet.action.valid(dragging: lastDrag != nil), sink.perform(packet.action, before: deadline) else {
            stop()
            return false
        }
        sequence = packet.sequence
        switch packet.action {
        case .begin, .move: lastDrag = .now
        case .end, .drop: lastDrag = nil
        default: break
        }
        return true
    }

    #if DEBUG && LOCAL_CALCULATOR_SETUP
    var releasedMouseOnStop: Bool { (sink as? DesktopInput)?.releasedMouseOnStop == true }
    private var refusal: String?
    var trialIssue: String? { refusal ?? (sink as? DesktopInput)?.trialIssue }
    #endif

    func stop() {
        active = false
        if lastDrag != nil {
            lastDrag = nil
            sink.releaseDrag()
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
