import AppKit
import Combine
import Foundation
import Network

final class HostModel: ObservableObject {
    enum State: Equatable {
        case idle, preparing, inviting(Invitation), verifying(String, Invitation), saving(Trust)
        case chooseNetwork([String]), paired, confirming, connected, revocationFailed, error(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var trust: Trust?
    @Published private(set) var sharing: CaptureTarget?
    @Published private(set) var captureError: String?
    @Published private(set) var restriction: CaptureTarget?
    @Published private(set) var displayed = false
    private var inputVersion = InputVersion.strict
    private var peerEditKeys = false
    private var peerFieldSkip = false
    private var peerRecheck = false
    @Published private(set) var recheckAllowed = false
    private struct Recheck {
        let grant: UUID
        let inventory: WindowInventory
        let deadline: ContinuousClock.Instant
        var cleared = false
    }
    private var recheck: Recheck?
    @Published private(set) var controlledApp: String?
    @Published private(set) var desktopControl = false
    var controlEnabled: Bool { controlledApp != nil }
    #if DEBUG
    @Published private(set) var moving = false
    @Published private(set) var mouseUpOnStop = false
    #endif
    typealias Focus = DesktopInput.Foreground
    struct Navigation {
        var current: () -> Focus? = { Focus.current(on: CGDisplayBounds(CGMainDisplayID())) }
        var valid: (Focus) -> Bool = { $0.validDestination }
        var activate: (Focus) -> Bool = { $0.soleApplication?.activate(options: []) == true }
        var awaitingSpace: (Focus) -> Bool = { $0.awaitingSpace }
        var sliding: (Focus, Focus, CGRect) -> Bool = { $0.slidingFrom($1, on: $2) }
        var capture: (Focus) -> VideoSource = { DisplayStream(.display, requiredFocus: $0) }
        var desktopCapture: (Focus, CGDirectDisplayID) -> VideoSource = {
            DisplayStream(.display, desktopDestination: $0, expectedDisplayID: $1)
        }
        var appAction: (CGPoint, Focus, Focus?, inout SelectionMiss) -> DesktopInput.AppAction? = DesktopInput.appAction
        var dockOrigin: (Focus) -> Focus? = { $0.dockOrigin() }
        var watchSelection: (Focus, @escaping () -> Void) -> AnyCancellable? = DisplayStream.watchSelection
        var displayID: () -> CGDirectDisplayID = CGMainDisplayID
        var approvalMonitor: (Focus) -> InputSink? = { focus in
            guard CGPreflightScreenCaptureAccess() else { return nil }
            return DesktopInput(window: nil, owner: nil, bounds: CGDisplayBounds(CGMainDisplayID()),
                                document: nil, trial: nil, foreground: focus)
        }
        var now: () -> ContinuousClock.Instant = { .now }
    }
    private let navigation: Navigation
    @Published private(set) var destinations: [Focus] = []
    var alternate: Focus? { destinations.first }
    @Published private(set) var switchingTo: String?
    private var transfer: Timer?
    private var activationObserver: NSObjectProtocol?
    private var moveObserver: AnyCancellable?
    private var approvedFocus: Focus?
    // One possible return after a Dock departure. Keep observing the
    // original window while it is offscreen, including between focus polls.
    private final class ReturnWindow {
        let origin: Focus
        let destination: Focus
        let display: CGDirectDisplayID
        var observer: AnyCancellable?
        var changed = false
        var abort: (() -> Void)?
        init(_ origin: Focus, destination: Focus, display: CGDirectDisplayID) {
            self.origin = origin
            self.destination = destination
            self.display = display
        }
    }
    private var returnWindow: ReturnWindow?
    // Disabling control clears the switch list, not the capture boundary.
    private var pinnedCapture: Focus?

    struct ControlRequest: Equatable {
        let destinations: [Focus]
        var alternate: Focus? { destinations.first }
        var title: String {
            if destinations.count == 2 {
                return "Allow iPhone Switching and Control: " + ([label] + destinations.map(\.name)).joined(separator: ", ")
            }
            if let alternate {
                return "Allow This iPhone to Switch Between and Control " + label + " and " + alternate.name
            }
            return "Allow This iPhone to Control " + label
        }
        let target: CaptureTarget
        let offersDesktop: Bool
        let offersRecheck: Bool
        let foreground: DesktopInput.Foreground?
        var label: String { foreground?.name ?? target.rawValue }
        fileprivate let stream: UUID
        fileprivate let decision: UUID
    }
    private var decision = UUID()
    @Published private(set) var oneUse: OneUse?
    // One passive prompt per view-only interval. This identifier is unrelated
    // to the stream, grant, operator decision and diagnostic label.
    private var requestID: UUID?
    private var promptTimer: Timer?
    @Published private(set) var pendingRequest: UUID?
    private var requestedOffer: ControlRequest?
    private var requestDeadline = ContinuousClock.now
    @Published private(set) var controlExplanation: String?
    #if DEBUG
    private(set) var history = ControlHistory()
    func clearReport() {
        guard sharing == nil else { return }
        history = ControlHistory()
        mouseUpOnStop = false
        objectWillChange.send()
    }
    #endif
    private var control: ControlSession?
    private var controlCheck: Timer?
    private var streamID = UUID()
    private var delivered = false
    private var resumeEncoder: (() -> Void)?
    private var receiptTimeout: DispatchWorkItem?
    private var receiptDeadline: ContinuousClock.Instant?
    private var videoCurrent: Bool { receiptDeadline.map { .now < $0 } ?? true }

    private func videoExpired() {
        stopSharing(.captureFailed)
        captureError = "The iPhone stopped accepting video. Start sharing again."
    }
    private var source: VideoSource?
    private var listener: NWListener?
    private var peer: Channel?
    private var waitingReconnect: NWConnection?
    private var silence: DispatchWorkItem?
    private var expiry: DispatchWorkItem?
    #if DEBUG
    private var revealStart: ContinuousClock.Instant?
    @Published private(set) var scanBound: Duration?
    #endif

    private var termination: NSObjectProtocol?
    private let store: PairingStore
    private let network: PairingNetwork

    init(store: PairingStore = .keychain, network: PairingNetwork = PairingNetwork(),
         navigation: Navigation = Navigation()) {
        self.navigation = navigation
        self.store = store
        self.network = network
        termination = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.shutdown() }
        restore()
    }

    deinit {
        promptTimer?.invalidate()
        cancelTransfer()
        if let termination { NotificationCenter.default.removeObserver(termination) }
    }

    func restore() {
        guard state != .revocationFailed else { return }
        stop()
        do {
            trust = try store.load()
            if let trust {
                listen(address: trust.address, key: trust.key, invitation: nil)
            } else {
                state = .idle
            }
        } catch { state = .error("Couldn’t read pairing from Keychain.") }
    }

    func invite() {
        guard trust == nil, state == .idle else { return }
        let addresses = network.links().map(\.address)
        guard let address = addresses.first else {
            state = .error("Connect to a private network and retry.")
            return
        }
        if addresses.count > 1 {
            state = .chooseNetwork(addresses)
        } else {
            begin(address)
        }
    }

    func choose(_ address: String) {
        guard case .chooseNetwork(let choices) = state, choices.contains(address) else { return }
        begin(address)
    }

    private func begin(_ address: String) {
        let invitation = Invitation(address: address)
        let timer = DispatchWorkItem { [weak self] in
            guard let self, self.trust == nil else { return }
            self.cancel()
            self.state = .error("Invitation expired. Start again.")
        }
        expiry = timer
        listen(address: address, key: invitation.secret, invitation: invitation)
        DispatchQueue.main.asyncAfter(deadline: .now() + invitation.expires.timeIntervalSinceNow, execute: timer)
    }

    private func listen(address: String, key: Data, invitation: Invitation?) {
        state = .preparing
        guard network.links().contains(where: { $0.address == address }) else {
            state = .error("Mac network address changed. Reconnect to the original LAN or revoke.")
            return
        }
        do {
            let server = try network.listener(address, key)
            listener = server
            server.stateUpdateHandler = { [weak self, weak server] status in
                guard let self, let server, server === self.listener else { return }
                switch status {
                case .ready:
                    guard self.state == .preparing else { return }
                    #if DEBUG
                    if invitation != nil { self.revealStart = .now }
                    #endif
                    self.state = invitation.map(State.inviting) ?? .paired
                case .failed:
                    self.stop()
                    self.state = .error("Can’t listen on the local network.")
                default: break
                }
            }
            server.newConnectionHandler = { [weak self, weak server] connection in
                guard let self, let server, server === self.listener else { connection.cancel(); return }
                guard self.peer == nil else {
                    // The phone may resume before a cancelled handshake has
                    // drained. Hold at most one unopened connection, and only
                    // until that handshake closes or starts authentication.
                    if self.state == .paired, self.waitingReconnect == nil {
                        self.waitingReconnect = connection
                    } else { connection.cancel() }
                    return
                }
                self.accept(connection)
            }
            server.start(queue: .main)
        } catch { stop(); state = .error("Couldn’t start pairing. Try again.") }
    }

    private func accept(_ connection: NWConnection) {
        decision = UUID()
        let channel = Channel(connection)
        peer = channel
        channel.onMessage = { [weak self, weak channel] message in
            guard let self, let channel, self.peer === channel else { return }
            // A busy main queue can delay the timer beyond the deadline.
            if !self.videoCurrent { self.videoExpired() }
            switch (self.state, message) {
            case (.inviting(var invitation), .request) where invitation.claim():
                #if DEBUG
                self.scanBound = self.revealStart?.duration(to: .now)
                #endif
                self.listener?.cancel()
                self.listener = nil
                let code = String(format: "%06d", Int.random(in: 0...999999))
                self.state = .verifying(code, invitation)
                channel.send(.compare(code))
            case (.saving(let pending), .saved):
                do {
                    try self.store.save(pending)
                    self.trust = pending
                    self.expiry?.cancel()
                    self.restriction = nil
                    self.state = .confirming
                    self.expectHeartbeat(channel)
                    channel.send(.authenticated)
                } catch {
                    self.cancel()
                    self.state = .error("Couldn’t save pairing on this Mac. Start again.")
                }
            case (.paired, .reconnectScoped(let only, let compatible)):
                if only != nil || compatible != true { self.oneUse = nil }
                self.waitingReconnect?.cancel()
                self.waitingReconnect = nil
                if only != nil { self.destinations = [] }
                self.restriction = only
                self.state = .confirming
                self.expectHeartbeat(channel)
                channel.send(.authenticated)
            case (.confirming, .ping), (.connected, .ping):
                self.expectHeartbeat(channel)
                channel.send(.pong)
                if self.state == .confirming {
                    self.state = .connected
                    if let arm = self.oneUse, self.checkApproval(arm) {
                        arm.offer = .view(UUID())
                        channel.send(.oneUse(arm.offer))
                    }
                }
            case (.connected, .redeem(let offer)):
                self.redeem(offer)
            case (.connected, .displayed(let id, let version, let editKeys, let recheck, let fieldSkip)):
                if self.delivered, self.source != nil, self.streamID == id, !self.displayed {
                    self.inputVersion = InputVersion(peer: version)
                    self.peerEditKeys = editKeys == true
                    self.peerFieldSkip = fieldSkip == true
                    self.peerRecheck = recheck == true
                    self.displayed = true
                    if let arm = self.oneUse, arm.monitor != nil, self.checkApproval(arm),
                       arm.allowsControl, self.offer?.offersDesktop == true {
                        arm.offer = .control(UUID(), stream: id)
                        channel.send(.oneUse(arm.offer))
                    }
                }
            case (.connected, .askForControl(let id)):
                self.receiveControlRequest(id)
            case (.connected, .clearedForRecheck(let stream, let grant, let idle)):
                guard let check = self.recheck else { return }
                guard self.transferToken == stream, check.grant == grant, !check.cleared, idle
                else { self.stopSharing(.switchFailed); return }
                self.recheck?.cleared = true
            case (.connected, .switchApp(let stream, let grant, let sent)):
                self.switchApp(stream: stream, grant: grant, sent: sent)
            case (.connected, .input(let packet)):
                if self.recheck != nil { self.stopSharing(.switchFailed); return }
                guard let control = self.control, packet.stream == self.streamID, packet.grant == control.id
                else {
                    #if DEBUG
                    self.history.note(.stale)
                    #endif
                    return
                }
                let now = Date()
                #if DEBUG
                let received = ContinuousClock.now
                #endif
                let accepted = control.receive(packet, now: now, videoDeadline: self.receiptDeadline)
                #if DEBUG
                if let timing = (self.source as? DisplayStream)?.pointerTiming {
                    let age = now.timeIntervalSince(packet.sent)
                    timing.drop = control.dropBudget
                    switch packet.action {
                    case .scroll: timing.scroll(age: age, received: received)
                    case .click: timing.click(age: age, received: received, bodyDelay: channel.clickBodyDelay)
                    default: break
                    }
                }
                self.history.action(packet.action, sequence: packet.sequence, age: now.timeIntervalSince(packet.sent),
                                    delivery: control.delivery, handled: accepted, target: control.clickTarget)
                #endif
                guard accepted else {
                    #if DEBUG && LOCAL_CALCULATOR_SETUP
                    self.captureError = control.trialIssue ?? control.rejection?.rawValue ?? "Input rejected during delivery."
                    #endif
                    self.endControl(.packet, failure: control.rejection, trigger: packet.sequence)
                    return
                }
                if let token = control.pendingTap {
                    guard self.desktopControl, let from = self.approvedFocus, self.source?.foreground == from,
                          self.control === control, !control.interrupted else { self.stopSharing(.switchFailed); return }
                    #if DEBUG
                    self.history.skipField(packet.sequence)
                    #endif
                    channel.send(.skippedField(control.id, packet.sequence, token))
                    return
                }
                if control.ignoredOutside {
                    let previous = self.returnWindow
                    self.returnWindow = nil
                    if self.desktopControl {
                        guard let from = self.approvedFocus, self.source?.foreground == from else {
                            self.stopSharing(.switchFailed)
                            return
                        }
                    }
                    var miss = SelectionMiss()
                    if self.desktopControl, case .click(let point) = packet.action,
                       let from = self.approvedFocus,
                       let selection = self.navigation.appAction(point, from, previous?.origin, &miss) {
                        if selection.kind == .refusedReturn {
                            self.stopSharing(.switchFailed)
                            return
                        }
                        if selection.kind == .returning {
                            guard let previous, !previous.changed, previous.destination == from,
                                  previous.display == self.navigation.displayID(),
                                  selection.destination == previous.origin,
                                  selection.destination?.accessories == previous.origin.accessories,
                                  selection.destination?.returnApplication == previous.origin.returnApplication
                            else { self.stopSharing(.switchFailed); return }
                        }
                        guard selection.destination?.owner != from.owner, self.control === control,
                              control.eligible(), !control.interrupted,
                              self.navigation.current() == from else { self.stopSharing(.switchFailed); return }
                        #if DEBUG
                        self.history.note(selection.kind == .window ? .windowSelection : .dock)
                        #endif
                        self.transition(control, from: from, to: selection.destination, moving: false,
                                        selection: selection, sent: packet.sent,
                                        returning: selection.kind == .returning ? previous : nil)
                        return
                    }
                    #if DEBUG
                    self.history.ignoreOutside(packet.sequence, miss: miss)
                    #endif
                    channel.send(.ignoredOutside(control.id, packet.sequence))
                    return
                }
                #if DEBUG
                if case .move = packet.action, !self.moving { self.moving = true }
                if packet.action.finishesDrag { self.moving = false }
                #endif
                channel.send(.applied(control.id, packet.sequence,
                                      focused: self.peerFieldSkip && control.delivery == .focus ? true : nil))
                if let moved = control.movedWindow {
                    guard case .drop = packet.action, self.sharing == .display,
                          let from = self.approvedFocus,
                          let destination = moved.afterDrop(from: from, desktop: self.desktopControl),
                          !control.interrupted, self.navigation.current() == destination,
                          self.navigation.valid(destination) else { self.stopSharing(.switchFailed); return }
                    self.transition(control, from: from, to: destination, moving: true)
                } else if packet.action.clickMode == .secondary {
                    // A context menu is outside the approved window.
                    self.endControl(.context, trigger: packet.sequence)
                }
            case (.connected, .acceptedFrame(let id)):
                guard self.streamID == id else { return }
                if self.resumeEncoder != nil { self.delivered = true }
                let resume = self.resumeEncoder
                self.receiptTimeout?.cancel()
                self.receiptTimeout = nil
                self.receiptDeadline = nil
                self.resumeEncoder = nil
                resume?()
            default: channel.close()
            }
        }
        channel.onClose = { [weak self, weak channel] in
            guard let self, let channel, self.peer === channel else { return }
            self.silence?.cancel()
            self.stopSharing(.disconnected)
            #if DEBUG
            self.history.note(.disconnected)
            #endif
            self.peer = nil
            if case .saving = self.state {
                self.stop()
                self.state = .error("Pairing was interrupted. Check the phone, then try again.")
            } else if self.listener == nil { self.restore() }
            else if self.trust != nil {
                self.state = .paired
                if let next = self.waitingReconnect {
                    self.waitingReconnect = nil
                    self.accept(next)
                }
            }
        }
        // Bound even a ready transport that never sends a reconnect request.
        if state == .paired { expectHeartbeat(channel) }
        channel.start()
    }

    func allow() {
        guard case .verifying(_, let invitation) = state, let peer, let expiry, !expiry.isCancelled else { return }
        guard invitation.canApprove(), network.links().contains(where: { $0.address == invitation.address }) else {
            cancel()
            state = .error("Invitation or network changed. Start again.")
            return
        }
        let approved = Trust(address: invitation.address, key: Invitation.randomKey())
        // Commit host trust only after the phone confirms its own Keychain write.
        expiry.cancel()
        let timer = DispatchWorkItem { [weak self] in
            guard let self, case .saving = self.state else { return }
            self.cancel()
            self.state = .error("Pairing wasn’t confirmed. Start again.")
        }
        self.expiry = timer
        state = .saving(approved)
        DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: timer)
        peer.send(.approved(approved.key))
    }

    func cancel() {
        guard trust == nil else { return }
        stop(final: .denied)
        state = .idle
    }

    private func expectHeartbeat(_ channel: Channel) {
        silence?.cancel()
        let timeout = DispatchWorkItem { [weak channel] in channel?.close() }
        silence = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 7, execute: timeout)
    }

    func selectAlternate() {
        guard state == .paired, trust != nil, sharing == nil, oneUse == nil else { return }
        guard destinations.count < 2 else { return }
        guard let focus = navigation.current(),
              destinations.allSatisfy({ $0.owner != focus.owner && $0.name != focus.name }),
              let selected = focus.selected(), navigation.valid(selected), navigation.current() == focus else {
            captureError = "Bring one eligible window to the front."
            return
        }
        captureError = nil
        destinations.append(selected)
    }

    func clearDestinations() {
        guard state == .paired, sharing == nil else { return }
        destinations = []
    }

    func startSharing(_ capture: VideoSource) {
        guard switchingTo == nil, oneUse == nil else { return }
        if capture.target != .display { destinations = [] }
        startCapture(capture)
    }

    private func startCapture(_ capture: VideoSource, on expectedDisplay: CGDirectDisplayID? = nil,
                              stream: UUID = UUID()) {
        guard state == .connected, trust != nil, let channel = peer, source == nil else { return }
        guard restriction == nil || capture.target == restriction else { return }
        captureError = nil
        streamID = stream
        source = capture
        sharing = capture.target
        controlExplanation = nil
        #if DEBUG
        history.note(.viewing)
        #endif
        requestID = switchingTo == nil && oneUse == nil ? UUID() : nil
        channel.send(.viewing(capture.target, streamID, requestID: requestID))
        capture.start(frame: { [weak self, weak channel, weak capture] data, sent in
            guard let self, let channel, let capture, self.source === capture, self.peer === channel,
                  self.state == .connected else { return }
            if let arm = self.oneUse {
                if arm.monitor != nil {
                    guard self.checkApproval(arm), capture.foreground == arm.target.focus else {
                        self.stopSharing(.captureFailed)
                        return
                    }
                } else if arm.activeControl?.interrupted != false {
                    // During a switch the old sink still observes local input
                    // until the replacement has received its first picture.
                    self.stopSharing(.timer, failure: .takeover)
                    return
                }
            }
            if let expectedDisplay, capture.entireDisplayID != expectedDisplay || self.navigation.displayID() != expectedDisplay {
                self.stopSharing(.switchFailed)
                return
            }
            guard self.resumeEncoder == nil, capture.startup.transferValid else {
                self.stopSharing(.captureFailed)
                return
            }
            self.resumeEncoder = sent
            // Heartbeats prove connectivity, not progress on a changed picture.
            self.receiptDeadline = .now.advanced(by: .seconds(2))
            let timeout = DispatchWorkItem { [weak self, weak capture] in
                guard let self, let capture, self.source === capture, self.resumeEncoder != nil else { return }
                self.videoExpired()
            }
            self.receiptTimeout = timeout
            DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: timeout)
            channel.sendVideo(data)
            #if DEBUG
            self.history.picture()
            #endif
        }, failed: { [weak self, weak capture] in
            guard let self, let capture, self.source === capture else { return }
            let failedAt = self.navigation.now()
            #if DEBUG
            if self.control != nil, let (phase, miss) = capture.captureMiss {
                self.history.captureMiss(phase, miss)
            }
            #endif
            if self.recheckAllowed, self.desktopControl, self.peerRecheck, self.oneUse == nil,
               self.transferToken == nil, self.state == .connected, self.displayed,
               self.resumeEncoder == nil, self.receiptDeadline == nil,
               self.sharing == .display, self.restriction == nil, self.returnWindow == nil,
               let inventory = capture.staleInventory, let old = self.control, old.canPause,
               let focus = self.approvedFocus, self.pinnedCapture == focus,
               focus.visibleSelection || focus.returnApplication != nil {
                self.recheckAllowed = false
                self.recheck = Recheck(grant: old.id, inventory: inventory,
                                       deadline: failedAt.advanced(by: .seconds(4)))
                self.transition(old, from: focus, to: focus, moving: false)
                return
            }
            self.stopSharing(.captureFailed)
            self.captureError = capture.failureReason
        })
    }

    func receiveControlRequest(_ id: UUID) {
        guard id == requestID, pendingRequest == nil else { return }
        guard let initial = controlRequest, source?.canRequestControl == true else {
            peer?.send(.requestClosed(id))
            clearRequest()
            return
        }
        requestedOffer = initial
        pendingRequest = id
        requestDeadline = ContinuousClock.now.advanced(by: .seconds(30))
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] timer in
            guard let self, self.pendingRequest == id else { timer.invalidate(); return }
            self.checkRequest()
        }
        promptTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func checkRequest(now: ContinuousClock.Instant = .now) {
        guard let id = pendingRequest else { return }
        if now >= requestDeadline || controlRequest != requestedOffer || source?.canRequestControl != true {
            dismissRequest(id)
        }
    }

    func dismissRequest(_ id: UUID) {
        guard pendingRequest == id else { return }
        peer?.send(.requestClosed(id))
        clearRequest()
    }

    private func clearRequest() {
        promptTimer?.invalidate()
        promptTimer = nil
        requestID = nil
        requestedOffer = nil
        pendingRequest = nil
    }

    var controlRequest: ControlRequest? {
        switchingTo == nil && oneUse == nil ? offer : nil
    }

    private var offer: ControlRequest? {
        guard state == .connected, trust != nil, peer != nil, displayed, delivered, videoCurrent,
              let sharing, source?.target == sharing, control == nil else { return nil }
        let foreground = source?.foreground
        guard (sharing == .display) == (foreground != nil) else { return nil }
        if pinnedCapture != nil || !destinations.isEmpty {
            guard let foreground, let candidate = pinnedCapture ?? foreground.selected(),
                  candidate == foreground, navigation.valid(candidate),
                  destinations.allSatisfy({ $0.owner != foreground.owner && $0.name != foreground.name &&
                      navigation.valid($0) }) else { return nil }
        }
        let desktop = inputVersion == .desktop && restriction == nil && destinations.isEmpty &&
            sharing == .display && source?.entireDisplayID == navigation.displayID() && source?.selectedFrame != nil
        return ControlRequest(destinations: destinations, target: sharing, offersDesktop: desktop,
                              offersRecheck: desktop && peerRecheck && oneUse == nil,
                              foreground: foreground, stream: streamID, decision: decision)
    }

    // Both UI surfaces capture the exact offer shown to the operator.
    func enableControl(for request: ControlRequest, desktop: Bool = false, allowRecheck: Bool = false) {
        guard controlRequest == request, !allowRecheck || (desktop && request.offersRecheck) else { return }
        grant(request, desktop: desktop)
        recheckAllowed = allowRecheck && desktopControl
    }

    private func grant(_ request: ControlRequest, desktop: Bool = false, destination: Focus? = nil,
                       needsFocus: Bool = false) {
        guard !desktop || request.offersDesktop, offer == request, let peer,
              let sink = source?.makeInput(for: request.foreground), sink.available, offer == request else { return }
        let pinned = destination ?? (alternate == nil ? request.foreground : request.foreground?.selected())
        guard alternate == nil || pinned != nil else { return }
        decision = UUID()
        let frame = inputVersion == .strict ? nil : source?.selectedFrame
        guard !desktop || frame != nil else { return }
        (sink as? DesktopInput)?.entireDesktop = desktop
        let editKeys = desktop && peerEditKeys && sink.inputMode == .full
        let fieldSkip = desktop && peerFieldSkip && sink.inputMode == .full
        guard !needsFocus || fieldSkip else { return }
        (sink as? DesktopInput)?.fieldSkip = fieldSkip
        let session = ControlSession(stream: streamID, sink: sink, selectedFrame: frame,
                                     desktopEditing: editKeys, fieldSkip: fieldSkip, needsFocus: needsFocus)
        if let arm = oneUse {
            // Install the new sink before releasing the pre-grant monitors.
            guard desktop, sink.available, !sink.interrupted else { return }
            if arm.monitor != nil {
                guard request.foreground == arm.target.focus, checkApproval(arm), arm.allowsControl else { return }
            } else {
                guard arm.activeControl?.interrupted == false, transferToken != nil else { return }
            }
        }
        // Input construction and AX validation can outlast the original
        // transfer. Keep the old monitors until the final check succeeds.
        if let recheck {
            guard desktop, peerRecheck, recheck.cleared, sink.inventory == recheck.inventory,
                  !sink.interrupted else { return }
        }
        guard source?.startup.transferValid == true else { return }
        guard recheck == nil || !sink.interrupted else { return }
        oneUse?.beginControl(session)
        #if DEBUG
        mouseUpOnStop = false
        #endif
        captureError = nil
        clearRequest()
        control = session
        desktopControl = desktop
        controlledApp = request.label
        approvedFocus = pinned
        if let scratch = (sink as? DesktopInput)?.boundScratch {
            approvedFocus?.scratch = scratch
        }
        controlExplanation = nil
        #if DEBUG
        history.begin(sharing, switching: alternate != nil)
        if sink.inputMode == .reading || (desktop && destination != nil), let stream = source as? DisplayStream {
            stream.pointerTiming = PointerTiming()
            stream.pointerTiming?.start()
        }
        #endif
        peer.send(.control(streamID, session.id, alternate: alternate?.name,
                           notice: ControlNotice(label: session.label), mode: sink.inputMode,
                           desktop: desktop ? true : nil, editKeys: editKeys ? true : nil,
                           needsFocus: needsFocus ? true : nil))
        let check = Timer(timeInterval: 0.2, repeats: true) { [weak self] timer in
            guard let self, let control = self.control else { timer.invalidate(); return }
            if let reason = control.ineligible() {
                #if DEBUG && LOCAL_CALCULATOR_SETUP
                self.captureError = control.trialIssue ?? reason.rawValue
                #endif
                self.endControl(.timer, failure: reason)
            }
        }
        controlCheck = check
        RunLoop.main.add(check, forMode: .common)
    }

    // The phone can request only the next window in the approved order. Retain
    // the old sink solely for its takeover monitors until the new sink is live.
    private func switchApp(stream: UUID, grant: UUID, sent: Date) {
        guard stream == streamID, let old = control, old.id == grant else { return }
        guard (-0.5...1).contains(-sent.timeIntervalSinceNow), sharing == .display,
              restriction == nil, let from = approvedFocus, let to = alternate,
              source?.foreground == from, old.eligible(), destinations.allSatisfy(navigation.valid),
              navigation.current() == from else { stopSharing(.switchFailed); return }
        transition(old, from: from, to: to, moving: false)
    }

    // A committed title drag invalidates the old coordinates just as a
    // switch does. Keep the approved order and require a new picture.
    private func transition(_ old: ControlSession, from: Focus, to target: Focus?, moving: Bool,
                            selection: DesktopInput.AppAction? = nil, sent: Date? = nil,
                            returning: ReturnWindow? = nil) {
        let desktop = desktopControl
        let launch = selection?.launch
        let inventory = recheck?.inventory
        func withinBudget() -> Bool {
            guard inventory != nil else { return true }
            guard let recheck, navigation.now() < recheck.deadline else { stopSharing(.switchFailed); return false }
            return true
        }
        let sameApp = moving || inventory != nil
        if sameApp { recheckAllowed = false }
        guard (target == nil) == (launch != nil), sameApp || desktop == (selection != nil)
        else { stopSharing(.switchFailed); return }
        let displayID = navigation.displayID()
        guard !desktop || source?.entireDisplayID == displayID else { stopSharing(.switchFailed); return }
        let display = CGDisplayBounds(displayID)
        guard withinBudget() else { return }
        // Do not drop the source observer until the transition observer is live.
        let token = streamID
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] event in
            guard let self, self.transferToken == token else { return }
            guard !sameApp, let app = event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  launch?.observe(app) ?? (app.processIdentifier == target?.owner) else {
                self.stopSharing(.switchFailed)
                self.captureError = "Unexpected application activation during switching."
                return
            }
        }
        transferToken = token
        returning?.abort = { [weak self] in
            guard let self, self.transferToken == token else { return }
            self.stopSharing(.switchFailed)
        }
        var origin: ReturnWindow?
        if selection?.kind == .offscreenDock, let target, let pin = navigation.dockOrigin(from) {
            let candidate = ReturnWindow(pin, destination: target, display: displayID)
            candidate.observer = source?.retainFocusObserver(watching: nil) { [weak candidate] in
                candidate?.changed = true
                candidate?.abort?()
            }
            // Keep a broken observation as a refusal for this target. Dropping
            // its identity would turn the next return into an unrelated miss.
            if candidate.observer == nil { candidate.changed = true }
            origin = candidate
        }
        if let target, target.visibleSelection || inventory != nil {
            moveObserver = navigation.watchSelection(target) { [weak self] in
                guard let self, self.transferToken == token else { return }
                self.stopSharing(.switchFailed)
            }
            guard moveObserver != nil else { stopSharing(.switchFailed); return }
            guard withinBudget() else { return }
        }
        if moving && target?.continuingWindow == true || inventory != nil {
            let previous = moveObserver
            guard let retained = source?.retainFocusObserver(watching: inventory, onChange: { [weak self] in
                guard let self, self.transferToken == token else { return }
                self.stopSharing(.switchFailed)
            }) else { stopSharing(.switchFailed); return }
            moveObserver = AnyCancellable { previous?.cancel(); retained.cancel() }
            guard withinBudget() else { return }
        }
        endCapture(.switching)
        guard withinBudget() else { return }
        switchingTo = target?.name ?? launch?.url.deletingPathExtension().lastPathComponent
        let remaining = moving || desktop ? destinations : Array(destinations.dropFirst()) + [from]
        destinations = remaining
        let deadline = recheck?.deadline ?? ContinuousClock.now.advanced(by: .seconds(8))
        var arrived = false
        var pinned = target
        var sawOffscreen = false
        var slideDeadline: ContinuousClock.Instant?
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] timer in
            guard let self, self.transfer === timer else { timer.invalidate(); return }
            guard !old.interrupted, returning?.changed != true, ContinuousClock.now < deadline,
                  self.navigation.displayID() == displayID, CGDisplayBounds(displayID) == display else {
                self.stopSharing(.switchFailed)
                self.captureError = old.interrupted ? "Local input interrupted switching." : "Window switch timed out."
                return
            }
            var current = self.navigation.current()
            if let inventory {
                guard current == from, old.stillMatches(inventory), self.navigation.valid(from),
                      ContinuousClock.now < deadline else { self.stopSharing(.switchFailed); return }
                guard self.recheck?.cleared == true else { return }
            }
            if let launch {
                // No input or video is live while waiting for the OS to
                // activate the exact new process and its first window.
                if launch.activated == nil, current == from { return }
                if pinned == nil, current == nil, launch.awaitingFirstWindow { return }
                guard let focus = current, focus.owner != from.owner, launch.matches(focus)
                else { self.stopSharing(.switchFailed); return }
                if pinned == nil { pinned = focus }
            }
            guard let to = pinned else { self.stopSharing(.switchFailed); return }
            if !sameApp, !to.visibleSelection, !arrived, current == nil {
                // These are separate WindowServer reads. Check in motion
                // order so a transition between reads cannot skip a state.
                if slideDeadline == nil, self.navigation.awaitingSpace(to) {
                    sawOffscreen = true
                    return
                }
                if self.navigation.sliding(to, from, display) {
                    if slideDeadline == nil { slideDeadline = .now.advanced(by: .milliseconds(500)) }
                    if let slideDeadline, ContinuousClock.now < slideDeadline { return }
                }
                current = self.navigation.current()
            } else if !sameApp, !arrived, !sawOffscreen, slideDeadline == nil, current == from {
                return
            }
            guard current == to, display == CGDisplayBounds(CGMainDisplayID()),
                  slideDeadline.map({ ContinuousClock.now < $0 }) ?? true else {
                self.stopSharing(.switchFailed)
                self.captureError = "Couldn’t verify the window during the desktop change."
                return
            }
            slideDeadline = nil
            // Require the exact destination on consecutive observations.
            guard arrived else { arrived = true; return }
            if self.source == nil {
                guard self.navigation.valid(to) else { self.stopSharing(.switchFailed); return }
                self.pinnedCapture = to
                if desktop {
                    let capture = self.navigation.desktopCapture(to, displayID)
                    if inventory != nil || selection?.kind == .offscreenDock || selection?.kind == .returning {
                        let valid = { [weak self, weak capture] in
                            guard let self, let capture else { return false }
                            if let inventory {
                                guard self.recheck?.cleared == true, capture.inventory == inventory,
                                      old.stillMatches(inventory) else { return false }
                            }
                            return self.transferToken == token && self.source === capture &&
                                self.pinnedCapture == to && self.sharing == .display &&
                                self.state == .connected && self.control == nil &&
                                self.navigation.displayID() == displayID &&
                                CGDisplayBounds(displayID) == display && self.navigation.current() == to &&
                                self.navigation.valid(to) && !old.interrupted && returning?.changed != true
                        }
                        if let inventory { capture.startup.recheck(inventory, until: deadline, valid: valid) }
                        else { capture.startup.arm(until: deadline, valid: valid) }
                    }
                    self.startCapture(capture, on: displayID)
                } else { self.startCapture(self.navigation.capture(to)) }
            } else if self.displayed {
                guard let request = self.offer, request.foreground == to,
                      request.destinations == remaining else {
                    self.stopSharing(.switchFailed)
                    self.captureError = "Couldn’t confirm all approved windows after the new picture."
                    return
                }
                // A moved window gets a new stream, but its prior keyboard
                // focus is still unsafe after a skipped tap.
                self.grant(request, desktop: desktop, destination: to, needsFocus: sameApp && old.needsFocus)
                guard self.controlEnabled, !old.interrupted, returning?.changed != true else {
                    self.stopSharing(.switchFailed)
                    self.captureError = "Control eligibility changed during the switch."
                    return
                }
                self.returnWindow = origin
                self.source?.startup.granted()
                self.cancelTransfer()
            }
        }
        transfer = timer
        RunLoop.main.add(timer, forMode: .common)
        guard !old.interrupted, sameApp || navigation.current() == from else {
            stopSharing(.switchFailed)
            return
        }
        if let selection {
            // Capture teardown invalidated the stream timer. The original
            // input and video deadlines still apply at the actual activation.
            guard let sent, let pressDeadline = old.outsideDeadline, selection.press({
                navigation.current() == from && navigation.displayID() == displayID &&
                CGDisplayBounds(displayID) == display && (-0.5...1).contains(-sent.timeIntervalSinceNow) &&
                !old.interrupted && returning?.changed != true &&
                transferToken == token && ContinuousClock.now < pressDeadline
            }) else {
                stopSharing(.switchFailed)
                return
            }
        } else if !sameApp, let target, !navigation.activate(target) { stopSharing(.switchFailed) }
    }

    private var transferToken: UUID?

    private func cancelTransfer() {
        recheck = nil
        transferToken = nil
        moveObserver = nil
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
            self.activationObserver = nil
        }
        transfer?.invalidate()
        transfer = nil
        switchingTo = nil
    }

    private enum End { case packet, timer, disabled, context, switching, stopped, disconnected, captureFailed, switchFailed }

    func disableControl() { endControl(.disabled) }

    private func endControl(_ cause: End, failure: InputFailure? = nil, trigger: UInt64? = nil) {
        if cause != .switching { recheckAllowed = false }
        if switchingTo != nil { stopSharing(); return }
        if oneUse != nil, cause != .switching {
            stopSharing(cause, failure: failure, trigger: trigger)
            return
        }
        if transferToken == nil { destinations = [] }
        returnWindow = nil
        approvedFocus = nil
        controlCheck?.invalidate()
        controlCheck = nil
        guard let control else { return }
        self.control = nil
        desktopControl = false
        control.stop()
        #if DEBUG
        moving = false
        #endif
        controlledApp = nil
        let reason: ControlReason
        switch cause {
        case .timer, .packet: reason = failure?.reason ?? .unknown
        case .disabled: reason = .disabled
        case .context: reason = .context
        case .switching: reason = .switching
        case .stopped: reason = .stopped
        case .disconnected: reason = .disconnected
        case .captureFailed: reason = .captureFailed
        case .switchFailed: reason = .switchFailed
        }
        let notice = ControlNotice(label: control.label, reason: reason, trigger: trigger)
        controlExplanation = failure.map { reason.explanation + " (" + $0.rawValue + ")" } ?? reason.explanation
        #if DEBUG
        let origin: ControlHistory.Origin
        switch cause {
        case .packet, .context: origin = .packet
        case .timer: origin = .timer
        case .disabled, .stopped: origin = .operatorAction
        case .switching: origin = .transition
        case .disconnected, .captureFailed, .switchFailed: origin = .lifecycle
        }
        let stream = source as? DisplayStream
        history.finish(notice, origin: origin, handled: control.sequence,
                       releaseRequested: control.releasedDrag, check: failure,
                       pointerTiming: stream?.pointerTiming)
        stream?.pointerTiming = nil
        #endif
        if sharing != nil && transferToken == nil { requestID = UUID() }
        if recheck != nil {
            #if DEBUG
            history.recordRecheck(control.label, handled: control.sequence)
            #endif
            peer?.send(.recheck(stream: streamID, grant: control.id, handled: control.sequence))
        } else {
            peer?.send(.control(streamID, nil, notice: notice, requestID: requestID))
        }
    }

    // A delayed click must never disconnect a replacement session.
    var disconnectAction: (() -> Void)? {
        guard state == .connected, trust != nil, let peer else { return nil }
        return { [weak self, weak peer] in
            guard let self, let peer, self.state == .connected, self.peer === peer else { return }
            peer.close()
        }
    }

    func stopSharing() { stopSharing(.stopped) }

    private func stopSharing(_ cause: End, failure: InputFailure? = nil, trigger: UInt64? = nil) {
        if oneUse?.offer != nil, state == .connected { peer?.send(.oneUse(nil)) }
        oneUse = nil
        decision = UUID()
        cancelTransfer()
        guard sharing != nil else {
            #if DEBUG
            if cause == .switchFailed { history.note(.switchFailed) }
            #endif
            destinations = []
            return
        }
        sharing = nil
        endCapture(cause, failure: failure, trigger: trigger)
    }

    private func endCapture(_ cause: End, failure: InputFailure? = nil, trigger: UInt64? = nil) {
        let switching = cause == .switching
        #if DEBUG
        let stopping = moving ? control : nil
        #endif
        clearRequest()
        endControl(cause, failure: failure, trigger: trigger)
        #if DEBUG
        if cause == .switchFailed { history.note(.switchFailed) }
        if cause == .captureFailed { history.note(.captureFailed) }
        history.note(switching ? .switching : .stopped)
        if let stopping { mouseUpOnStop = stopping.releasedMouseOnStop }
        #endif
        displayed = false
        inputVersion = .strict
        peerEditKeys = false
        peerFieldSkip = false
        peerRecheck = false
        delivered = false
        let old = source
        source = nil
        old?.startup.cancel()
        pinnedCapture = nil
        receiptTimeout?.cancel()
        receiptTimeout = nil
        receiptDeadline = nil
        resumeEncoder = nil
        old?.stop()
        if recheck == nil { peer?.send(switching ? .switching : .stopped) }
    }

    func shutdown() {
        stop()
        if state != .revocationFailed { state = .idle }
    }

    func revoke() {
        do {
            try store.remove()
            stop(final: .revoked)
            #if DEBUG
            clearReport()
            #endif
            trust = nil
            state = .idle
        } catch {
            stop()
            state = .revocationFailed
        }
    }

    private func stop(final: Message? = nil) {
        silence?.cancel()
        stopSharing()
        expiry?.cancel()
        expiry = nil
        waitingReconnect?.cancel()
        waitingReconnect = nil
        listener?.cancel()
        listener = nil
        let old = peer
        peer = nil
        if let final { old?.send(final, thenClose: true) }
        else { old?.close() }
    }
}

// A one-use decision stays in memory on the Mac. The phone can only redeem
// the current step, once, on the already authenticated connection.
extension HostModel {
    struct ApprovalTarget: Equatable {
        let focus: Focus
        let display: CGDirectDisplayID
        let bounds: CGRect
        fileprivate let decision: UUID
    }

    final class OneUse {
        let target: ApprovalTarget
        let deadline: ContinuousClock.Instant
        let expires = Date().addingTimeInterval(300)
        fileprivate(set) var allowsControl: Bool
        fileprivate var monitor: InputSink?
        fileprivate weak var activeControl: ControlSession?
        fileprivate var offer: OneUseOffer?
        fileprivate var timer: Timer?
        fileprivate var guards = Set<AnyCancellable>()
        fileprivate var session = Set<AnyCancellable>()

        fileprivate init(_ target: ApprovalTarget, control: Bool, monitor: InputSink,
                         now: ContinuousClock.Instant) {
            self.target = target
            self.allowsControl = control
            self.monitor = monitor
            self.deadline = now.advanced(by: .seconds(300))
        }

        fileprivate func beginControl(_ control: ControlSession) {
            activeControl = control
            timer?.invalidate()
            guards.removeAll()
            monitor = nil
        }

        deinit { timer?.invalidate() }
    }

    func approvalTarget() -> ApprovalTarget? {
        guard state == .paired, trust != nil, peer == nil, waitingReconnect == nil,
              destinations.isEmpty, oneUse == nil, sharing == nil,
              var focus = navigation.current() else { return nil }
        focus.visibleSelection = true
        guard navigation.valid(focus) else { return nil }
        let display = navigation.displayID()
        return ApprovalTarget(focus: focus, display: display, bounds: CGDisplayBounds(display), decision: decision)
    }

    @discardableResult
    func approveOnce(_ target: ApprovalTarget, control: Bool) -> Bool {
        guard approvalTarget() == target, let monitor = navigation.approvalMonitor(target.focus),
              monitor.available else { return false }
        let arm = OneUse(target, control: control, monitor: monitor, now: navigation.now())
        let cancel = { [weak self, weak arm] in
            guard let self, let arm, self.oneUse === arm else { return }
            self.stopSharing()
        }
        guard let watch = navigation.watchSelection(target.focus, cancel) else { return false }
        watch.store(in: &arm.guards)
        let center = NSWorkspace.shared.notificationCenter
        center.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .sink { _ in cancel() }.store(in: &arm.guards)
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            center.publisher(for: name).sink { _ in cancel() }.store(in: &arm.session)
        }
        guard approvalTarget() == target, monitor.available, !monitor.interrupted else { return false }
        decision = UUID()
        oneUse = arm
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self, weak arm] timer in
            guard let self, let arm, self.oneUse === arm else { timer.invalidate(); return }
            self.checkApproval(arm)
        }
        arm.timer = timer
        RunLoop.main.add(timer, forMode: .common)
        return true
    }

    @discardableResult
    private func checkApproval(_ arm: OneUse) -> Bool {
        guard oneUse === arm, let monitor = arm.monitor else { return false }
        guard navigation.displayID() == arm.target.display,
              CGDisplayBounds(arm.target.display) == arm.target.bounds,
              navigation.current() == arm.target.focus, monitor.available, !monitor.interrupted else {
            stopSharing()
            return false
        }
        if navigation.now() >= arm.deadline {
            guard sharing != nil else { stopSharing(); return false }
            // The viewer already started. Expiry can only remove the unused
            // option to control this same stream.
            if arm.allowsControl {
                arm.allowsControl = false
                arm.offer = nil
                peer?.send(.oneUse(nil))
                objectWillChange.send()
            }
        }
        return oneUse === arm
    }

    private func redeem(_ token: OneUseOffer) {
        guard let arm = oneUse, arm.offer == token, restriction == nil, checkApproval(arm),
              arm.offer == token else { return }
        switch token {
        case .view(let id):
            guard sharing == nil else { stopSharing(); return }
            let capture = navigation.desktopCapture(arm.target.focus, arm.target.display)
            // Keep the cancellation response available until the last
            // synchronous check. Consume the decision before capture starts.
            guard capture.target == .display, checkApproval(arm), arm.offer == token else { stopSharing(); return }
            arm.offer = nil
            startCapture(capture, on: arm.target.display, stream: id)
        case .control(_, let stream):
            arm.offer = nil
            guard stream == streamID, arm.allowsControl, let request = offer,
                  request.offersDesktop, request.foreground == arm.target.focus else { stopSharing(); return }
            grant(request, desktop: true)
            if !desktopControl && arm.allowsControl { stopSharing() }
        }
    }
}
