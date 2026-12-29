import XCTest
import Network
@testable import RemotePair

final class SessionTests: XCTestCase {
    private final class Memory {
        var record: Trust?
        var fail = false
        var store: PairingStore {
            PairingStore(load: { self.record }, save: {
                if self.fail { throw Failure.storage }
                self.record = $0
            }, remove: {
                if self.fail { throw Failure.storage }
                self.record = nil
            })
        }
    }

    @MainActor
    private func until(attempts: Int = 300, _ check: () -> Bool) async throws {
        for _ in 0..<attempts {
            if check() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw Failure.timeout
    }

    enum Failure: Error { case timeout, noInvitation, storage }

    // Exercise the production models and TLS framing without storing a real credential
    // or exposing a listener to the LAN. Addresses on the QR are synthetic.
    @MainActor
    private func fixture() -> (HostModel, ClientModel, Memory, Memory) {
        let mac = Memory()
        let phone = Memory()
        var listener: NWListener?
        func link(_ last: UInt8) -> LAN.Link {
            LAN.Link(address: "192.168.1.\(last)", mask: UInt32(0xffffff00).bigEndian,
                     local: (0xc0a80100 | UInt32(last)).bigEndian)
        }
        var server = PairingNetwork()
        server.links = { [link(1)] }
        server.listener = { _, key in
            let params = Channel.parameters(key: key)
            params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
            let new = try NWListener(using: params)
            listener = new
            return new
        }
        var network = PairingNetwork()
        network.links = { [link(2)] }
        network.connect = { _, key in
            NWConnection(host: "127.0.0.1", port: listener!.port!, using: Channel.parameters(key: key))
        }
        let host = HostModel(store: mac.store, network: server)
        let client = ClientModel(store: phone.store, network: network)
        return (host, client, mac, phone)
    }

    @MainActor
    func testInterruptedSaveAndFailedDeletion() async throws {
        let (host, client, mac, phone) = fixture()
        for attempt in 1...3 {
            mac.fail = attempt == 2
            phone.fail = attempt == 1
            host.invite()
            try await until { if case .inviting = host.state { return true }; return false }
            guard case .inviting(let invite) = host.state else { throw Failure.noInvitation }
            client.scan()
            client.detected(invite.payload)
            try await until { if case .verifying = client.state { return true }; return false }
            host.allow()
            XCTAssertTrue(mac.record == nil)
            if attempt < 3 {
                try await until {
                    guard case .error = host.state else { return false }
                    if case .error = client.state { return true }
                    return client.state == .unpaired
                }
                XCTAssertTrue(mac.record == nil && phone.record == nil)
                host.restore()
                client.restore()
            }
        }
        try await until { client.state == .connected }
        mac.fail = true
        host.revoke()
        host.restore()
        XCTAssertEqual(host.state, .revocationFailed)
        XCTAssertTrue(mac.record != nil)
        try await until { if case .error = client.state { return true }; return false }
        mac.fail = false
        host.revoke()
        XCTAssertTrue(mac.record == nil)
        XCTAssertEqual(host.state, .idle)
    }

    @MainActor
    func testCancelTwiceApproveReconnectAndRevoke() async throws {
        let (host, client, mac, phone) = fixture()
        var previous: Data?
        for attempt in 1...3 {
            host.invite()
            try await until { if case .inviting = host.state { return true }; return false }
            guard case .inviting(let invite) = host.state else { throw Failure.noInvitation }
            XCTAssertTrue(previous != invite.secret)
            previous = invite.secret
            client.scan()
            client.detected(invite.payload)
            try await until {
                guard case .verifying(let code, _) = host.state else { return false }
                return client.state == .verifying(code)
            }
            XCTAssertTrue(mac.record == nil && phone.record == nil)
            if attempt < 3 {
                host.cancel()
                try await until { client.state == .unpaired && host.state == .idle }
                XCTAssertTrue(mac.record == nil && phone.record == nil)
            }
        }
        host.allow()
        try await until { host.state == .connected && client.state == .connected }
        XCTAssertTrue(mac.record != nil && mac.record == phone.record && mac.record?.key != previous)
        client.restore()
        try await until { client.state == .paired && host.state == .paired }
        client.reconnect()
        try await until { host.state == .connected && client.state == .connected }
        host.revoke()
        try await until { if case .error = client.state { return true }; return false }
        XCTAssertTrue(mac.record == nil && phone.record != nil)
        XCTAssertEqual(host.state, .idle)
        // A fresh invitation must not accept the revoked reconnect key.
        host.invite()
        try await until { if case .inviting = host.state { return true }; return false }
        client.restore()
        client.reconnect()
        try await until(attempts: 1100) {
            if case .error = client.state { return true }
            return false
        }
        guard case .inviting = host.state else { return XCTFail("Stale key affected invitation") }
        XCTAssertTrue(mac.record == nil)
        client.forget()
        XCTAssertEqual(client.state, .unpaired)
        host.cancel()
    }

    private final class SyntheticSource: VideoSource {
        let target: CaptureTarget
        init(_ target: CaptureTarget = .calculator) { self.target = target }
        var deliver: ((Data, @escaping () -> Void) -> Void)?
        var failed: (() -> Void)?
        var stopped = false
        func start(frame: @escaping (Data, @escaping () -> Void) -> Void, failed: @escaping () -> Void) {
            deliver = frame
            self.failed = failed
        }
        func stop() { stopped = true }
    }

    @MainActor
    func testViewOnlyRequiresTrustAndClearsOnStopDisconnectAndRevocation() async throws {
        let (host, client, mac, phone) = fixture()
        let source = SyntheticSource()
        host.startSharing(source)
        XCTAssertNil(source.deliver)
        let saved = Trust(address: "192.168.1.1", key: Invitation.randomKey())
        mac.record = saved
        phone.record = saved
        host.restore()
        client.restore()
        try await until { host.state == .paired }
        host.startSharing(source)
        XCTAssertNil(source.deliver)
        client.reconnect(windowOnly: true)
        try await until { client.state == .connected }
        XCTAssertNil(client.video)
        let entireDisplay = SyntheticSource(.display)
        host.startSharing(entireDisplay)
        XCTAssertNil(entireDisplay.deliver)
        XCTAssertNil(host.sharing)
        let bytes = try await VideoTests.frame()
        host.startSharing(source)
        var accepted = 0
        source.deliver?(bytes) { accepted += 1 }
        try await until { accepted == 1 && client.hasPicture }
        XCTAssertEqual(client.target, .calculator)
        source.deliver?(bytes) { accepted += 1 }
        try await until { accepted == 2 }
        host.stopSharing()
        try await until { client.video == nil && !client.hasPicture }
        XCTAssertTrue(source.stopped)
        source.deliver?(bytes) { XCTFail("Sent a stale frame after stop") }
        let failure = SyntheticSource()
        host.startSharing(failure)
        try await until { client.video != nil }
        failure.failed?()
        try await until { client.video == nil && host.captureError != nil }
        let second = SyntheticSource()
        host.startSharing(second)
        second.deliver?(bytes) {}
        try await until { client.hasPicture }
        client.restore()
        try await until { second.stopped && host.sharing == nil && host.state == .paired }
        XCTAssertNil(client.video)
        client.reconnect()
        try await until { client.state == .connected }
        XCTAssertFalse(client.hasPicture)
        let third = SyntheticSource()
        host.startSharing(third)
        third.deliver?(bytes) {}
        try await until { client.hasPicture }
        host.revoke()
        try await until { client.video == nil && !client.hasPicture }
        XCTAssertTrue(third.stopped)
    }
}
