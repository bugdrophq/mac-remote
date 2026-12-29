import ApplicationServices
import XCTest
import Network
@testable import RemotePair

final class SessionTests: XCTestCase {
    private final class Memory {
        var record: Trust?
        var fail = false
        var network = PairingNetwork()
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
    private func fixture() -> (HostModel, ClientModel, Memory, Memory, () -> HostModel) {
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
        phone.network = network
        let client = ClientModel(store: phone.store, network: network)
        return (host, client, mac, phone, { HostModel(store: mac.store, network: server) })
    }

    @MainActor
    func testInterruptedSaveAndFailedDeletion() async throws {
        let (host, client, mac, phone, _) = fixture()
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
        let (host, client, mac, phone, _) = fixture()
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
        var target: CaptureTarget
        init(_ target: CaptureTarget = .calculator) { self.target = target }
        var deliver: ((Data, @escaping () -> Void) -> Void)?
        var failed: (() -> Void)?
        var stopped = false
        let sink = RecordingInput()
        var missingInput = false
        var focus: DesktopInput.Foreground? = SyntheticSource.makeFocus(1)
        var foreground: DesktopInput.Foreground? { target == .display ? focus : nil }
        static func makeFocus(_ id: CGWindowID) -> DesktopInput.Foreground {
            DesktopInput.Foreground(name: "Synthetic", owner: getpid(), window: id,
                                    frame: CGRect(x: 0, y: 0, width: 320, height: 240),
                                    element: AXUIElementCreateApplication(getpid()))
        }
        func makeInput(for focus: DesktopInput.Foreground?) -> InputSink? {
            missingInput || focus != foreground ? nil : sink
        }
        func start(frame: @escaping (Data, @escaping () -> Void) -> Void, failed: @escaping () -> Void) {
            deliver = frame
            self.failed = failed
        }
        func stop() { stopped = true }
    }

    @MainActor
    func testMissingVideoReceiptStopsSharingDespiteHeartbeats() async throws {
        let (host, _, mac, phone, _) = fixture()
        defer { host.shutdown() }
        let saved = Trust(address: "192.168.1.1", key: Invitation.randomKey())
        mac.record = saved
        host.restore()
        try await until { host.state == .paired }
        let peer = Channel(phone.network.connect(saved.address, saved.key))
        defer { peer.close() }
        var stream: UUID?
        var frames = 0
        var stopped = false
        var pongs = 0
        peer.onReady = { [weak peer] in peer?.send(.reconnectScoped(only: nil)) }
        peer.onMessage = { [weak peer] message in
            switch message {
            case .authenticated: peer?.send(.ping)
            case .pong: pongs += 1
            case .viewing(_, let id): stream = id
            case .stopped: stopped = true
            default: break
            }
        }
        peer.onVideo = { [weak peer] _ in
            frames += 1
            if frames == 1, let id = stream {
                peer?.send(.acceptedFrame(id))
                peer?.send(.displayed(id))
            }
        }
        peer.start()
        try await until { host.state == .connected }
        let source = SyntheticSource(.display)
        host.startSharing(source)
        let bytes = try await VideoTests.frame()
        source.deliver?(bytes) {}
        try await until { host.displayed }
        host.enableControl(for: try XCTUnwrap(host.controlRequest))
        XCTAssertTrue(host.controlEnabled)
        // A still screen with its last frame acknowledged is safe.
        try await Task.sleep(for: .milliseconds(2200))
        XCTAssertTrue(host.controlEnabled)
        source.deliver?(bytes) { XCTFail("Resumed without a receipt") }
        try await until { frames == 2 }
        peer.send(.ping)
        try await until { pongs == 2 }
        try await until { stopped }
        XCTAssertTrue(source.stopped)
        XCTAssertNil(host.sharing)
        XCTAssertFalse(host.controlEnabled)
        XCTAssertNil(host.controlRequest)
        XCTAssertEqual(host.state, .connected)
    }

    @MainActor
    func testViewOnlyRequiresTrustAndClearsOnStopDisconnectAndRevocation() async throws {
        let (host, client, mac, phone, _) = fixture()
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
        client.reconnect(only: .calculator)
        try await until { client.state == .connected }
        XCTAssertNil(client.video)
        let wrongWindow = SyntheticSource(.textEdit)
        host.startSharing(wrongWindow)
        XCTAssertNil(wrongWindow.deliver)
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

    @MainActor
    func testScratchReconnectRejectsOtherSourcesAndNeedsFreshConsent() async throws {
        let (host, client, mac, phone, _) = fixture()
        defer { host.shutdown() }
        let saved = Trust(address: "192.168.1.1", key: Invitation.randomKey())
        mac.record = saved
        phone.record = saved
        host.restore()
        client.restore()
        try await until { host.state == .paired }
        client.reconnect(only: .textEdit)
        try await until { host.state == .connected && client.state == .connected }
        for target in [CaptureTarget.display, .calculator] {
            let wrong = SyntheticSource(target)
            host.startSharing(wrong)
            XCTAssertNil(wrong.deliver)
        }
        let frame = try await VideoTests.frame()
        let source = SyntheticSource(.textEdit)
        host.startSharing(source)
        source.deliver?(frame) {}
        try await until { host.displayed }
        XCTAssertEqual(client.target, .textEdit)
        XCTAssertFalse(client.send(.text("First draft")))
        let offer = try XCTUnwrap(host.controlRequest)
        host.enableControl(for: offer)
        try await until { client.grant != nil }
        let actions: [RemoteAction] = [.text("Boat at bay"), .delete, .text("t")]
        for action in actions {
            XCTAssertTrue(client.send(action))
        }
        try await until { source.sink.actions == actions }
        host.stopSharing()
        try await until { client.video == nil && client.grant == nil }
        let next = SyntheticSource(.textEdit)
        host.startSharing(next)
        next.deliver?(frame) {}
        try await until { host.displayed }
        host.enableControl(for: offer)
        XCTAssertFalse(host.controlEnabled)
        XCTAssertFalse(client.send(.delete))
    }

    @MainActor
    func testControlActionRequiresCurrentDisplayedTarget() async throws {
        let (host, client, mac, phone, _) = fixture()
        defer { host.shutdown() }
        let saved = Trust(address: "192.168.1.1", key: Invitation.randomKey())
        mac.record = saved
        phone.record = saved
        host.restore()
        client.restore()
        try await until { host.state == .paired }
        client.reconnect(only: .calculator)
        try await until { host.state == .connected && client.state == .connected }
        let frame = try await VideoTests.frame()
        let source = SyntheticSource()
        host.startSharing(source)
        XCTAssertNil(host.controlRequest)
        source.deliver?(frame) {}
        try await until { host.displayed }
        let offer = try XCTUnwrap(host.controlRequest)
        source.missingInput = true
        host.enableControl(for: offer)
        XCTAssertFalse(host.controlEnabled)
        source.missingInput = false
        source.sink.available = false
        host.enableControl(for: offer)
        XCTAssertFalse(host.controlEnabled)
        source.sink.available = true
        source.target = .display
        host.enableControl(for: offer)
        XCTAssertFalse(host.controlEnabled)
        host.stopSharing()
        host.enableControl(for: offer)
        XCTAssertFalse(host.controlEnabled)
        try await until { !client.hasPicture }
        let next = SyntheticSource()
        host.startSharing(next)
        next.deliver?(frame) {}
        try await until { host.displayed }
        host.enableControl(for: offer)
        XCTAssertFalse(host.controlEnabled)
        let fresh = try XCTUnwrap(host.controlRequest)
        host.enableControl(for: fresh)
        try await until { client.grant != nil }
        XCTAssertNil(host.controlRequest)
        host.disableControl()
        host.enableControl(for: fresh)
        XCTAssertFalse(host.controlEnabled)
        try await until { client.grant == nil }
        XCTAssertTrue(next.sink.actions.isEmpty)
    }

    @MainActor
    func testTargetLossRevokesIdleGrantAndReleasesDragWithoutAnotherPacket() async throws {
        let (host, client, mac, phone, _) = fixture()
        defer { host.shutdown() }
        let saved = Trust(address: "192.168.1.1", key: Invitation.randomKey())
        mac.record = saved
        phone.record = saved
        host.restore()
        client.restore()
        try await until { host.state == .paired }
        client.reconnect(only: .calculator)
        try await until { host.state == .connected && client.state == .connected }
        let source = SyntheticSource(.calculator)
        host.startSharing(source)
        let frame = try await VideoTests.frame()
        source.deliver?(frame) {}
        try await until { host.displayed && client.hasPicture }

        // Simulate the approved window losing eligibility while the phone is
        // idle. No packet or drag timeout can trigger revocation in this case.
        host.enableControl(for: try XCTUnwrap(host.controlRequest))
        try await until { client.grant != nil }
        let delayed = client.inputHandler
        let first = try XCTUnwrap(client.grant)
        source.sink.available = false
        try await until { !host.controlEnabled && client.grant == nil }
        XCTAssertTrue(client.hasPicture)
        XCTAssertEqual(source.sink.releases, 0)
        source.sink.available = true
        XCTAssertFalse(client.send(.click(.zero)))
        XCTAssertTrue(source.sink.actions.isEmpty)

        host.enableControl(for: try XCTUnwrap(host.controlRequest))
        try await until { client.grant != nil }
        XCTAssertNotEqual(client.grant, first)
        XCTAssertFalse(delayed(.click(.zero)))
        XCTAssertFalse(delayed(.text("stale")))
        XCTAssertTrue(client.send(.begin(.zero)))
        try await until { source.sink.actions == [.begin(.zero)] }
        source.sink.available = false
        try await until { !host.controlEnabled && client.grant == nil }
        XCTAssertEqual(source.sink.releases, 1)
        source.sink.available = true
        XCTAssertFalse(client.send(.move(.zero)))
        XCTAssertFalse(client.send(.click(.zero)))
        host.stopSharing()
        try await until { client.video == nil }
        XCTAssertEqual(source.sink.actions, [.begin(.zero)])
        XCTAssertEqual(source.sink.releases, 1)
    }

    @MainActor
    func testDisplayGrantCannotFollowFocusOrSurviveReactivation() async throws {
        let (host, client, mac, phone, _) = fixture()
        defer { host.shutdown() }
        let saved = Trust(address: "192.168.1.1", key: Invitation.randomKey())
        mac.record = saved
        phone.record = saved
        host.restore()
        client.restore()
        try await until { host.state == .paired }
        client.reconnect()
        try await until { host.state == .connected && client.state == .connected }
        let source = SyntheticSource(.display)
        let frame = try await VideoTests.frame()
        host.startSharing(source)
        source.deliver?(frame) {}
        try await until { host.displayed }
        let prior = try XCTUnwrap(host.controlRequest)
        let original = source.focus
        source.focus = nil
        XCTAssertNil(host.controlRequest)
        source.focus = SyntheticSource.makeFocus(2)
        host.enableControl(for: prior)
        XCTAssertFalse(host.controlEnabled)
        source.failed?()
        try await until { !client.hasPicture }
        let next = SyntheticSource(.display)
        next.focus = original
        host.startSharing(next)
        XCTAssertNil(host.controlRequest)
        next.deliver?(frame) {}
        try await until { host.displayed }
        host.enableControl(for: prior)
        XCTAssertFalse(host.controlEnabled)
        host.enableControl(for: try XCTUnwrap(host.controlRequest))
        try await until { client.grant != nil }
        XCTAssertTrue(client.send(.begin(.zero)))
        try await until { next.sink.actions.count == 1 }
        next.failed?()
        try await until { client.grant == nil && !client.hasPicture }
        XCTAssertEqual(next.sink.releases, 1)
        XCTAssertFalse(client.send(.delete))
        XCTAssertEqual(next.sink.actions, [.begin(.zero)])
    }

    @MainActor
    func testStreamScopedInputAndRecovery() async throws {
        let (host, client, mac, phone, _) = fixture()
        let saved = Trust(address: "192.168.1.1", key: Invitation.randomKey())
        mac.record = saved
        phone.record = saved
        host.restore()
        client.restore()
        let bytes = try await VideoTests.frame()
        var previous: UUID?
        for attempt in 0..<3 {
            try await until { host.state == .paired }
            client.reconnect()
            try await until { host.state == .connected && client.state == .connected }
            XCTAssertFalse(client.send(.text("stale")))
            let source = SyntheticSource(.display)
            host.startSharing(source)
            XCTAssertNil(host.controlRequest)
            XCTAssertFalse(host.controlEnabled)
            source.deliver?(bytes) {}
            try await until { host.displayed && client.hasPicture }
            XCTAssertFalse(client.send(.click(.zero)))
            XCTAssertTrue(source.sink.actions.isEmpty)
            host.enableControl(for: try XCTUnwrap(host.controlRequest))
            try await until { client.grant != nil }
            XCTAssertNotEqual(client.grant, previous)
            previous = client.grant
            let actions: [RemoteAction] = [.click(.zero), .scroll(.zero, 30), .text("Hello"), .delete,
                                            .begin(.zero), .move(CGPoint(x: 0.2, y: 0.3))]
            for action in actions { XCTAssertTrue(client.send(action)) }
            try await until { source.sink.actions == actions }
            #if DEBUG
            try await until { client.applied == UInt64(actions.count) }
            #endif
            switch attempt {
            case 0:
                host.stopSharing()
                try await until { !client.hasPicture }
                client.restore()
            case 1:
                client.restore()
            default:
                host.disableControl()
                try await until { client.grant == nil }
                XCTAssertTrue(client.hasPicture)
                XCTAssertFalse(client.send(.delete))
                host.revoke()
                try await until { !client.hasPicture }
            }
            try await until { source.stopped && !host.controlEnabled }
            XCTAssertFalse(client.send(.click(.zero)))
            XCTAssertEqual(source.sink.actions, actions)
            XCTAssertEqual(source.sink.releases, 1)
            XCTAssertNil(client.grant)
        }
    }

    @MainActor
    func testThreeHostRestartsAndPhoneSuspension() async throws {
        let (_, client, mac, phone, restart) = fixture()
        let saved = Trust(address: "192.168.1.1", key: Invitation.randomKey())
        mac.record = saved
        phone.record = saved
        client.restore()
        let bytes = try await VideoTests.frame()
        var host = restart()
        var grants = Set<UUID>()
        for cycle in 0...3 {
            try await until { host.state == .paired }
            client.reconnect()
            try await until { client.state == .connected && host.state == .connected }
            XCTAssertNil(client.video)
            XCTAssertNil(client.grant)
            XCTAssertFalse(client.send(.text("old text")))
            let source = SyntheticSource(.display)
            host.startSharing(source)
            source.deliver?(bytes) {}
            try await until { host.displayed }
            XCTAssertTrue(source.sink.actions.isEmpty)
            host.enableControl(for: try XCTUnwrap(host.controlRequest))
            try await until { client.grant != nil }
            XCTAssertTrue(grants.insert(try XCTUnwrap(client.grant)).inserted)
            XCTAssertTrue(client.send(.begin(.zero)))
            try await until { source.sink.actions.count == 1 }
            if cycle < 3 {
                host.shutdown()
                try await until { if case .error = client.state { return true }; return false }
                client.restore()
                host = restart()
            } else {
                client.suspend(background: false)
                client.suspend(background: true)
                try await until { host.state == .paired }
            }
            XCTAssertEqual(client.state, .paired)
            XCTAssertNil(client.video)
            XCTAssertNil(client.grant)
            XCTAssertEqual(source.sink.releases, 1)
            XCTAssertEqual(source.sink.actions, [.begin(.zero)])
            XCTAssertEqual(mac.record, saved)
            XCTAssertEqual(phone.record, saved)
        }
        host.shutdown()
    }

    @MainActor
    func testSuspensionDuringReconnectRequiresExplicitFreshReconnect() async throws {
        let (host, client, mac, phone, _) = fixture()
        let saved = Trust(address: "192.168.1.1", key: Invitation.randomKey())
        mac.record = saved
        phone.record = saved
        host.restore()
        client.restore()
        try await until { host.state == .paired }
        client.reconnect()
        XCTAssertEqual(client.state, .connecting)
        client.suspend(background: false)
        client.reconnect()
        XCTAssertEqual(client.state, .paired)
        client.resume()
        XCTAssertEqual(client.state, .paired)
        XCTAssertNil(client.video)
        XCTAssertNil(client.grant)
        client.reconnect()
        try await until { client.state == .connected && host.state == .connected }
        XCTAssertNil(client.video)
        XCTAssertFalse(client.send(.delete))
        host.shutdown()
    }
}
