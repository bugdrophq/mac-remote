import Combine
import Foundation
import Network

final class ClientModel: ObservableObject {
    enum State: Equatable {
        case unpaired, scanning, connecting, verifying(String), paired, connected, error(String)
    }

    @Published private(set) var state: State = .unpaired
    @Published private(set) var trust: Trust?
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

    func reconnect() {
        guard let trust else { return }
        connect(address: trust.address, key: trust.key, invitation: nil)
    }

    private func connect(address: String, key: Data, invitation: Invitation?) {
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
            channel?.send(invitation == nil ? .reconnect : .request)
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

    private func disconnect() {
        timeout?.cancel()
        timeout = nil
        let old = peer
        peer = nil
        old?.close()
    }
}
