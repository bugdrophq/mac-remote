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

    func reconnect(windowOnly: Bool = false) {
        guard let trust else { return }
        connect(address: trust.address, key: trust.key, invitation: nil, windowOnly: windowOnly)
    }

    private func connect(address: String, key: Data, invitation: Invitation?, windowOnly: Bool = false) {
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
            channel?.send(invitation == nil ? .reconnect(windowOnly: windowOnly) : .request)
        }
        channel.onVideo = { [weak self, weak channel] data in
            guard let self, let channel, self.peer === channel, self.state == .connected,
                  let video = self.video, let id = self.streamID, self.waitingSince == nil,
                  let sample = try? H264.unpack(data) else { channel?.close(); return }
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
                self.timeout?.cancel()
                self.state = .connected
                self.beginHeartbeat(channel)
            case (.connected, .pong):
                self.lastResponse = .now
            case (.connected, .viewing(let target, let id)) where self.video == nil:
                guard !windowOnly || target == .calculator else { channel.close(); return }
                self.target = target
                self.streamID = id
                let video = AVSampleBufferDisplayLayer()
                video.videoGravity = .resizeAspect
                self.video = video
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
                if #available(iOS 17.4, macOS 14.4, *) {
                    self.hasPicture = video.isReadyForDisplay
                } else {
                    self.hasPicture = renderer.status == .rendering
                }
            }
            if self.lastResponse.duration(to: .now) > .seconds(5) { channel.close() }
            else { channel.send(.ping) }
        }
    }

    private func clearVideo() {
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
