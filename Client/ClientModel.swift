import Combine
import Foundation
import Network
import AVFoundation

final class ClientModel: ObservableObject {
    enum State: Equatable {
        case unpaired, scanning, connecting, verifying(String), paired, connected, error(String)
    }

    @Published private(set) var state: State = .unpaired
    @Published private(set) var trust: Trust?
    @Published private(set) var video: AVSampleBufferDisplayLayer?
    @Published private(set) var hasPicture = false
    @Published private(set) var target: CaptureTarget?
    @Published private(set) var contentSize: CGSize = .zero
    @Published private(set) var grant: UUID?
    @Published private(set) var alternate: String?
    @Published private(set) var switching = false
    @Published private(set) var nextClick = ClickMode.single
    private var sent: UInt64 = 0
    #if DEBUG
    @Published private(set) var applied: UInt64 = 0
    #else
    private var applied: UInt64 = 0
    #endif
    private var dragging = false
    private var active = true
    private var streamID: UUID?
    private var waitingSince: ContinuousClock.Instant?
    private var heartbeat: Timer?
    private var lastResponse = ContinuousClock.now
    private var peer: Channel?
    private var timeout: DispatchWorkItem?

    private let store: PairingStore
    private let network: PairingNetwork

    init(store: PairingStore = .keychain, network: PairingNetwork = PairingNetwork()) {
        self.store = store
        self.network = network
        restore()
    }

    func restore() {
        disconnect()
        do {
            trust = try store.load()
            state = trust == nil ? .unpaired : .paired
        } catch { state = .error("Couldn’t read pairing from Keychain.") }
    }

    func resume() { active = true }

    func suspend(background: Bool) {
        active = false
        // Cancel active viewing immediately on interruptions such as app
        // switching. Leave first-use prompts alone while pairing.
        if background || state == .connected || (state == .connecting && trust != nil) { restore() }
    }

    func scan() {
        guard state == .unpaired else { return }
        state = .scanning
    }

    func detected(_ payload: String) {
        guard state == .scanning else { return }
        guard let invite = Invitation.parse(payload) else {
            state = .error("Invalid or expired code. Ask for a new invitation.")
            return
        }
        connect(address: invite.address, key: invite.secret, invitation: invite)
    }

    func reconnect(only: CaptureTarget? = nil) {
        guard active, let trust else { return }
        connect(address: trust.address, key: trust.key, invitation: nil, only: only)
    }

    private func connect(address: String, key: Data, invitation: Invitation?, only: CaptureTarget? = nil) {
        disconnect()
        guard network.links().contains(where: { $0.contains(address) }) else {
            state = .error("Join the same Wi-Fi network as the Mac.")
            return
        }
        let connection = network.connect(address, key)
        let channel = Channel(connection)
        state = .connecting
        peer = channel
        channel.onReady = { [weak channel] in
            channel?.send(invitation == nil ? .reconnectScoped(only: only) : .request)
        }
        channel.onVideo = { [weak self, weak channel] data in
            guard let self, self.active, let channel, self.peer === channel, self.state == .connected,
                  let video = self.video, let id = self.streamID, self.waitingSince == nil,
                  let sample = try? H264.unpack(data) else { channel?.close(); return }
            guard let format = sample.formatDescription else { channel.close(); return }
            let dimensions = CMVideoFormatDescriptionGetDimensions(format)
            let size = CGSize(width: Int(dimensions.width), height: Int(dimensions.height))
            guard size.width > 0, size.height > 0,
                  self.contentSize == .zero || self.contentSize == size else { channel.close(); return }
            if self.contentSize != size { self.contentSize = size }
            let renderer = video.sampleBufferRenderer
            self.waitingSince = .now
            let enqueue = { [weak self, weak channel, weak video] in
                guard let self, let channel, let video, self.video === video,
                      self.streamID == id, renderer.isReadyForMoreMediaData else { return }
                renderer.stopRequestingMediaData()
                renderer.enqueue(sample)
                self.waitingSince = nil
                channel.send(.acceptedFrame(id))
            }
            if renderer.isReadyForMoreMediaData { enqueue() }
            else { renderer.requestMediaDataWhenReady(on: .main, using: enqueue) }
        }
        channel.onMessage = { [weak self, weak channel] message in
            guard let self, let channel, channel === self.peer else { return }
            switch (self.state, message) {
            case (.connecting, .compare(let code)) where invitation != nil && code.count == 6:
                self.state = .verifying(code)
            case (.verifying, .approved(let secret)) where secret.count == 32:
                let record = Trust(address: address, key: secret)
                do {
                    try self.store.save(record)
                    self.trust = record
                    self.state = .connecting
                    channel.send(.saved)
                } catch {
                    self.disconnect()
                    self.state = .error("Couldn’t save pairing on this phone. Start again.")
                }
            case (.connecting, .authenticated) where self.trust != nil:
                channel.send(.ping)
            case (.connecting, .pong) where self.trust != nil:
                guard self.active else { self.restore(); return }
                self.timeout?.cancel()
                self.state = .connected
                self.beginHeartbeat(channel)
            case (.connected, .pong):
                self.lastResponse = .now
            case (.connected, .viewing(let target, let id)) where self.video == nil:
                guard self.active, only == nil || target == only else { channel.close(); return }
                self.switching = false
                self.target = target
                self.streamID = id
                let video = AVSampleBufferDisplayLayer()
                video.videoGravity = .resizeAspect
                self.video = video
            case (.connected, .control(let id, let grant, let alternate)) where id == self.streamID:
                guard self.active else { self.restore(); return }
                self.alternate = grant == nil ? nil : alternate
                self.resetClick()
                self.grant = grant
                self.sent = 0
                self.applied = 0
                self.dragging = false
            case (.connected, .applied(let id, let count)):
                guard id == self.grant else { return }
                guard count == self.applied + 1, count <= self.sent else { channel.close(); return }
                self.applied = count
            case (.connected, .switching):
                self.clearVideo()
                self.switching = true
            case (.connected, .stopped):
                self.clearVideo()
            case (_, .denied) where invitation != nil && self.state != .connected:
                if self.trust == nil { self.restore() }
                else { self.forget() }
            case (_, .revoked):
                self.disconnect()
                self.state = .error("Mac revoked access.")
            default: channel.close()
            }
        }
        channel.onClose = { [weak self, weak channel] in
            guard let self, let channel, channel === self.peer else { return }
            let interrupted = invitation != nil && self.trust != nil && self.state == .connecting
            self.disconnect()
            self.state = .error(interrupted
                ? "Approval interrupted. Reconnect, or forget this Mac if it did not save the pairing."
                : "Disconnected. Check the network and pairing.")
        }
        let timer = DispatchWorkItem { [weak channel] in channel?.close() }
        timeout = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + (invitation?.expires.timeIntervalSinceNow ?? 15), execute: timer)
        channel.start()
    }

    func forget() {
        disconnect()
        do {
            try store.remove()
            restore()
        } catch { state = .error("Couldn’t forget this Mac.") }
    }

    private func beginHeartbeat(_ channel: Channel) {
        lastResponse = .now
        heartbeat = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self, weak channel] timer in
            guard let self, let channel, self.peer === channel else { timer.invalidate(); return }
            if let video = self.video {
                let renderer = video.sampleBufferRenderer
                guard renderer.status != .failed, !renderer.requiresFlushToResumeDecoding,
                      (self.waitingSince?.duration(to: .now) ?? .zero) < .seconds(5)
                else { channel.close(); return }
                let ready: Bool
                if #available(iOS 17.4, macOS 14.4, *) {
                    ready = video.isReadyForDisplay
                } else {
                    ready = renderer.status == .rendering
                }
                // Don't invalidate an open input menu on an unchanged heartbeat.
                if ready != self.hasPicture {
                    self.hasPicture = ready
                    guard ready else { channel.close(); return }
                    if let id = self.streamID { channel.send(.displayed(id)) }
                }
            }
            if self.lastResponse.duration(to: .now) > .seconds(5) { channel.close() }
            else { channel.send(.ping) }
        }
    }

    func selectClick(_ mode: ClickMode, for expected: UUID) {
        guard grant == expected, !dragging, target == .textEdit || target == .display else { return }
        nextClick = mode
    }

    func resetClick() {
        if nextClick != .single { nextClick = .single }
    }

    func sendScroll(_ point: CGPoint, _ distance: Int, _ final: Bool, _ expectedGrant: UUID) -> Bool {
        // Let the recognizer retain unsent movement until an acknowledgment
        // or lift. Never queue a callback that could outlive the gesture.
        guard grant == expectedGrant, final || sent == applied else { return false }
        return send(.scroll(point, distance))
    }

    // UIKit may finish a gesture before SwiftUI observes a replacement grant.
    var inputHandler: (RemoteAction) -> Bool {
        { [weak self, grant] action in
            guard let self, let grant, self.grant == grant else { return false }
            return self.send(action)
        }
    }

    @discardableResult
    func send(_ action: RemoteAction) -> Bool {
        guard active, state == .connected, hasPicture, let streamID, let grant, let peer,
              action.valid(dragging: dragging) else { return false }
        guard sent - applied < (action.finishesDrag ? 9 : 8) else {
            switch action {
            case .move, .scroll: return false
            default: peer.close(); return false
            }
        }
        let outgoing: RemoteAction
        if case .click(let point) = action, nextClick != .single { outgoing = .modifiedClick(point, nextClick) }
        else { outgoing = action }
        resetClick()
        sent += 1
        switch action {
        case .begin: dragging = true
        case .end, .drop: dragging = false
        default: break
        }
        peer.send(.input(ControlPacket(stream: streamID, grant: grant, sequence: sent, sent: Date(), action: outgoing)))
        return true
    }

    func switchApp() {
        guard active, state == .connected, hasPicture, target == .display, alternate != nil,
              let streamID, let grant, let peer else { return }
        resetClick()
        self.grant = nil
        alternate = nil
        peer.send(.switchApp(stream: streamID, grant: grant, sent: Date()))
    }

    private func clearVideo() {
        resetClick()
        alternate = nil
        switching = false
        contentSize = .zero
        grant = nil
        dragging = false
        target = nil
        streamID = nil
        waitingSince = nil
        video?.sampleBufferRenderer.stopRequestingMediaData()
        video?.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
        video?.removeFromSuperlayer()
        video = nil
        hasPicture = false
    }

    private func disconnect() {
        heartbeat?.invalidate()
        heartbeat = nil
        clearVideo()
        timeout?.cancel()
        timeout = nil
        let old = peer
        peer = nil
        old?.close()
    }
}
