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
    @Published private(set) var controlEnabled = false
    #if DEBUG && LOCAL_CALCULATOR_SETUP
    @Published private(set) var moving = false
    @Published private(set) var mouseUpOnStop = false
    #endif
    struct ControlRequest: Equatable {
        let target: CaptureTarget
        let foreground: DesktopInput.Foreground?
        var label: String { foreground?.name ?? target.rawValue }
        fileprivate let stream: UUID
        fileprivate let decision: UUID
    }
    private var decision = UUID()
    private var control: ControlSession?
    private var controlCheck: Timer?
    private var streamID = UUID()
    private var delivered = false
    private var resumeEncoder: (() -> Void)?
    private var receiptTimeout: DispatchWorkItem?
    private var receiptDeadline: ContinuousClock.Instant?
    private var videoCurrent: Bool { receiptDeadline.map { .now < $0 } ?? true }

    private func videoExpired() {
        stopSharing()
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

    init(store: PairingStore = .keychain, network: PairingNetwork = PairingNetwork()) {
        self.store = store
        self.network = network
        termination = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.shutdown() }
        restore()
    }

    deinit {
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
            case (.paired, .reconnectScoped(let only)):
                self.waitingReconnect?.cancel()
                self.waitingReconnect = nil
                self.restriction = only
                self.state = .confirming
                self.expectHeartbeat(channel)
                channel.send(.authenticated)
            case (.confirming, .ping), (.connected, .ping):
                self.expectHeartbeat(channel)
                channel.send(.pong)
                if self.state == .confirming { self.state = .connected }
            case (.connected, .displayed(let id)):
                if self.delivered, self.source != nil, self.streamID == id { self.displayed = true }
            case (.connected, .input(let packet)):
                guard let control = self.control, packet.stream == self.streamID, packet.grant == control.id
                else { return }
                guard control.receive(packet, videoDeadline: self.receiptDeadline) else {
                    self.disableControl()
                    return
                }
                #if DEBUG && LOCAL_CALCULATOR_SETUP
                if case .move = packet.action, !self.moving { self.moving = true }
                if packet.action.finishesDrag { self.moving = false }
                #endif
                channel.send(.applied(control.id, packet.sequence))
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
            self.stopSharing()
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

    func startSharing(_ capture: VideoSource) {
        guard state == .connected, trust != nil, let channel = peer, source == nil else { return }
        guard restriction == nil || capture.target == restriction else { return }
        captureError = nil
        streamID = UUID()
        source = capture
        sharing = capture.target
        channel.send(.viewing(capture.target, streamID))
        capture.start(frame: { [weak self, weak channel, weak capture] data, sent in
            guard let self, let channel, let capture, self.source === capture, self.peer === channel,
                  self.state == .connected else { return }
            guard self.resumeEncoder == nil else { self.stopSharing(); return }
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
        }, failed: { [weak self, weak capture] in
            guard let self, let capture, self.source === capture else { return }
            self.stopSharing()
            self.captureError = capture.failureReason
        })
    }

    var controlRequest: ControlRequest? {
        guard state == .connected, trust != nil, peer != nil, displayed, delivered, videoCurrent,
              let sharing, source?.target == sharing, control == nil else { return nil }
        let foreground = source?.foreground
        guard (sharing == .display) == (foreground != nil) else { return nil }
        return ControlRequest(target: sharing, foreground: foreground, stream: streamID, decision: decision)
    }

    // Both UI surfaces capture the exact offer shown to the operator.
    func enableControl(for request: ControlRequest) {
        guard controlRequest == request, let peer,
              let sink = source?.makeInput(for: request.foreground), sink.available, controlRequest == request else { return }
        decision = UUID()
        let session = ControlSession(stream: streamID, sink: sink)
        #if DEBUG && LOCAL_CALCULATOR_SETUP
        mouseUpOnStop = false
        #endif
        control = session
        controlEnabled = true
        peer.send(.control(streamID, session.id))
        let check = Timer(timeInterval: 0.2, repeats: true) { [weak self] timer in
            guard let self, let control = self.control else { timer.invalidate(); return }
            if !control.eligible() { self.disableControl() }
        }
        controlCheck = check
        RunLoop.main.add(check, forMode: .common)
    }

    func disableControl() {
        controlCheck?.invalidate()
        controlCheck = nil
        guard let control else { return }
        self.control = nil
        control.stop()
        #if DEBUG && LOCAL_CALCULATOR_SETUP
        moving = false
        #endif
        controlEnabled = false
        peer?.send(.control(streamID, nil))
    }

    func stopSharing() {
        #if DEBUG && LOCAL_CALCULATOR_SETUP
        let stopping = moving ? control : nil
        #endif
        disableControl()
        #if DEBUG && LOCAL_CALCULATOR_SETUP
        if let stopping { mouseUpOnStop = stopping.releasedMouseOnStop }
        #endif
        displayed = false
        delivered = false
        guard let old = source else { return }
        source = nil
        receiptTimeout?.cancel()
        receiptTimeout = nil
        receiptDeadline = nil
        resumeEncoder = nil
        sharing = nil
        old.stop()
        peer?.send(.stopped)
    }

    func shutdown() {
        stop()
        if state != .revocationFailed { state = .idle }
    }

    func revoke() {
        do {
            try store.remove()
            stop(final: .revoked)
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
