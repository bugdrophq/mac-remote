import Foundation
import Network
import Security

enum Message: Codable, Equatable {
    case request
    case compare(String)
    case denied
    case approved(Data)
    case saved
    case reconnect
    case authenticated
    case ping
    case pong
    case revoked
}

// A new listener is created when the invitation key changes or trust is revoked.
// The identity is a fixed protocol label. Only the key is secret.
final class Channel {
    private static let suite = tls_ciphersuite_t(rawValue: 0x00A8)! // TLS_PSK_WITH_AES_128_GCM_SHA256

    static func parameters(key: Data) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_tls_tickets_enabled(options, false)
        sec_protocol_options_append_tls_ciphersuite(options, suite)
        let secret = key.withUnsafeBytes { DispatchData(bytes: $0) }
        let label = Data("MacRemote/1".utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(options, secret as __DispatchData, label as __DispatchData)
        let params = NWParameters(tls: tls)
        params.acceptLocalOnly = true
        params.allowLocalEndpointReuse = true
        params.includePeerToPeer = false
        params.prohibitedInterfaceTypes = [.cellular, .other]
        return params
    }

    private let connection: NWConnection
    var onReady: (() -> Void)?
    var onMessage: ((Message) -> Void)?
    var onClose: (() -> Void)?
    private var closed = false

    init(_ connection: NWConnection) {
        self.connection = connection
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self, !self.closed else { return }
            switch state {
            case .ready:
                guard let tls = self.connection.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata,
                      sec_protocol_metadata_get_negotiated_tls_ciphersuite(tls.securityProtocolMetadata) == Self.suite
                else { self.close(); return }
                self.onReady?()
                self.receive(count: 2)
            case .failed, .cancelled:
                self.close()
            default: break
            }
        }
        connection.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self, self.connection.state != .ready else { return }
            self.close()
        }
    }

    func send(_ message: Message, thenClose: Bool = false) {
        guard !closed, let bytes = try? JSONEncoder().encode(message), bytes.count <= 1024 else { return }
        let header = Data([UInt8(bytes.count >> 8), UInt8(bytes.count & 255)])
        connection.send(content: header + bytes, completion: .contentProcessed { error in
            if error != nil || thenClose { self.close() }
        })
    }

    private func receive(count: Int, header: Bool = true) {
        guard !closed else { return }
        connection.receive(minimumIncompleteLength: count, maximumLength: count) { [weak self] data, _, done, error in
            guard let self, !self.closed else { return }
            guard let data, data.count == count, error == nil else { self.close(); return }
            if header {
                let size = Int(data.first!) * 256 + Int(data.last!)
                guard (1...1024).contains(size) else { self.close(); return }
                self.receive(count: size, header: false)
            } else {
                guard let message = try? JSONDecoder().decode(Message.self, from: data) else {
                    self.close()
                    return
                }
                self.onMessage?(message)
                if done { self.close() } else { self.receive(count: 2) }
            }
        }
    }

    func close() {
        guard !closed else { return }
        closed = true
        connection.cancel()
        onClose?()
    }

    deinit { connection.cancel() }
}
