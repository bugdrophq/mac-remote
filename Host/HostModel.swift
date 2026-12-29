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
    @Published private(set) var windowOnly = false
    private var streamID = UUID()
    private var resumeEncoder: (() -> Void)?
    private var source: VideoSource?
    private var listener: NWListener?
    private var peer: Channel?
    private var silence: DispatchWorkItem?
    private var expiry: DispatchWorkItem?
    #if DEBUG
    private var revealStart: ContinuousClock.Instant?
    @Published private(set) var scanBound: Duration?
    #endif

    private let store: PairingStore
    private let network: PairingNetwork

    init(store: PairingStore = .keychain, network: PairingNetwork = PairingNetwork()) {
        self.store = store
        self.network = network
        restore()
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
                guard let self, let server, server === self.listener, self.peer == nil else {
                    connection.cancel()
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
                    self.windowOnly = false
                    self.state = .confirming
                    self.expectHeartbeat(channel)
                    channel.send(.authenticated)
                } catch {
                    self.cancel()
                    self.state = .error("Couldn’t save pairing on this Mac. Start again.")
                }
            case (.paired, .reconnect(let windowOnly)):
                self.windowOnly = windowOnly
                self.state = .confirming
                self.expectHeartbeat(channel)
                channel.send(.authenticated)
            case (.confirming, .ping), (.connected, .ping):
                self.expectHeartbeat(channel)
                channel.send(.pong)
                if self.state == .confirming { self.state = .connected }
            case (.connected, .acceptedFrame(let id)):
                guard self.streamID == id else { return }
                let resume = self.resumeEncoder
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
            else if self.trust != nil { self.state = .paired }
        }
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
        guard !windowOnly || capture.target == .calculator else { return }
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
            channel.sendVideo(data)
        }, failed: { [weak self, weak capture] in
            guard let self, let capture, self.source === capture else { return }
            self.stopSharing()
            self.captureError = capture.failureReason
        })
    }

    func stopSharing() {
        guard let old = source else { return }
        source = nil
        resumeEncoder = nil
        sharing = nil
        old.stop()
        peer?.send(.stopped)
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
        listener?.cancel()
        listener = nil
        let old = peer
        peer = nil
        if let final { old?.send(final, thenClose: true) }
        else { old?.close() }
    }
}
