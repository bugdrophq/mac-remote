import Foundation
import Network
import Security

enum CaptureTarget: String, Codable {
    case calculator = "Calculator"
    case textEdit = "TextEdit"
    case reading = "Reading trial"
    case display = "Main display"
}

enum InputVersion: Int {
    case strict = 0, outsideTap = 1, desktop = 2

    init(peer: Int?) { self = peer.flatMap(Self.init(rawValue:)) ?? .strict }
}

enum OneUseOffer: Codable, Equatable {
    case view(UUID)
    case control(UUID, stream: UUID)
}

enum Message: Codable, Equatable {
    case request
    case compare(String)
    case denied
    case approved(Data)
    case saved
    case reconnectScoped(only: CaptureTarget?, oneUse: Bool? = nil)
    case oneUse(OneUseOffer?)
    case redeem(OneUseOffer)
    case authenticated
    case ping
    case pong
    case revoked
    case viewing(CaptureTarget, UUID, requestID: UUID? = nil)
    case acceptedFrame(UUID)
    case switching
    case recheck(stream: UUID, grant: UUID, handled: UInt64)
    case clearedForRecheck(stream: UUID, grant: UUID, idle: Bool)
    case stopped
    case displayed(UUID, inputVersion: Int? = nil, editKeys: Bool? = nil, recheck: Bool? = nil,
                   fieldSkip: Bool? = nil)
    case control(UUID, UUID?, alternate: String? = nil, notice: ControlNotice? = nil, mode: InputMode? = nil,
                 requestID: UUID? = nil, desktop: Bool? = nil, editKeys: Bool? = nil, needsFocus: Bool? = nil)
    case askForControl(UUID)
    case requestClosed(UUID)
    case switchApp(stream: UUID, grant: UUID, sent: Date)
    case input(ControlPacket)
    case applied(UUID, UInt64, focused: Bool? = nil)
    case skippedField(UUID, UInt64, UUID)
    case ignoredOutside(UUID, UInt64)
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
    var onVideo: ((Data) -> Void)?
    var onClose: (() -> Void)?
    #if DEBUG
    // Available only during the click callback. This includes time waiting
    // for bytes and queue scheduling, not just network transit.
    private(set) var clickBodyDelay: Duration?
    #endif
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
                self.receive(count: 4)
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
        let header = Self.header(bytes.count, video: false)
        connection.send(content: header + bytes, completion: .contentProcessed { error in
            if error != nil || thenClose { self.close() }
        })
    }

    // High bit marks binary video. Cap control and video allocations separately.
    private static func header(_ count: Int, video: Bool) -> Data {
        var field = (UInt32(count) | (video ? 0x80000000 : 0)).bigEndian
        return withUnsafeBytes(of: &field) { Data($0) }
    }

    func sendVideo(_ data: Data) {
        guard !closed, (1...H264.maximumBytes).contains(data.count) else { close(); return }
        connection.send(content: Self.header(data.count, video: true) + data,
                        completion: .contentProcessed { [weak self] error in
            guard let self, !self.closed else { return }
            if error != nil { self.close() }
        })
    }

    private func receive(count: Int, header: Bool = true, video: Bool = false) {
        guard !closed else { return }
        #if DEBUG
        let bodyStart: ContinuousClock.Instant? = header || video ? nil : .now
        #endif
        connection.receive(minimumIncompleteLength: count, maximumLength: count) { [weak self] data, _, done, error in
            guard let self, !self.closed else { return }
            guard let data, data.count == count, error == nil else { self.close(); return }
            if header {
                let field = data.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
                let isVideo = field & 0x80000000 != 0
                let size = Int(field & 0x7fffffff)
                let limit = isVideo ? (self.onVideo == nil ? 0 : H264.maximumBytes) : 1024
                guard size > 0, size <= limit else { self.close(); return }
                self.receive(count: size, header: false, video: isVideo)
            } else {
                if video { self.onVideo?(data) }
                else if let message = try? JSONDecoder().decode(Message.self, from: data) {
                    #if DEBUG
                    if case .input(let packet) = message, case .click = packet.action {
                        self.clickBodyDelay = bodyStart?.duration(to: .now)
                    }
                    defer { self.clickBodyDelay = nil }
                    #endif
                    self.onMessage?(message)
                } else { self.close(); return }
                if done { self.close() } else { self.receive(count: 4) }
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
