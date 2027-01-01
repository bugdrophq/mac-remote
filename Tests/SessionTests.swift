import ApplicationServices
import Combine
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
    private func fixture(navigation: HostModel.Navigation = .init()) -> (HostModel, ClientModel, Memory, Memory, () -> HostModel) {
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
        let host = HostModel(store: mac.store, network: server, navigation: navigation)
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
        let startup = CaptureStartup()
        var target: CaptureTarget
        init(_ target: CaptureTarget = .calculator) { self.target = target }
        var deliver: ((Data, @escaping () -> Void) -> Void)?
        var failed: (() -> Void)?
        var stopped = false
        let sink = RecordingInput()
        var canRequestControl = true
        var makingInput: (() -> Void)?
        var missingInput = false
        var selectedFrame: CGRect?
        var staleInventory: WindowInventory?
        var inventory: WindowInventory? { sink.inventory }
        var captureMiss: (CapturePhase, WindowMiss)?
        var entireDisplayID: CGDirectDisplayID?
        var focus: DesktopInput.Foreground? = SyntheticSource.makeFocus(1)
        var foreground: DesktopInput.Foreground? { target == .display ? focus : nil }
        var focusChanged: (() -> Void)?
        var canRetainFocus = true
        var onRetain: (() -> Void)?
        func retainFocusObserver(watching inventory: WindowInventory?, onChange: @escaping () -> Void) -> AnyCancellable? {
            guard canRetainFocus else { return nil }
            onRetain?()
            focusChanged = onChange
            return AnyCancellable { [weak self] in self?.focusChanged = nil }
        }
        static func makeFocus(_ id: CGWindowID) -> DesktopInput.Foreground {
            DesktopInput.Foreground(name: "Synthetic", owner: getpid(), window: id,
                                    frame: CGRect(x: 0, y: 0, width: 320, height: 240),
                                    element: AXUIElementCreateApplication(getpid()))
        }
        func makeInput(for focus: DesktopInput.Foreground?) -> InputSink? {
            makingInput?()
            return missingInput || focus != foreground ? nil : sink
        }
        func start(frame: @escaping (Data, @escaping () -> Void) -> Void, failed: @escaping () -> Void) {
            deliver = frame
            self.failed = failed
        }
        func stop() { stopped = true }
    }

    func testOneUseWireCompatibility() throws {
        enum Legacy: Codable, Equatable { case reconnectScoped(only: CaptureTarget?) }
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        let old = Legacy.reconnectScoped(only: nil)
        XCTAssertEqual(try decoder.decode(Message.self, from: encoder.encode(old)), .reconnectScoped(only: nil))
        let fresh = Message.reconnectScoped(only: nil, oneUse: true)
        XCTAssertEqual(try decoder.decode(Legacy.self, from: encoder.encode(fresh)), old)
    }

    @MainActor
    func testOneUseApproval() async throws {
        enum Route: CaseIterable {
            case cancel, expired, changed, scoped, startup, beforeFrame, viewing, expiredControl, expiryDuringGrant
            case differentPair, locked, takeover, revoke, suspend, control, afterGrant, switched, interruptedSwitch
            case skip, stopAfterSkip, takeoverAfterSkip, disconnectAfterSkip
        }
        let frame = try await VideoTests.frame()
        for route in Route.allCases {
            let screen = SyntheticSource(.display), monitor = RecordingInput()
            var now = ContinuousClock.now
            var current = screen.focus
            screen.entireDisplayID = CGMainDisplayID()
            screen.selectedFrame = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
            let next = SyntheticSource(.display)
            next.selectedFrame = screen.selectedFrame
            next.entireDisplayID = screen.entireDisplayID
            let destination = HostModel.Focus(name: "Reader", owner: getpid() + 1, window: 22,
                frame: try XCTUnwrap(screen.focus).frame, element: AXUIElementCreateApplication(getpid() + 1))
            next.focus = destination
            var changed: (() -> Void)?
            let nav = HostModel.Navigation(current: { current }, valid: { _ in true },
                desktopCapture: { focus, _ in
                    if route == .startup { monitor.interrupted = true }
                    return focus == screen.focus ? screen : next
                },
                appAction: { _, _, _, _ in
                    DesktopInput.AppAction(destination: destination) { valid in
                        guard valid() else { return false }
                        current = next.focus
                        return true
                    }
                }, watchSelection: { _, callback in
                    changed = callback
                    return AnyCancellable {}
                }, approvalMonitor: { _ in monitor }, now: { now })
            let (host, phone, mac, saved, _) = fixture(navigation: nav)
            defer { phone.restore(); host.shutdown() }
            mac.record = Trust(address: "192.168.1.1", key: Invitation.randomKey())
            saved.record = route == .differentPair
                ? Trust(address: "192.168.1.1", key: Invitation.randomKey()) : mac.record
            host.restore()
            phone.restore()
            try await until { host.state == .paired }
            let target = try XCTUnwrap(host.approvalTarget())
            host.approveOnce(target, control: route != .viewing)
            XCTAssertNotNil(host.oneUse)
            XCTAssertNil(screen.deliver)
            phone.reconnect(only: route == .scoped ? .calculator : nil)
            if route == .differentPair {
                try await until(attempts: 1100) {
                    if case .error = phone.state { return true }
                    return false
                }
                XCTAssertNil(phone.oneUseOffer)
                XCTAssertNil(screen.deliver)
                XCTAssertFalse(host.controlEnabled)
                XCTAssertEqual(host.state, .paired)
                continue
            }
            try await until { phone.state == .connected && host.state == .connected }
            XCTAssertNil(host.approvalTarget())
            if route == .scoped {
                XCTAssertNil(host.oneUse)
                XCTAssertNil(phone.oneUseOffer)
                continue
            }
            try await until { phone.oneUseOffer != nil }
            let view = try XCTUnwrap(phone.oneUseOffer)
            XCTAssertNil(host.sharing)
            XCTAssertFalse(phone.hasPicture)
            if route == .cancel { host.stopSharing() }
            if route == .expired { now = now.advanced(by: .seconds(300)) }
            if route == .changed { current = SyntheticSource.makeFocus(2) }
            phone.redeem(view)
            if [.cancel, .expired, .changed, .startup].contains(route) {
                try await until { host.oneUse == nil && !phone.startingView }
                XCTAssertEqual(phone.state, .connected)
                XCTAssertNil(screen.deliver)
                XCTAssertNil(host.sharing)
                continue
            }
            try await until { screen.deliver != nil }
            XCTAssertFalse(host.controlEnabled)
            XCTAssertNil(host.controlRequest)
            XCTAssertFalse(screen.startup.retry(CocoaError(.xpcConnectionInterrupted)))
            if route == .beforeFrame {
                changed?()
                screen.deliver?(frame) {}
                try await until { host.sharing == nil && phone.video == nil }
                XCTAssertFalse(phone.hasPicture)
                XCTAssertTrue(screen.stopped)
                continue
            }
            screen.deliver?(frame) {}
            try await until { host.displayed && phone.hasPicture }
            XCTAssertNil(host.controlRequest)
            XCTAssertEqual(phone.controlAsk, .unavailable)
            XCTAssertFalse(phone.send(.click(CGPoint(x: 0.5, y: 0.5))))
            XCTAssertFalse(host.controlEnabled)
            if route == .viewing {
                XCTAssertNil(phone.oneUseOffer)
                host.stopSharing()
                try await until { phone.video == nil }
                continue
            }
            try await until { phone.oneUseOffer != nil }
            let allow = try XCTUnwrap(phone.oneUseOffer)
            XCTAssertNotEqual(view, allow)
            phone.redeem(view)
            XCTAssertEqual(phone.oneUseOffer, allow)
            if route == .expiredControl || route == .expiryDuringGrant {
                if route == .expiredControl { now = now.advanced(by: .seconds(300)) }
                else { screen.makingInput = { now = now.advanced(by: .seconds(300)) } }
                phone.redeem(allow)
                try await until { host.oneUse?.allowsControl == false }
                XCTAssertNil(host.controlRequest)
                XCTAssertFalse(host.controlEnabled)
                XCTAssertTrue(phone.hasPicture)
                continue
            }
            if route == .locked { monitor.failure = .locked; monitor.available = false }
            if route == .takeover { monitor.interrupted = true }
            if route == .suspend { phone.suspend(background: true) }
            if route == .revoke { host.revoke() }
            phone.redeem(allow)
            if [.locked, .takeover, .suspend, .revoke].contains(route) {
                try await until { host.oneUse == nil && host.sharing == nil && phone.video == nil }
                XCTAssertFalse(host.controlEnabled)
                XCTAssertTrue(screen.sink.actions.isEmpty)
                continue
            }
            try await until { host.desktopControl && phone.desktopControl }
            if route == .switched || route == .interruptedSwitch {
                let first = try XCTUnwrap(phone.grant)
                XCTAssertTrue(phone.send(.click(CGPoint(x: 0.4, y: 0.95))))
                try await until { next.deliver != nil && !phone.hasPicture }
                XCTAssertFalse(phone.send(.delete))
                if route == .interruptedSwitch { screen.sink.interrupted = true }
                next.deliver?(frame) {}
                if route == .interruptedSwitch {
                    XCTAssertTrue(next.stopped)
                    XCTAssertNil(host.sharing)
                } else {
                    try await until { phone.desktopControl && phone.hasPicture }
                    XCTAssertNotEqual(first, phone.grant)
                    XCTAssertTrue(phone.send(.click(CGPoint(x: 0.5, y: 0.5))))
                    try await until { phone.applied == 1 }
                    XCTAssertEqual(next.sink.actions.count, 1)
                }
                continue
            }
            if [.skip, .stopAfterSkip, .takeoverAfterSkip, .disconnectAfterSkip].contains(route) {
                let old = phone.inputHandler
                let original = try XCTUnwrap(phone.grant)
                let tap = RemoteAction.click(CGPoint(x: 0.4, y: 0.5))
                screen.sink.rejectNext = .webField
                XCTAssertTrue(old(tap))
                try await until { phone.pendingTap != nil }
                XCTAssertTrue(screen.sink.actions.isEmpty)
                XCTAssertEqual(phone.applied, 1)
                XCTAssertEqual(phone.grant, original)
                XCTAssertTrue(phone.hasPicture && phone.needsFocus && host.controlEnabled)
                XCTAssertFalse(old(tap))
                XCTAssertFalse(phone.send(.text("x")))
                XCTAssertFalse(phone.send(.begin(.zero)))
                phone.selectClick(.double, for: original)
                XCTAssertEqual(phone.nextClick, .single)
                if route == .disconnectAfterSkip {
                    phone.restore()
                    try await until { host.oneUse == nil && !host.controlEnabled }
                    XCTAssertNil(phone.pendingTap)
                    XCTAssertNil(phone.stoppedReason)
                    continue
                }
                if route == .stopAfterSkip {
                    host.stopSharing()
                } else if route == .takeoverAfterSkip {
                    screen.sink.interrupted = true
                    screen.deliver?(frame) {}
                } else {
                    screen.sink.delivery = .press
                    XCTAssertTrue(phone.inputHandler(tap))
                    XCTAssertFalse(phone.send(tap))
                    try await until { phone.applied == 2 }
                    XCTAssertEqual(phone.grant, original)
                    XCTAssertNil(phone.pendingTap)
                    XCTAssertFalse(old(tap))
                    XCTAssertFalse(phone.send(.delete))
                    screen.sink.delivery = .focus
                    XCTAssertTrue(phone.send(tap))
                    try await until { phone.applied == 3 }
                    XCTAssertFalse(phone.needsFocus)
                    XCTAssertTrue(phone.send(.text("x")))
                    try await until { phone.applied == 4 }
                    screen.sink.delivery = nil
                    screen.sink.rejectNext = .unsafeElement
                    XCTAssertTrue(phone.send(tap))
                }
                try await until { phone.video == nil }
                XCTAssertEqual(phone.state, .connected)
                XCTAssertNil(phone.pendingTap)
                XCTAssertFalse(phone.needsFocus)
                XCTAssertNil(phone.grant)
                XCTAssertNil(phone.oneUseOffer)
                XCTAssertNil(host.oneUse)
                XCTAssertEqual(phone.stoppedReason, route == .skip ? .target : route == .takeoverAfterSkip ? .takeover : nil)
                XCTAssertEqual(screen.sink.actions, route == .skip ? [tap, tap, .text("x")] : [])
                XCTAssertFalse(phone.send(tap))
                if route == .skip {
                    for report in [phone.history.report, host.history.report] {
                        XCTAssertTrue(report.contains("trigger=5 actions=5 handled=3 fields=1 keyboard=1"))
                    }
                }
                phone.restore()
                XCTAssertNil(phone.stoppedReason)
                continue
            }
            if route == .afterGrant {
                screen.sink.interrupted = true
                screen.deliver?(frame) {}
                XCTAssertTrue(screen.stopped, "No frame can pass after local takeover, even before the timer")
                XCTAssertNil(host.sharing)
                continue
            }
            phone.redeem(allow)
            XCTAssertTrue(phone.send(.click(CGPoint(x: 0.5, y: 0.5))))
            try await until { phone.applied == 1 }
            XCTAssertEqual(screen.sink.actions.count, 1)
            host.disableControl()
            try await until { phone.video == nil }
            XCTAssertNil(host.oneUse)
            phone.restore()
            try await until { host.state == .paired }
            phone.reconnect()
            try await until { phone.state == .connected }
            phone.redeem(allow)
            XCTAssertNil(phone.oneUseOffer)
            XCTAssertNil(host.sharing)
            XCTAssertFalse(host.controlEnabled)
        }
    }

    @MainActor
    func testOneUsePhoneRejectsUnrequestedDisplayAndControl() async throws {
        enum Route: CaseIterable { case beforeTap, otherStream, noControlTap }
        for route in Route.allCases {
            let (_, _, _, memory, _) = fixture()
            let saved = Trust(address: "192.168.1.1", key: Invitation.randomKey())
            memory.record = saved
            let params = Channel.parameters(key: saved.key)
            params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
            let listener = try NWListener(using: params)
            final class Connection { var peer: Channel? }
            let server = Connection()
            let ready = expectation(description: "Loopback ready")
            listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
            let id = UUID()
            listener.newConnectionHandler = { connection in
                let channel = Channel(connection)
                server.peer = channel
                channel.onMessage = { [weak channel] message in
                    switch message {
                    case .reconnectScoped: channel?.send(.authenticated)
                    case .ping: channel?.send(.pong)
                    default: break
                    }
                }
                channel.start()
            }
            listener.start(queue: .main)
            defer { server.peer?.close(); listener.cancel() }
            await fulfillment(of: [ready], timeout: 3)
            let port = try XCTUnwrap(listener.port)
            memory.network.connect = { _, key in
                NWConnection(host: "127.0.0.1", port: port, using: Channel.parameters(key: key))
            }
            let phone = ClientModel(store: memory.store, network: memory.network)
            defer { phone.restore() }
            phone.reconnect()
            XCTAssertEqual(phone.state, .connecting)
            try await until { phone.state == .connected }
            let peer = try XCTUnwrap(server.peer)
            peer.send(.oneUse(.view(id)))
            try await until { phone.oneUseOffer == .view(id) }
            if route != .beforeTap { phone.redeem(.view(id)) }
            peer.send(.viewing(.display, route == .otherStream ? UUID() : id))
            if route == .noControlTap {
                let frame = try await VideoTests.frame()
                peer.sendVideo(frame)
                try await until { phone.hasPicture }
                peer.send(.oneUse(.control(UUID(), stream: id)))
                peer.send(.control(id, UUID(), mode: .full, desktop: true))
            }
            try await until { phone.state != .connected || phone.grant != nil || (route != .noControlTap && phone.video != nil) }
            XCTAssertNil(phone.video)
            XCTAssertNil(phone.grant)
            XCTAssertFalse(phone.desktopControl)
        }
    }

    @MainActor
    func testOneUseHostConsumesEachDecisionOnce() async throws {
        let screen = SyntheticSource(.display)
        screen.entireDisplayID = CGMainDisplayID()
        screen.selectedFrame = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        var captures = 0
        let nav = HostModel.Navigation(current: { screen.focus }, valid: { _ in true },
            desktopCapture: { _, _ in captures += 1; return screen },
            watchSelection: { _, _ in AnyCancellable {} }, approvalMonitor: { _ in RecordingInput() })
        let (host, _, mac, phone, _) = fixture(navigation: nav)
        defer { host.shutdown() }
        let saved = Trust(address: "192.168.1.1", key: Invitation.randomKey())
        mac.record = saved
        host.restore()
        try await until { host.state == .paired }
        var prior: OneUseOffer?
        for compatible in [true, true, false] {
            let target = try XCTUnwrap(host.approvalTarget())
            XCTAssertTrue(host.approveOnce(target, control: true))
            let peer = Channel(phone.network.connect(saved.address, saved.key))
            defer { peer.close() }
            var view: OneUseOffer?, control: OneUseOffer?, stream: UUID?, grants = 0, replies = 0
            peer.onReady = { [weak peer] in peer?.send(.reconnectScoped(only: nil, oneUse: compatible ? true : nil)) }
            peer.onMessage = { [weak peer] message in
                switch message {
                case .authenticated: peer?.send(.ping)
                case .pong: replies += 1
                case .oneUse(.view(let id)): view = .view(id)
                case .oneUse(.control(let id, let s)): control = .control(id, stream: s)
                case .viewing(_, let id, _): stream = id
                case .control(_, _?, _, _, _, _, _, _, _): grants += 1
                default: break
                }
            }
            peer.onVideo = { [weak peer] _ in
                guard let stream else { return XCTFail() }
                peer?.send(.acceptedFrame(stream))
                peer?.send(.displayed(stream, inputVersion: InputVersion.desktop.rawValue))
            }
            peer.start()
            try await until { replies == 1 && (!compatible || view != nil) }
            if let prior { peer.send(.redeem(prior)) }
            peer.send(.redeem(.view(UUID())))
            peer.send(.ping)
            try await until { replies == 2 }
            XCTAssertNil(host.sharing)
            if !compatible {
                XCTAssertNil(view)
                XCTAssertNil(host.oneUse)
                break
            }
            let exact = try XCTUnwrap(view)
            prior = exact
            peer.send(.redeem(exact))
            peer.send(.redeem(exact))
            try await until { stream != nil }
            XCTAssertFalse(host.controlEnabled)
            let frame = try await VideoTests.frame()
            screen.deliver?(frame) {}
            try await until { control != nil }
            let allow = try XCTUnwrap(control)
            peer.send(.redeem(allow))
            peer.send(.redeem(allow))
            peer.send(.ping)
            try await until { replies == 3 }
            XCTAssertEqual(grants, 1)
            host.stopSharing()
            peer.send(.redeem(allow))
            peer.send(.ping)
            try await until { replies == 4 }
            XCTAssertEqual(grants, 1)
            XCTAssertNil(host.sharing)
            peer.close()
            try await until { host.state == .paired }
        }
        XCTAssertEqual(captures, 2)
    }

    @MainActor
    func testLegacyDesktopPeerKeepsControlWithoutEditKeys() async throws {
        let (host, _, mac, phone, _) = fixture()
        defer { host.shutdown() }
        let saved = Trust(address: "192.168.1.1", key: Invitation.randomKey())
        mac.record = saved
        host.restore()
        try await until { host.state == .paired }
        let peer = Channel(phone.network.connect(saved.address, saved.key))
        defer { peer.close() }
        var stream: UUID?, grant: UUID?
        peer.onReady = { [weak peer] in peer?.send(.reconnectScoped(only: nil)) }
        peer.onMessage = { [weak peer] message in
            switch message {
            case .authenticated: peer?.send(.ping)
            case .viewing(_, let id, _): stream = id
            case .control(_, let id?, _, _, _, _, let desktop, let keys, _):
                XCTAssertEqual(desktop, true)
                XCTAssertNil(keys)
                grant = id
            default: break
            }
        }
        peer.onVideo = { [weak peer] _ in
            guard let stream else { return XCTFail() }
            peer?.send(.acceptedFrame(stream))
            peer?.send(.displayed(stream, inputVersion: 2))
        }
        peer.start()
        try await until { host.state == .connected }
        let source = SyntheticSource(.display)
        source.entireDisplayID = CGMainDisplayID()
        source.selectedFrame = CGRect(x: 0, y: 0, width: 1, height: 1)
        host.startSharing(source)
        let frame = try await VideoTests.frame()
        source.deliver?(frame) {}
        try await until { host.displayed }
        host.enableControl(for: try XCTUnwrap(host.controlRequest), desktop: true)
        try await until { grant != nil }
        XCTAssertTrue(host.desktopControl)
        let id = try XCTUnwrap(stream), token = try XCTUnwrap(grant)
        peer.send(.input(ControlPacket(stream: id, grant: token, sequence: 1, sent: .now, action: .key(.undo))))
        try await until { source.sink.actions == [.key(.undo)] }
        peer.send(.input(ControlPacket(stream: id, grant: token, sequence: 2, sent: .now, action: .key(.paste))))
        try await until { !host.controlEnabled }
        XCTAssertEqual(source.sink.actions, [.key(.undo)])
        XCTAssertEqual(host.sharing, .display)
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
            case .viewing(_, let id, _): stream = id
            case .stopped: stopped = true
            default: break
            }
        }
        peer.onVideo = { [weak peer] _ in
            frames += 1
            if frames == 1, let id = stream {
                peer?.send(.acceptedFrame(id))
                peer?.send(.displayed(id, inputVersion: InputVersion.desktop.rawValue))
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
        // Keep the menu state stable through a heartbeat with live video.
        var changes = [Bool]()
        let observation = client.$hasPicture.dropFirst().sink { changes.append($0) }
        source.deliver?(bytes) { accepted += 1 }
        try await until { accepted == 2 }
        try await Task.sleep(for: .milliseconds(1250))
        XCTAssertTrue(changes.isEmpty)
        host.stopSharing()
        try await until { client.video == nil && !client.hasPicture }
        observation.cancel()
        XCTAssertEqual(changes, [false])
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
        host.enableControl(for: try XCTUnwrap(host.controlRequest))
        try await until { client.grant != nil }
        next.captureMiss = (.afterEncode, .multipleDocuments)
        next.failed?()
        try await until { client.video == nil }
        #if DEBUG
        XCTAssertTrue(host.history.incidents.last?.contains("captureFailed") == true)
        XCTAssertTrue(client.history.incidents.last?.contains("captureFailed") == true)
        XCTAssertTrue(host.history.incidents.last?.contains("capture=afterEncode window=multipleDocuments") == true)
        XCTAssertFalse(client.history.report.contains("window=multipleDocuments"))
        #endif
    }

    @MainActor
    func testPostEncodeWindowRefusalStopsLateFramesAndInput() async throws {
        try await exerciseWindowRefusal(.afterEncode, .cannotComplete, reason: "siblingCannotComplete")
        try await exerciseWindowRefusal(.afterEncode, .invalidUIElement, reason: "siblingInvalid")
    }

    @MainActor
    func testPreEncodeRefusalDiscardsEarlierPendingFrameAndInput() async throws {
        try await exerciseWindowRefusal(.beforeEncode, .invalidUIElement, reason: "siblingInvalid")
    }

    @MainActor
    private func exerciseWindowRefusal(_ phase: CapturePhase, _ status: AXError, reason: String) async throws {
        let (host, client, mac, phone, _) = fixture()
        defer { host.shutdown() }
        mac.record = Trust(address: "192.168.1.1", key: Invitation.randomKey())
        phone.record = mac.record
        host.restore()
        client.restore()
        try await until { host.state == .paired }
        client.reconnect()
        try await until { host.state == .connected && client.state == .connected }
        let first = SyntheticSource(.display), next = SyntheticSource(.display)
        let window = try XCTUnwrap(first.focus?.element)
        let sibling = AXUIElementCreateApplication(1)
        let frame = try await VideoTests.frame()
        host.startSharing(first)
        let deliver = try XCTUnwrap(first.deliver)
        deliver(frame) {}
        try await until { host.displayed }
        host.enableControl(for: try XCTUnwrap(host.controlRequest))
        try await until { client.grant != nil }

        // Inject the failing recheck at the source boundary. Keep the real
        // window predicate, session shutdown and ordered channel callbacks.
        var fails = false
        func valid(_ windows: [AXUIElement]) -> Bool {
            DesktopInput.soleStandardWindow(windows, matching: window, read: { item, key in
                if CFEqual(item, window) { return (.success, kAXStandardWindowSubrole as CFString) }
                if fails { return (status, nil) }
                if key as String == kAXSubroleAttribute { return (.success, kAXDialogSubrole as CFString) }
                return (.success, NSNumber(value: false))
            }, miss: { first.captureMiss = (phase, $0) }) != nil
        }
        XCTAssertTrue(valid([window, sibling]))
        // Before encoding, a previous sample can still be pending. Hold
        // its completion across shutdown, independently of encoder speed.
        async let pending = VideoTests.frame()
        var encoded: Data?
        if phase == .afterEncode { encoded = try await pending }
        fails = true
        XCTAssertFalse(valid([window, sibling]))
        first.failed?()
        XCTAssertTrue(first.stopped)
        XCTAssertFalse(host.controlEnabled)
        // A later clean inventory cannot grant retrospective permission
        // for pixels or commands belonging to the stopped interval.
        XCTAssertFalse(valid([window, sibling]))
        XCTAssertTrue(valid([window]))
        XCTAssertNil(host.sharing)
        // The phone has yet to receive the stop. The old source can also
        // complete late, even after a new source is installed.
        XCTAssertTrue(client.send(.click(.zero)))
        if phase == .beforeEncode { encoded = try await pending }
        deliver(try XCTUnwrap(encoded)) { XCTFail("Accepted a frame from a refused source") }
        try await until { client.video == nil && client.grant == nil && !client.hasPicture }
        XCTAssertFalse(client.send(.click(.zero)))
        host.startSharing(next)
        deliver(frame) { XCTFail("Accepted a queued frame from the old source") }
        next.deliver?(frame) {}
        try await until { host.displayed && client.hasPicture }
        XCTAssertNil(client.grant)
        XCTAssertTrue(first.sink.actions.isEmpty && next.sink.actions.isEmpty)
        #if DEBUG
        XCTAssertTrue(host.history.report.contains("capture=" + phase.rawValue + " window=" + reason))
        XCTAssertTrue(client.history.report.contains("captureFailed"))
        XCTAssertFalse(client.history.report.contains(reason))
        #endif
    }

    @MainActor
    func testNextClickIsConsumedAndCannotCrossGrants() async throws {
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
        let source = SyntheticSource(.textEdit)
        let frame = try await VideoTests.frame()
        host.startSharing(source)
        source.deliver?(frame) {}
        try await until { host.displayed }
        host.enableControl(for: try XCTUnwrap(host.controlRequest))
        try await until { client.grant != nil }
        let first = try XCTUnwrap(client.grant)
        client.selectClick(.double, for: first)
        XCTAssertTrue(client.send(.click(.zero)))
        XCTAssertEqual(client.nextClick, .single)
        XCTAssertTrue(client.send(.click(.zero)))
        try await until { source.sink.actions.count == 2 }
        XCTAssertEqual(source.sink.actions, [.modifiedClick(.zero, .double), .click(.zero)])
        client.selectClick(.secondary, for: first)
        host.disableControl()
        try await until { client.grant == nil }
        XCTAssertEqual(client.nextClick, .single)
        host.enableControl(for: try XCTUnwrap(host.controlRequest))
        try await until { client.grant != nil }
        client.selectClick(.secondary, for: first)
        XCTAssertEqual(client.nextClick, .single)
        client.selectClick(.secondary, for: try XCTUnwrap(client.grant))
        XCTAssertTrue(client.send(.click(.zero)))
        XCTAssertTrue(client.send(.delete)) // already queued before revocation reaches the phone
        try await until { client.grant == nil }
        XCTAssertFalse(client.send(.delete))
        XCTAssertEqual(source.sink.actions.count, 3)
        XCTAssertEqual(source.sink.actions.last, .modifiedClick(.zero, .secondary))
        XCTAssertFalse(host.controlEnabled)
    }

    @MainActor
    func testRequestIsPassiveSingleUseAndBoundToViewOnlyInterval() async throws {
        let (host, client, mac, phone, _) = fixture()
        defer { host.shutdown() }
        mac.record = Trust(address: "192.168.1.1", key: Invitation.randomKey())
        phone.record = mac.record
        host.restore()
        client.restore()
        try await until { host.state == .paired }
        client.reconnect()
        try await until { client.state == .connected && host.state == .connected }
        let frame = try await VideoTests.frame()
        let source = SyntheticSource(.display)
        host.startSharing(source)
        source.deliver?(frame) {}
        try await until { host.displayed && client.hasPicture }
        guard case .available(let first) = client.controlAsk else { return XCTFail() }
        client.requestControl(first)
        client.requestControl(first)
        try await until { host.pendingRequest != nil }
        XCTAssertFalse(host.controlEnabled || client.send(.click(.zero)))
        XCTAssertEqual(client.controlAsk, .pending(first))
        host.dismissRequest(first)
        try await until { client.controlAsk == .closed }
        host.receiveControlRequest(first)
        XCTAssertNil(host.pendingRequest)

        let offer = try XCTUnwrap(host.controlRequest)
        host.enableControl(for: offer)
        try await until { client.grant != nil }
        let old = client.grant
        source.sink.rejectNext = .notButton
        XCTAssertTrue(client.send(.click(.zero)))
        try await until { client.grant == nil }
        guard case .available(let second) = client.controlAsk else { return XCTFail() }
        XCTAssertNotEqual(first, second)
        client.requestControl(first)
        host.receiveControlRequest(first)
        XCTAssertNil(host.pendingRequest)
        host.dismissRequest(first)
        client.requestControl(second)
        try await until { host.pendingRequest != nil }
        host.dismissRequest(first)
        XCTAssertEqual(host.pendingRequest, second)
        host.enableControl(for: offer)
        XCTAssertFalse(host.controlEnabled)
        XCTAssertFalse(client.send(.click(.zero)))
        XCTAssertEqual(source.sink.actions, [])
        host.enableControl(for: try XCTUnwrap(host.controlRequest))
        try await until { client.grant != nil }
        XCTAssertNotEqual(old, client.grant)
        XCTAssertEqual(client.controlAsk, .unavailable)
        XCTAssertNil(host.pendingRequest)
        XCTAssertNil(client.controlLoss)
        host.disableControl()
        try await until { client.grant == nil }
        host.receiveControlRequest(second)
        XCTAssertNil(host.pendingRequest)
        guard case .available(let third) = client.controlAsk else { return XCTFail() }
        client.requestControl(third)
        try await until { host.pendingRequest != nil }
        source.focus = SyntheticSource.makeFocus(2)
        try await until { client.controlAsk == .closed }
        XCTAssertFalse(host.pendingRequest != nil || host.controlEnabled)
        host.stopSharing()
        try await until { client.video == nil }
        XCTAssertEqual(client.controlAsk, .unavailable)
        let next = SyntheticSource(.display)
        host.startSharing(next)
        next.deliver?(frame) {}
        try await until { host.displayed }
        host.receiveControlRequest(third)
        XCTAssertNil(host.pendingRequest)
        guard case .available(let fourth) = client.controlAsk else { return XCTFail() }
        client.requestControl(fourth)
        try await until { host.pendingRequest != nil }
        host.checkRequest(now: ContinuousClock.now.advanced(by: .seconds(31)))
        try await until { client.controlAsk == .closed }
        XCTAssertNil(host.pendingRequest)
        host.enableControl(for: try XCTUnwrap(host.controlRequest))
        try await until { client.grant != nil }
        host.disableControl()
        try await until { client.grant == nil }
        guard case .available(let fifth) = client.controlAsk else { return XCTFail() }
        client.requestControl(fifth)
        try await until { host.pendingRequest == fifth }
        next.canRequestControl = false
        host.checkRequest()
        try await until { client.controlAsk == .closed }
        XCTAssertNil(host.pendingRequest)
        next.canRequestControl = true
        host.enableControl(for: try XCTUnwrap(host.controlRequest))
        try await until { client.grant != nil }
        host.disableControl()
        try await until { client.grant == nil }
        guard case .available(let sixth) = client.controlAsk else { return XCTFail() }
        client.requestControl(sixth)
        try await until { host.pendingRequest == sixth }
        client.suspend(background: true)
        try await until { host.sharing == nil }
        XCTAssertFalse(host.pendingRequest != nil || host.controlEnabled)
        XCTAssertEqual(client.controlAsk, .unavailable)
    }

    @MainActor
    func testMacDisconnectDuringDragPreservesPairingAndIgnoresStaleClick() async throws {
        let (host, client, mac, phone, _) = fixture()
        defer { host.shutdown() }
        let saved = Trust(address: "192.168.1.1", key: Invitation.randomKey())
        mac.record = saved
        phone.record = saved
        host.restore()
        client.restore()
        try await until { host.state == .paired }
        XCTAssertNil(host.disconnectAction)
        client.reconnect(only: .calculator)
        try await until { host.state == .connected && client.state == .connected }
        let close = try XCTUnwrap(host.disconnectAction)
        let source = SyntheticSource(.calculator)
        host.startSharing(source)
        source.deliver?(try await VideoTests.frame()) {}
        try await until { host.displayed && client.hasPicture }
        host.enableControl(for: try XCTUnwrap(host.controlRequest))
        try await until { client.grant != nil }
        XCTAssertTrue(client.send(.begin(.zero)))
        try await until { client.applied == 1 }
        XCTAssertTrue(client.send(.move(CGPoint(x: 0.1, y: 0.1))))
        try await until { client.applied == 2 }
        #if DEBUG
        XCTAssertTrue(host.moving)
        #endif
        close()
        close()
        try await until { host.state == .paired && client.video == nil }
        XCTAssertNil(host.disconnectAction)
        XCTAssertNil(host.sharing)
        XCTAssertFalse(host.controlEnabled || client.hasPicture)
        XCTAssertNil(client.grant)
        XCTAssertFalse(client.send(.drop(.zero)))
        XCTAssertEqual(source.sink.releases, 1)
        #if DEBUG
        XCTAssertFalse(host.moving)
        XCTAssertTrue(host.history.report.contains("lifecycle disconnected"))
        XCTAssertTrue(host.history.report.contains("releaseRequested=true"))
        #endif
        client.restore()
        client.reconnect()
        try await until { host.state == .connected && client.state == .connected }
        close()
        XCTAssertNotNil(host.disconnectAction)
        XCTAssertNil(client.video)
        XCTAssertNil(client.grant)
        XCTAssertFalse(host.controlEnabled)
        XCTAssertEqual(source.sink.releases, 1)
    }

    @MainActor
    func testTwoLossesAndDisableInOneStream() async throws {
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
        source.deliver?(try await VideoTests.frame()) {}
        try await until { host.displayed && client.hasPicture }

        host.enableControl(for: try XCTUnwrap(host.controlRequest))
        try await until { client.grant != nil }
        let first = client.grant
        let start = client.gestureStart()
        source.sink.rejectNext = .appLookup
        XCTAssertTrue(client.send(.click(.zero)))
        client.finishTouches = { [weak client] in
            client?.record(GestureSummary(kind: .tap), from: start, for: first)
        }
        try await until { client.grant == nil }
        client.finishTouches = nil
        XCTAssertEqual(client.controlLoss, .target)
        XCTAssertTrue(source.sink.actions.isEmpty)
        XCTAssertTrue(client.hasPicture)
        #if DEBUG
        // An incident remains available while the user is still watching.
        // A premature reset must not erase either side of the evidence.
        let macIncident = host.history.incidents
        let phoneIncident = client.history.incidents
        XCTAssertEqual(macIncident.count, 1)
        XCTAssertEqual(phoneIncident.count, 1)
        host.clearReport()
        client.clearReport()
        XCTAssertEqual(host.history.incidents, macIncident)
        XCTAssertEqual(client.history.incidents, phoneIncident)
        #endif
        source.sink.failure = nil
        host.enableControl(for: try XCTUnwrap(host.controlRequest))
        try await until { client.grant != nil }
        XCTAssertNotEqual(first, client.grant)
        XCTAssertNil(client.controlLoss)
        XCTAssertTrue(client.send(.begin(.zero)))
        try await until { client.applied == 1 }
        source.sink.failure = .takeover
        source.sink.available = false
        try await until { client.grant == nil }
        XCTAssertEqual(client.controlLoss, .takeover)
        XCTAssertEqual(source.sink.releases, 1)
        XCTAssertFalse(client.send(.end))
        source.sink.failure = nil
        source.sink.available = true
        host.enableControl(for: try XCTUnwrap(host.controlRequest))
        try await until { client.grant != nil }
        host.disableControl()
        try await until { client.controlLoss == .disabled }
        host.stopSharing()
        try await until { client.video == nil }
        client.restore()
        XCTAssertEqual(source.sink.releases, 1)
        XCTAssertNil(client.controlLoss)
        #if DEBUG
        let macRows = host.history.incidents, phoneRows = client.history.incidents
        XCTAssertEqual(macRows.count, 2)
        XCTAssertEqual(phoneRows.count, 2)
        let tags = macRows.map { $0.split(separator: " ")[1] }
        XCTAssertEqual(Set(tags).count, 2)
        XCTAssertEqual(tags, phoneRows.map { $0.split(separator: " ")[1] })
        XCTAssertTrue(macRows.first?.contains("packet target check=appLookup trigger=1") == true)
        XCTAssertTrue(macRows.last?.contains("timer takeover check=takeover trigger=none") == true)
        XCTAssertTrue(macRows.last?.contains("releaseRequested=true") == true)
        XCTAssertTrue(phoneRows.last?.contains("actions=1 handled=1") == true)
        XCTAssertTrue(phoneRows.first?.contains("commands=1-1") == true)
        XCTAssertTrue(client.history.normal?.contains("disabled") == true)
        if ProcessInfo.processInfo.environment["REVIEW_FIXTURE"] == "1" {
            print("BEGIN FIXTURE\nMac\n" + host.history.report + "\nPhone\n" + client.history.report + "\nEND FIXTURE")
        }
        try await until { host.state == .paired }
        client.reconnect()
        try await until { client.state == .connected && host.state == .connected }
        XCTAssertNil(client.video)
        XCTAssertNil(client.grant)
        XCTAssertNil(host.sharing)
        XCTAssertFalse(host.controlEnabled)
        XCTAssertEqual(client.history.incidents, phoneRows)
        XCTAssertEqual(host.history.incidents, macRows)
        host.clearReport()
        client.clearReport()
        XCTAssertFalse(host.history.hasReport || client.history.hasReport)
        #endif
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

    func testSpaceAnimationRequiresBothPinnedWindowsAndOnlyHorizontalMotion() {
        let a = SyntheticSource.makeFocus(1)
        let b = DesktopInput.Foreground(name: "Editor", owner: getpid() + 1, window: 2,
                                       frame: a.frame, element: AXUIElementCreateApplication(getpid() + 1))
        func moved(_ focus: HostModel.Focus, _ x: CGFloat, _ y: CGFloat = 0) -> [String: Any] {
            ["kCGWindowNumber": focus.window, "kCGWindowOwnerPID": focus.owner, "kCGWindowLayer": 0,
             "kCGWindowIsOnscreen": true, "kCGWindowBounds": focus.frame.offsetBy(dx: x, dy: y).dictionaryRepresentation]
        }
        XCTAssertTrue(b.slidingFrom(a, in: [moved(a, -43), moved(b, 1941)], width: 1920))
        XCTAssertTrue(a.slidingFrom(b, in: [moved(a, 55), moved(b, -1929)], width: 1920))
        XCTAssertFalse(b.slidingFrom(a, in: [moved(a, -43), moved(b, 1941, 1)], width: 1920))
        XCTAssertFalse(b.slidingFrom(a, in: [moved(a, 43), moved(b, 1941)], width: 1920))
        XCTAssertFalse(b.slidingFrom(a, in: [moved(a, -43)], width: 1920))
        XCTAssertTrue(b.slidingFrom(a, in: [moved(a, 0), moved(b, 1984)], width: 1920))
        XCTAssertTrue(b.slidingFrom(a, in: [moved(a, -1984), moved(b, 0)], width: 1920))
        XCTAssertFalse(b.slidingFrom(a, in: [moved(a, 0), moved(b, 3)], width: 1920))
        var wrong = moved(b, 1941)
        wrong["kCGWindowOwnerPID"] = a.owner
        XCTAssertFalse(b.slidingFrom(a, in: [moved(a, -43), wrong], width: 1920))
    }

    @MainActor
    func testSwitchRequiresFreshPictureAndReleasesDrag() async throws {
        try await exerciseSwitch(.roundTrip)
    }

    @MainActor
    func testMoveRequiresSameWindowAndFreshPictureBeforeMoreInput() async throws {
        try await exerciseGeometryChange(resize: false)
    }

    @MainActor
    func testDesktopResizeAfterCancellationNeedsFreshGrantAndPicture() async throws {
        try await exerciseGeometryChange(resize: true)
        try await exerciseGeometryChange(resize: true, afterSkip: true)
        try await exerciseGeometryChange(resize: true, loseInventory: true)
        try await exerciseGeometryChange(resize: true, changeFocus: true)
        #if !(DEBUG && LOCAL_CALCULATOR_SETUP)
        try await exerciseGeometryChange(resize: true, transientFocus: true)
        #endif
    }

    @MainActor
    private func exerciseGeometryChange(resize: Bool, afterSkip: Bool = false, loseInventory: Bool = false,
                                        changeFocus: Bool = false, transientFocus: Bool = false) async throws {
        let before = SyntheticSource(.display), after = SyntheticSource(.display)
        let original = try XCTUnwrap(before.focus)
        let translation = original.translated(to: original.frame.offsetBy(dx: 123, dy: 0), scratch: nil)
        XCTAssertTrue(translation.isTranslation(of: original))
        XCTAssertFalse(translation.isTranslation(of: SyntheticSource.makeFocus(2)))
        XCTAssertFalse(original.isTranslation(of: original))
        XCTAssertFalse(original.translated(to: original.frame.offsetBy(dx: 250, dy: 0),
                                           scratch: nil).isTranslation(of: original))
        let resized = original.translated(to: CGRect(x: 0, y: 0, width: 410, height: 245), scratch: nil)
        XCTAssertTrue(resized.isResize(of: original))
        XCTAssertFalse(resized.isTranslation(of: original))
        XCTAssertFalse(resized.isResize(of: translation))
        XCTAssertFalse(resized.isResize(of: SyntheticSource.makeFocus(2)))
        let sibling = SyntheticSource.makeFocus(2).translated(to: resized.frame, scratch: nil)
        XCTAssertNil(sibling.afterDrop(from: original, desktop: true))
        XCTAssertNil(resized.afterDrop(from: original, desktop: false))
        XCTAssertTrue(translation.afterDrop(from: original, desktop: false)?.continuingWindow == false)
        #if !(DEBUG && LOCAL_CALCULATOR_SETUP)
        XCTAssertTrue(translation.afterDrop(from: original, desktop: true)?.continuingWindow == true)
        #endif
        let moved = resize ? resized : translation
        for source in [before, after] {
            source.entireDisplayID = CGMainDisplayID()
            source.selectedFrame = CGRect(x: 0, y: 0, width: 0.5, height: 0.5)
        }
        after.focus = moved
        var unambiguous = true
        var current = moved
        let navigation = HostModel.Navigation(current: { current }, valid: { candidate in
            #if !(DEBUG && LOCAL_CALCULATOR_SETUP)
            // Only a same-window desktop change can continue with a sibling.
            if resize && !candidate.continuingWindow { return false }
            #endif
            return unambiguous
        },
            activate: { _ in XCTFail("Move must never activate an app"); return false },
            capture: { focus in XCTAssertEqual(focus, moved); return after },
            desktopCapture: { focus, _ in XCTAssertTrue(resize); XCTAssertEqual(focus, moved); return after })
        let (host, client, mac, phone, _) = fixture(navigation: navigation)
        defer { host.shutdown() }
        mac.record = Trust(address: "192.168.1.1", key: Invitation.randomKey())
        phone.record = mac.record
        host.restore()
        client.restore()
        try await until { host.state == .paired }
        client.reconnect()
        try await until { host.state == .connected && client.state == .connected }
        let frame = try await VideoTests.frame()
        host.startSharing(before)
        before.deliver?(frame) {}
        try await until { host.displayed }
        host.enableControl(for: try XCTUnwrap(host.controlRequest), desktop: resize)
        try await until { client.grant != nil }
        XCTAssertEqual(client.desktopControl, resize)
        if resize {
            XCTAssertTrue(client.send(.begin(.zero)))
            XCTAssertTrue(client.send(.end))
            try await until { client.applied == 2 }
            XCTAssertEqual(before.sink.actions, [.begin(.zero), .end])
            XCTAssertTrue(host.controlEnabled && client.desktopControl)
            before.sink.actions.removeAll()
        }
        if afterSkip {
            before.sink.rejectNext = .webField
            XCTAssertTrue(client.send(.click(.zero)))
            try await until { client.pendingTap != nil }
            XCTAssertTrue(client.send(.click(.zero)))
            try await until { client.applied == 4 }
            XCTAssertTrue(client.needsFocus)
            before.sink.actions.removeAll()
        }
        let old = client.grant
        XCTAssertTrue(client.send(.begin(.zero)))
        try await until { before.sink.actions.count == 1 }
        before.sink.movedWindow = moved
        XCTAssertTrue(client.send(.drop(.zero)))
        XCTAssertEqual(client.send(.delete), !afterSkip)
        try await until { after.deliver != nil }
        XCTAssertNil(client.grant)
        XCTAssertFalse(host.controlEnabled || client.hasPicture)
        if loseInventory || changeFocus || transientFocus {
            if transientFocus {
                // Both polls see the intended window. Only the original
                // observer saw the sibling gain focus while video was off.
                let changed = try XCTUnwrap(before.focusChanged)
                current = sibling
                changed()
                current = moved
            }
            if changeFocus { current = sibling }
            if loseInventory { unambiguous = false }
            after.deliver?(frame) {}
            try await until { host.sharing == nil && !client.hasPicture }
            XCTAssertNil(before.focusChanged)
            XCTAssertFalse(host.controlEnabled)
            XCTAssertNil(client.grant)
            XCTAssertTrue(after.sink.actions.isEmpty)
            return
        }
        after.deliver?(frame) {}
        try await until { client.grant != nil }
        XCTAssertNil(before.focusChanged)
        XCTAssertNotEqual(old, client.grant)
        XCTAssertEqual(client.desktopControl, resize)
        XCTAssertEqual(client.needsFocus, afterSkip)
        if afterSkip { XCTAssertFalse(client.send(.delete)) }
        XCTAssertEqual(before.sink.actions, [.begin(.zero), .drop(.zero)])
        XCTAssertTrue(after.sink.actions.isEmpty)
        host.stopSharing()
        try await until { !client.hasPicture && client.grant == nil }
    }

    @MainActor
    func testThreeApprovedWindowsCycleOnlyInOrder() async throws {
        let sources = (0...3).map { _ in SyntheticSource(.display) }
        let a = try XCTUnwrap(sources[0].focus)
        func window(_ name: String, _ offset: Int32) -> HostModel.Focus {
            .init(name: name, owner: getpid() + offset, window: UInt32(offset + 1), frame: a.frame,
                  element: AXUIElementCreateApplication(getpid() + offset))
        }
        let b = window("Reader", 1), c = window("Editor", 2)
        sources[0].sink.inputMode = .tap
        sources[1].sink.inputMode = .reading
        sources[2].sink.inputMode = .editing
        sources[3].sink.inputMode = .tap
        sources[1].focus = b
        sources[2].focus = c
        var current = b
        var invalid: HostModel.Focus?
        var index = 0
        let navigation = HostModel.Navigation(current: { current }, valid: { $0 != invalid }, activate: {
            current = $0
            index += 1
            return true
        }, capture: { focus in
            XCTAssertEqual(focus, sources[index].focus)
            return sources[index]
        })
        let (host, client, mac, phone, _) = fixture(navigation: navigation)
        defer { host.shutdown() }
        mac.record = Trust(address: "192.168.1.1", key: Invitation.randomKey())
        phone.record = mac.record
        host.restore()
        client.restore()
        try await until { host.state == .paired }
        host.selectAlternate()
        host.selectAlternate()
        current = window(b.name, 3)
        host.selectAlternate()
        XCTAssertEqual(host.destinations, [b])
        host.clearDestinations()
        XCTAssertTrue(host.destinations.isEmpty)
        for focus in [b, c, a] {
            current = focus
            host.selectAlternate()
        }
        XCTAssertEqual(host.destinations, [b, c])
        client.reconnect()
        try await until { host.state == .connected && client.state == .connected }
        let frame = try await VideoTests.frame()
        host.startSharing(sources[0])
        sources[0].deliver?(frame) {}
        try await until { host.displayed }
        let offer = try XCTUnwrap(host.controlRequest)
        XCTAssertTrue(offer.title.contains("Synthetic, Reader, Editor"))
        invalid = c
        host.enableControl(for: offer)
        XCTAssertFalse(host.controlEnabled)
        invalid = nil
        host.enableControl(for: offer)
        try await until { client.alternate == b.name }
        let original = try XCTUnwrap(client.grant)
        XCTAssertEqual(client.inputMode, .tap)
        for _ in 1...6 { XCTAssertTrue(client.send(.click(.zero))) }
        try await until { client.applied == 6 }
        // Owner incident: after six clicks a one-finger swipe must stay local,
        // even if the surface attempts a remote scroll at lift.
        for final in [false, true] { XCTAssertFalse(client.sendScroll(.zero, 120, final, original)) }
        XCTAssertFalse(client.send(.begin(.zero)))
        XCTAssertFalse(client.send(.text("ignored")))
        client.selectClick(.secondary, for: original)
        XCTAssertEqual(client.nextClick, .single)
        XCTAssertEqual(client.gestureStart(), 6)
        XCTAssertTrue(client.send(.click(.zero)))
        try await until { client.applied == 7 }
        XCTAssertEqual(client.grant, original)
        XCTAssertEqual(sources[0].sink.actions, Array(repeating: .click(.zero), count: 7))
        XCTAssertEqual(host.destinations, [b, c])
        for next in [c, a, b] {
            let prior = try XCTUnwrap(client.grant)
            let source = sources[index + 1]
            client.switchApp()
            try await until { source.deliver != nil }
            XCTAssertFalse(host.controlEnabled || client.hasPicture)
            source.deliver?(frame) {}
            try await until { client.alternate == next.name }
            XCTAssertNotEqual(prior, client.grant)
            XCTAssertEqual(client.inputMode, source.sink.inputMode)
            XCTAssertEqual(client.gestureStart(), 0)
            XCTAssertFalse(client.sendScroll(.zero, 20, true, original))
        }
        invalid = c
        client.switchApp()
        try await until { host.sharing == nil && !client.hasPicture }
        XCTAssertEqual(index, 3)
        XCTAssertTrue(host.destinations.isEmpty)
        XCTAssertNil(client.grant)
    }

    @MainActor
    func testSwitchAbortsOnWrongWindowStopTakeoverOrDisconnect() async throws {
        for outcome in [SwitchOutcome.wrongWindow, .missing, .stall, .interruptedSlide, .invalidPair, .stop, .takeover, .disconnect] {
            try await exerciseSwitch(outcome)
        }
    }

    private enum SwitchOutcome { case roundTrip, wrongWindow, missing, stall, interruptedSlide, invalidPair, stop, takeover, disconnect }

    @MainActor
    private func exerciseSwitch(_ outcome: SwitchOutcome) async throws {
        let first = SyntheticSource(.display)
        let second = SyntheticSource(.display)
        let back = SyntheticSource(.display)
        let a = try XCTUnwrap(first.focus)
        let b = DesktopInput.Foreground(name: "Editor", owner: getpid() + 1, window: 2,
                                       frame: a.frame, element: AXUIElementCreateApplication(getpid() + 1))
        second.focus = b
        var current: HostModel.Focus? = b
        var offscreenChecks = 0
        var slideChecks = 0
        var valid = true
        var activations = 0
        let navigation = HostModel.Navigation(current: { current }, valid: { _ in valid }, activate: {
            activations += 1
            current = outcome == .wrongWindow ? SyntheticSource.makeFocus(3) : $0
            if [.roundTrip, .missing, .stall, .interruptedSlide].contains(outcome) { current = nil }
            return true
        }, awaitingSpace: { destination in
            guard outcome == .roundTrip else { return false }
            XCTAssertEqual(destination, activations == 1 ? b : a)
            offscreenChecks += 1
            // Activation precedes visibility in both directions.
            return !offscreenChecks.isMultiple(of: 2)
        }, sliding: { destination, origin, _ in
            XCTAssertEqual(destination, activations == 1 ? b : a)
            XCTAssertEqual(origin, activations == 1 ? a : b)
            XCTAssertNil(activations == 1 ? second.deliver : back.deliver)
            slideChecks += 1
            switch outcome {
            case .roundTrip:
                if !slideChecks.isMultiple(of: 2) { return true }
                // Finish moving between the focus and slide reads.
                current = destination
                return false
            case .interruptedSlide:
                first.sink.interrupted = true
                return true
            case .stall: return true
            default: return false
            }
        }, capture: { $0 == b ? second : back })
        let (host, client, mac, phone, _) = fixture(navigation: navigation)
        defer { host.shutdown() }
        let saved = Trust(address: "192.168.1.1", key: Invitation.randomKey())
        mac.record = saved
        phone.record = saved
        host.restore()
        client.restore()
        try await until { host.state == .paired }
        host.selectAlternate()
        XCTAssertEqual(host.alternate, b)
        current = a
        client.reconnect()
        try await until { host.state == .connected && client.state == .connected }
        let frame = try await VideoTests.frame()
        host.startSharing(first)
        first.deliver?(frame) {}
        try await until { host.displayed }
        let offer = try XCTUnwrap(host.controlRequest)
        XCTAssertTrue(offer.title.contains(a.name) && offer.title.contains(b.name))
        valid = false
        host.enableControl(for: offer)
        XCTAssertFalse(host.controlEnabled)
        valid = true
        host.enableControl(for: offer)
        try await until { client.alternate == b.name }
        let old = try XCTUnwrap(client.grant)
        if outcome == .roundTrip {
            XCTAssertTrue(client.send(.text("draft")))
            try await until { first.sink.actions == [.text("draft")] }
        }
        XCTAssertTrue(client.send(.begin(.zero)))
        try await until { first.sink.actions.last == .begin(.zero) }
        client.switchApp()
        client.switchApp()
        XCTAssertNil(client.grant)
        XCTAssertFalse(client.send(.delete))
        try await until { first.stopped && !client.hasPicture }
        XCTAssertEqual(first.sink.releases, 1)
        XCTAssertFalse(host.controlEnabled)
        XCTAssertNil(host.controlRequest)
        first.deliver?(frame) {}
        host.enableControl(for: offer)
        switch outcome {
        case .stop: host.stopSharing()
        case .disconnect:
            XCTAssertTrue(client.switching)
            XCTAssertNil(client.video)
            client.restore()
            try await until { host.state == .paired }
            XCTAssertFalse(client.switching || client.hasPicture || host.controlEnabled)
            XCTAssertNil(client.video)
            XCTAssertNil(client.grant)
        case .takeover: first.sink.interrupted = true
        case .invalidPair:
            try await until { second.deliver != nil }
            valid = false
            second.deliver?(frame) {}
            try await until { host.sharing == nil && !client.hasPicture }
            XCTAssertFalse(host.controlEnabled)
            XCTAssertNil(client.grant)
            XCTAssertNil(host.alternate)
            XCTAssertEqual(host.captureError, "Couldn’t confirm all approved windows after the new picture.")
            return
        case .wrongWindow, .missing, .stall, .interruptedSlide: break
        case .roundTrip:
            try await until { second.deliver != nil }
            XCTAssertFalse(host.controlEnabled || host.displayed)
            second.deliver?(frame) {}
            try await until { client.alternate == a.name }
            XCTAssertNotEqual(client.grant, old)
            XCTAssertTrue(client.hasPicture)
            XCTAssertTrue(client.send(.text("42")))
            try await until { second.sink.actions == [.text("42")] }
            client.switchApp()
            try await until { back.deliver != nil }
            back.deliver?(frame) {}
            try await until { client.alternate == b.name }
            XCTAssertNotEqual(client.grant, old)
            XCTAssertEqual(first.sink.actions, [.text("draft"), .begin(.zero)])
            XCTAssertTrue(back.sink.actions.isEmpty)
            XCTAssertEqual(activations, 2)
            XCTAssertEqual(offscreenChecks, 4)
            XCTAssertEqual(slideChecks, 4)
            // A switch request can race an already-sent host decision.
            // Do not record a successful switch until the host confirms it.
            host.disableControl()
            client.switchApp()
            XCTAssertNil(client.grant)
            try await until { client.controlLoss == .disabled }
            #if DEBUG
            XCTAssertTrue(client.history.normal?.contains("disabled") == true)
            #endif
            host.enableControl(for: try XCTUnwrap(host.controlRequest))
            try await until { client.grant != nil }
            let retired = try XCTUnwrap(client.grant)
            let delayed = client.inputHandler
            back.sink.available = false
            try await until { client.grant == nil && !host.controlEnabled }
            XCTAssertTrue(client.hasPicture)
            XCTAssertFalse(client.send(.click(.zero)))
            back.sink.available = true
            let staleOffer = try XCTUnwrap(host.controlRequest)
            valid = false
            XCTAssertNil(host.controlRequest)
            host.enableControl(for: staleOffer)
            XCTAssertFalse(host.controlEnabled)
            valid = true
            try await until { if case .available = client.controlAsk { return true }; return false }
            guard case .available(let request) = client.controlAsk else { return XCTFail() }
            client.requestControl(request)
            try await until { host.pendingRequest == request }
            XCTAssertFalse(host.controlEnabled)
            host.enableControl(for: try XCTUnwrap(host.controlRequest))
            try await until { client.grant != nil }
            XCTAssertNotEqual(retired, client.grant)
            XCTAssertFalse(delayed(.click(.zero)))
            XCTAssertTrue(client.send(.click(.zero)))
            try await until { back.sink.actions == [.click(.zero)] }
            host.stopSharing()
            try await until { client.grant == nil && !client.hasPicture }
            return
        }
        try await until { host.sharing == nil }
        try await Task.sleep(for: .milliseconds(300))
        if outcome == .interruptedSlide {
            XCTAssertEqual(slideChecks, 1)
        }
        if outcome == .stall { XCTAssertGreaterThan(slideChecks, 1) }
        XCTAssertNil(second.deliver)
        XCTAssertNil(host.alternate)
        XCTAssertNil(client.grant)
        XCTAssertNil(host.switchingTo)
        XCTAssertEqual(activations, 1)
    }

    @MainActor
    func testDesktopSwitchRefusesChangesBeforeAndAfterPress() async throws {
        enum Change: CaseIterable {
            case takeover, focus, display, slowLookup, pressFailed, wrongDestination, changedAfterPress, ambiguous
            case changedBeforeFrame, observerUnavailable, siblingAndBack, returnedToSource
        }
        for change in Change.allCases {
            let source = SyntheticSource(.display)
            source.entireDisplayID = CGMainDisplayID()
            source.selectedFrame = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
            let a = try XCTUnwrap(source.focus)
            var b = HostModel.Focus(name: "Reader", owner: getpid() + 1, window: 22, frame: a.frame,
                                    element: AXUIElementCreateApplication(getpid() + 1))
            b.visibleSelection = change == .observerUnavailable || change == .siblingAndBack
            var loseFocus: (() -> Void)?
            var current: HostModel.Focus? = a
            var sawOffscreen = false
            var display = CGMainDisplayID()
            var presses = 0
            let nav = HostModel.Navigation(current: { current }, valid: { _ in change != .ambiguous },
                                           awaitingSpace: { focus in
                XCTAssertEqual(change, .returnedToSource)
                XCTAssertEqual(focus, b)
                XCTAssertFalse(sawOffscreen)
                sawOffscreen = true
                // The next poll sees the original app again. The transition
                // must fail rather than wait for another activation.
                current = a
                return true
            }, desktopCapture: { _, id in
                XCTAssertEqual(change, .changedBeforeFrame)
                let wrong = SyntheticSource(.display)
                wrong.entireDisplayID = id &+ 1
                Task { @MainActor in
                    let frame = try await VideoTests.frame()
                    wrong.deliver?(frame) { XCTFail("Wrong display sent") }
                }
                return wrong
            }, appAction: { _, _, _, _ in
                DesktopInput.AppAction(destination: b) { valid in
                    switch change {
                    case .slowLookup: Thread.sleep(forTimeInterval: 0.55)
                    case .takeover: source.sink.interrupted = true
                    case .focus: current = b
                    case .display: display &+= 1
                    default: break
                    }
                    guard valid() else { return false }
                    presses += 1
                    current = change == .wrongDestination ? SyntheticSource.makeFocus(7) : b
                    if change == .returnedToSource { current = nil }
                    if change == .changedAfterPress { display &+= 1 }
                    if change == .siblingAndBack {
                        // The polling loop sees the expected target again.
                        // Only the notification records the interruption.
                        XCTAssertNotNil(loseFocus)
                        loseFocus?()
                    }
                    return change != .pressFailed
                }
            }, watchSelection: { focus, changed in
                XCTAssertEqual(focus, b)
                guard change != .observerUnavailable else { return nil }
                loseFocus = changed
                return AnyCancellable { loseFocus = nil }
            }, displayID: { display })
            let (host, client, mac, phone, _) = fixture(navigation: nav)
            defer { host.shutdown() }
            mac.record = Trust(address: "192.168.1.1", key: Invitation.randomKey())
            phone.record = mac.record
            host.restore()
            client.restore()
            try await until { host.state == .paired }
            client.reconnect()
            try await until { host.state == .connected && client.state == .connected }
            let frame = try await VideoTests.frame()
            host.startSharing(source)
            source.deliver?(frame) {}
            try await until { host.displayed }
            host.enableControl(for: try XCTUnwrap(host.controlRequest), desktop: true)
            try await until { client.desktopControl }
            XCTAssertTrue(client.send(.click(.zero)))
            if change == .returnedToSource {
                XCTAssertTrue(client.send(.text("stale")))
                try await until { sawOffscreen && client.grant == nil && !client.hasPicture }
                XCTAssertFalse(host.controlEnabled)
            }
            try await until { host.sharing == nil && client.video == nil && !client.switching }
            XCTAssertEqual(presses, [.takeover, .focus, .display, .slowLookup, .observerUnavailable].contains(change) ? 0 : 1)
            XCTAssertNil(loseFocus)
            XCTAssertEqual(sawOffscreen, change == .returnedToSource)
            XCTAssertNil(client.grant)
            XCTAssertFalse(host.desktopControl || host.controlEnabled || client.desktopControl)
            XCTAssertTrue(source.sink.actions.isEmpty)
        }
    }

    @MainActor
    func testColdLaunchNeverInheritsInputWhileWaitingOrAfterTimeout() async throws {
        let source = SyntheticSource(.display)
        source.selectedFrame = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        source.entireDisplayID = CGMainDisplayID()
        let launch = try XCTUnwrap(DesktopInput.DockLaunch(URL(fileURLWithPath: "/System/Applications/Calculator.app")))
        var presses = 0
        let nav = HostModel.Navigation(current: { source.focus }, desktopCapture: { _, _ in
            XCTFail("No matching activation or window")
            return source
        }, appAction: { _, _, _, _ in
            DesktopInput.AppAction(launch: launch) { valid in
                guard valid(), source.stopped else { return false }
                presses += 1
                return true
            }
        })
        let (host, client, mac, phone, _) = fixture(navigation: nav)
        defer { host.shutdown() }
        mac.record = Trust(address: "192.168.1.1", key: Invitation.randomKey())
        phone.record = mac.record
        host.restore()
        client.restore()
        try await until { host.state == .paired }
        client.reconnect()
        try await until { host.state == .connected && client.state == .connected }
        let frame = try await VideoTests.frame()
        host.startSharing(source)
        source.deliver?(frame) {}
        try await until { host.displayed }
        host.enableControl(for: try XCTUnwrap(host.controlRequest), desktop: true)
        try await until { client.desktopControl }
        XCTAssertTrue(client.send(.click(.zero)))
        try await until { client.switching && source.stopped }
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertNotNil(host.switchingTo)
        XCTAssertNil(host.controlRequest)
        XCTAssertFalse(client.hasPicture || host.controlEnabled || client.send(.text("stale")))
        try await until(attempts: 1000) { host.sharing == nil && !client.switching }
        XCTAssertEqual(presses, 1)
        XCTAssertTrue(source.sink.actions.isEmpty)
        XCTAssertNil(host.switchingTo)
        XCTAssertFalse(client.hasPicture || client.desktopControl || host.controlEnabled)
    }

    @MainActor
    func testDesktopDockNeedsConsentAndFreshDestination() async throws {
        try await exerciseDesktopSelection(visible: false)
    }

    func testCaptureStartupRequiresTypedInterruptionBeforeAnySample() {
        let interruption = CocoaError(.xpcConnectionInterrupted)
        let startup = CaptureStartup()
        XCTAssertFalse(startup.retry(interruption))
        startup.arm(until: .now.advanced(by: .seconds(1))) { true }
        XCTAssertFalse(startup.retry(NSError(domain: "Other", code: (interruption as NSError).code)))
        XCTAssertFalse(startup.retry(CocoaError(.xpcConnectionInvalid)))
        startup.observedSample()
        XCTAssertFalse(startup.retry(interruption))
        XCTAssertTrue(startup.transferValid)

        let expired = CaptureStartup()
        expired.arm(until: .now) { true }
        XCTAssertFalse(expired.retry(interruption))
        let replacement = CaptureStartup()
        var current = true
        replacement.arm(until: .now.advanced(by: .seconds(1))) { current }
        XCTAssertTrue(replacement.retry(interruption))
        XCTAssertFalse(replacement.retry(interruption))
        replacement.observedSample()
        XCTAssertTrue(replacement.transferValid)
        current = false
        XCTAssertFalse(replacement.transferValid)
    }

    func testCaptureStartupInterruptedAfterFirstFrame() {
        let interruption = CocoaError(.xpcConnectionInterrupted)
        var now = ContinuousClock.now
        let deadline = now.advanced(by: .seconds(8))
        let expired = CaptureStartup()
        expired.arm(until: deadline, now: { now }) { true }
        XCTAssertTrue(expired.retry(interruption))
        XCTAssertTrue(expired.transferValid)
        now = deadline
        XCTAssertFalse(expired.transferValid)

        let old = NSObject(), new = NSObject()
        let stopped = CaptureStartup()
        stopped.arm(until: deadline) { true }
        XCTAssertTrue(stopped.didStop(old, active: old))
        XCTAssertFalse(stopped.retry(interruption))
        let replaced = CaptureStartup()
        replaced.arm(until: deadline) { true }
        XCTAssertTrue(replaced.retry(interruption))
        XCTAssertFalse(replaced.didStop(old, active: new))
        XCTAssertTrue(replaced.transferValid)
        XCTAssertTrue(replaced.didStop(new, active: new))
        XCTAssertFalse(replaced.retry(interruption))
        XCTAssertFalse(replaced.transferValid)
    }

    @MainActor
    func testDesktopDockReturnBelongsOnlyToTheNextUninterruptedGrant() async throws {
        enum Route: CaseIterable {
            case takeoverBeforeReplacement, changedDuringReplacement, stopDuringReplacement, lostConnection
            case takeoverAfterFirstFrame, changeMakingInput, skipReturn, skipChanged
            case success, noObserver, changedOnDeparture, changedBefore, changedDuring, changedBeforeFrame
            case invalidInventory, failed, disable, disconnect, miss, lostForeground
        }
        for route in Route.allCases {
            let first = SyntheticSource(.display), second = SyntheticSource(.display), back = SyntheticSource(.display)
            first.canRetainFocus = route != .noObserver
            let a = try XCTUnwrap(first.focus)
            let b = HostModel.Focus(name: "Other", owner: getpid() + 1, window: 22, frame: a.frame,
                                    element: AXUIElementCreateApplication(getpid() + 1))
            second.focus = b
            for page in [first, second, back] {
                page.selectedFrame = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
                page.entireDisplayID = CGMainDisplayID()
            }
            var current = a, presses = 0, departures = 0
            let dock = RemoteAction.click(CGPoint(x: 0.4, y: 0.95))
            let nav = HostModel.Navigation(current: { current }, valid: { _ in true }, desktopCapture: { focus, _ in
                focus == b ? second : back
            }, appAction: { point, from, previous, _ in
                if from == a {
                    XCTAssertNil(previous)
                    return DesktopInput.AppAction(destination: b, kind: .offscreenDock) { valid in
                        guard valid() else { return false }
                        departures += 1
                        current = b
                        return true
                    }
                }
                guard point != .zero else { return nil }
                if route == .disable || route == .miss {
                    XCTAssertNil(previous)
                    return nil
                }
                XCTAssertEqual(previous, a)
                guard previous != nil else { return nil }
                return DesktopInput.AppAction.dockReturn(a, verified: route != .invalidInventory) { valid in
                    guard valid() else { return false }
                    presses += 1
                    if route == .failed { return false }
                    current = a
                    if route == .changedDuring { first.focusChanged?() }
                    return true
                }
            }, dockOrigin: { $0 })
            let (host, client, mac, phone, _) = fixture(navigation: nav)
            defer { host.shutdown() }
            @MainActor
            func waitForRoute(line: UInt = #line, _ check: () -> Bool) async throws {
                do {
                    try await until(check)
                } catch {
                    let activated = host.captureError == "Unexpected application activation during switching."
                    XCTFail("Dock return \(route) timed out. Unexpected activation: \(activated)", line: line)
                    throw error
                }
            }
            mac.record = Trust(address: "192.168.1.1", key: Invitation.randomKey())
            phone.record = mac.record
            host.restore()
            client.restore()
            try await waitForRoute { host.state == .paired }
            client.reconnect()
            try await waitForRoute { host.state == .connected && client.state == .connected }
            let frame = try await VideoTests.frame()
            host.startSharing(first)
            first.deliver?(frame) {}
            try await waitForRoute { host.displayed }
            host.enableControl(for: try XCTUnwrap(host.controlRequest), desktop: true)
            try await waitForRoute { client.desktopControl }
            let outgoing = try XCTUnwrap(client.grant)
            XCTAssertTrue(client.send(dock))
            try await waitForRoute { second.deliver != nil }
            let interruption = CocoaError(.xpcConnectionInterrupted)
            if route == .changeMakingInput {
                XCTAssertTrue(second.startup.retry(interruption))
                var published = false
                let watch = host.$desktopControl.dropFirst().sink { if $0 { published = true } }
                defer { watch.cancel() }
                second.makingInput = { current = a }
                second.deliver?(frame) {}
                try await waitForRoute { host.sharing == nil && !client.hasPicture }
                XCTAssertEqual(current, a)
                XCTAssertFalse(published || host.controlEnabled || client.desktopControl)
                XCTAssertTrue(second.stopped && second.sink.actions.isEmpty)
                continue
            }
            if route == .takeoverAfterFirstFrame {
                XCTAssertTrue(second.startup.retry(interruption))
                second.deliver?(frame) {
                    XCTAssertFalse(host.controlEnabled)
                    first.sink.interrupted = true
                    second.deliver?(frame) { XCTFail("Second frame after takeover") }
                }
                try await waitForRoute { host.sharing == nil && !client.hasPicture }
                XCTAssertTrue(first.sink.interrupted && second.stopped)
                XCTAssertFalse(host.controlEnabled || client.desktopControl)
                continue
            }
            if route == .takeoverBeforeReplacement {
                first.sink.interrupted = true
                XCTAssertFalse(second.startup.retry(interruption))
                try await waitForRoute { host.sharing == nil && !client.hasPicture }
                continue
            }
            if [.changedDuringReplacement, .stopDuringReplacement, .lostConnection].contains(route) {
                XCTAssertTrue(second.startup.retry(interruption))
                if route == .changedDuringReplacement { current = a }
                if route == .stopDuringReplacement { host.stopSharing() }
                if route == .lostConnection {
                    client.restore()
                    try await waitForRoute { host.sharing == nil }
                }
                second.deliver?(frame) { XCTFail("Replacement frame acknowledged after interruption") }
                try await waitForRoute { host.sharing == nil && !client.hasPicture }
                XCTAssertFalse(host.controlEnabled || client.desktopControl)
                XCTAssertTrue(second.stopped && second.sink.actions.isEmpty)
                XCTAssertEqual(departures, 1)
                continue
            }
            if route == .success {
                XCTAssertFalse(first.startup.retry(interruption))
                XCTAssertTrue(second.startup.retry(interruption))
                XCTAssertFalse(second.startup.retry(interruption))
                XCTAssertEqual(departures, 1)
                XCTAssertFalse(host.controlEnabled || host.displayed)
            }
            if route == .changedOnDeparture { first.focusChanged?() }
            second.deliver?(frame) {}
            try await waitForRoute {
                client.desktopControl && client.hasPicture && client.grant != nil && client.grant != outgoing
            }
            let destination = try XCTUnwrap(client.grant)
            XCTAssertEqual(first.focusChanged != nil, route != .noObserver)
            let skipped = route == .skipReturn || route == .skipChanged
            if skipped {
                second.sink.rejectNext = .webField
                XCTAssertTrue(client.send(.click(CGPoint(x: 0.4, y: 0.4))))
                try await waitForRoute { client.pendingTap != nil }
                XCTAssertNotNil(first.focusChanged)
            }
            if route == .changedBefore || route == .skipChanged { first.focusChanged?() }
            if route == .disconnect {
                client.restore()
                try await waitForRoute { host.sharing == nil && first.focusChanged == nil }
                continue
            }
            if route == .disable {
                host.disableControl()
                try await waitForRoute { !client.desktopControl && first.focusChanged == nil }
                host.enableControl(for: try XCTUnwrap(host.controlRequest), desktop: true)
                try await waitForRoute {
                    client.desktopControl && client.grant != nil && client.grant != destination
                }
            }
            if route == .miss {
                XCTAssertTrue(client.send(.click(.zero)))
                try await waitForRoute { client.outsideTap == 1 && first.focusChanged == nil }
            }
            if route == .lostForeground { second.focus = nil }
            XCTAssertTrue(client.send(dock))
            if route == .miss || route == .disable {
                try await waitForRoute { client.outsideTap == (route == .miss ? 2 : 1) }
                XCTAssertEqual(presses, 0)
                continue
            }
            XCTAssertEqual(client.send(.text("stale")), !skipped)
            if [.invalidInventory, .changedOnDeparture, .noObserver, .lostForeground].contains(route) {
                try await waitForRoute { host.sharing == nil && !client.hasPicture || !second.sink.actions.isEmpty }
                XCTAssertNil(host.sharing)
                XCTAssertNil(first.focusChanged)
                XCTAssertNil(client.outsideTap)
                XCTAssertFalse(host.controlEnabled || client.desktopControl)
                XCTAssertTrue(second.sink.actions.isEmpty)
                XCTAssertEqual(presses, 0)
                continue
            }
            if route == .changedBeforeFrame {
                try await waitForRoute { back.deliver != nil }
                first.focusChanged?()
                XCTAssertNil(host.sharing)
                XCTAssertFalse(back.startup.retry(CocoaError(.xpcConnectionInterrupted)))
                back.deliver?(frame) { XCTFail("Frame after focus loss acknowledged") }
                try await waitForRoute { host.sharing == nil && !client.hasPicture && !client.switching }
                XCTAssertFalse(host.displayed || host.controlEnabled || client.desktopControl)
                XCTAssertTrue(back.sink.actions.isEmpty && second.sink.actions.isEmpty)
                continue
            }
            if route == .success || route == .skipReturn {
                try await waitForRoute { back.deliver != nil }
                XCTAssertTrue(back.startup.retry(interruption))
                XCTAssertFalse(client.hasPicture || client.desktopControl || host.controlEnabled)
                second.deliver?(frame) { XCTFail("Old frame acknowledged") }
                XCTAssertFalse(host.displayed)
                back.deliver?(frame) {}
                try await waitForRoute {
                    client.hasPicture && client.desktopControl && first.focusChanged == nil &&
                        client.grant != nil && client.grant != outgoing && client.grant != destination
                }
                XCTAssertTrue(back.sink.actions.isEmpty)
                XCTAssertTrue(client.send(.text("fresh")))
                try await waitForRoute { client.applied == 1 }
                XCTAssertEqual(back.sink.actions, [.text("fresh")])
            } else {
                try await waitForRoute { host.sharing == nil && !client.hasPicture && first.focusChanged == nil }
                XCTAssertNil(back.deliver)
                XCTAssertFalse(client.desktopControl || host.controlEnabled)
            }
            XCTAssertEqual(presses, route == .changedBefore || route == .skipChanged ? 0 : 1)
            XCTAssertTrue(first.sink.actions.isEmpty && second.sink.actions.isEmpty)
        }
    }

    func testEncoderFailurePreemptsWindowRecovery() {
        func stale() -> Bool { XCTFail("Window failure masked encoder failure"); return false }
        for bytes in [nil, Data()] {
            guard case .failed = DisplayStream.EncodedFrame(bytes, valid: stale()) else { return XCTFail() }
        }
        guard case .invalidContent = DisplayStream.EncodedFrame(Data([1]), valid: false) else { return XCTFail() }
    }

    @MainActor
    func testSingleDesktopRecheck() async throws {
        try await exerciseRecheck(.success)
    }

    private enum RecheckCase: CaseIterable {
        case success, ordinary, inFlight, touching, dragging, unavailable, focus, changed, takeover, inventory
        case lateTakeover, stop, repeatFailure, timeout, pendingVideo, slowObserver
    }

    @MainActor
    func testDesktopRecheckStopsOnUncertainty() async throws {
        for route in RecheckCase.allCases where route != .success { try await exerciseRecheck(route) }
    }

    @MainActor
    private func exerciseRecheck(_ route: RecheckCase) async throws {
        let start = SyntheticSource(.display), source = SyntheticSource(.display), fresh = SyntheticSource(.display)
        let a = try XCTUnwrap(start.focus)
        var b = HostModel.Focus(name: "Reader", owner: getpid() + 1, window: 2, frame: a.frame,
                                element: AXUIElementCreateApplication(getpid() + 1))
        b.visibleSelection = true
        let inventory = try XCTUnwrap(WindowInventory([b.element, a.element], pinned: b.element))
        source.focus = b
        fresh.focus = b
        for screen in [start, source, fresh] {
            screen.selectedFrame = CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
            screen.entireDisplayID = CGMainDisplayID()
            screen.sink.inventory = inventory
        }
        var current = a
        var activations = 0, captures = 0
        var elapsed = Duration.zero
        let nav = HostModel.Navigation(current: { current }, valid: { $0 == b },
            activate: { _ in XCTFail("Recheck activated an app"); return false },
            desktopCapture: { focus, _ in
                XCTAssertEqual(focus, b)
                captures += 1
                return captures == 1 ? source : fresh
            }, appAction: { _, _, _, _ in
                DesktopInput.AppAction(destination: b) { valid in
                    guard valid() else { return false }
                    activations += 1
                    current = b
                    return true
                }
            }, watchSelection: { _, _ in AnyCancellable {} }, now: { .now.advanced(by: elapsed) })
        let (host, client, mac, phone, _) = fixture(navigation: nav)
        defer { host.shutdown() }
        mac.record = Trust(address: "192.168.1.1", key: Invitation.randomKey())
        phone.record = mac.record
        host.restore()
        client.restore()
        try await until { host.state == .paired }
        client.reconnect()
        try await until { host.state == .connected && client.state == .connected }
        let frame = try await VideoTests.frame()
        host.startSharing(start)
        start.deliver?(frame) {}
        try await until { host.displayed }
        let offer = try XCTUnwrap(host.controlRequest)
        XCTAssertTrue(offer.offersRecheck)
        host.enableControl(for: offer, allowRecheck: true)
        XCTAssertFalse(host.controlEnabled)
        host.enableControl(for: offer, desktop: true, allowRecheck: route != .ordinary)
        try await until { client.desktopControl }
        XCTAssertTrue(client.send(.click(.zero)))
        try await until { source.deliver != nil }
        source.deliver?(frame) {}
        try await until { client.desktopControl && client.hasPicture }
        let prior = try XCTUnwrap(client.grant)
        let oldHandler = client.inputHandler
        let point = CGPoint(x: 0.5, y: 0.5)
        let action: RemoteAction = route == .dragging ? .begin(point) : .click(point)
        XCTAssertTrue(client.send(action))
        try await until { client.applied == 1 }
        client.idleSurface = { $0 == prior && route != .touching }
        source.canRetainFocus = route != .unavailable
        if route == .inFlight { XCTAssertTrue(client.send(.text("late"))) }
        if route == .pendingVideo { source.deliver?(frame) { XCTFail("Late video receipt resumed old source") } }
        if route == .slowObserver { source.onRetain = { elapsed = .seconds(4) } }
        source.staleInventory = inventory
        source.failed?()
        if route == .pendingVideo || route == .slowObserver {
            XCTAssertNil(host.sharing)
            #if DEBUG
            XCTAssertNil(host.history.recheck)
            #endif
        }
        XCTAssertTrue(source.stopped)
        XCTAssertFalse(host.controlEnabled || host.recheckAllowed)
        source.deliver?(frame) { XCTFail("Retired frame delivered") }
        switch route {
        case .focus: try XCTUnwrap(source.focusChanged)()
        case .changed: current = a
        case .takeover: source.sink.interrupted = true
        case .inventory: source.sink.inventory = WindowInventory([b.element], pinned: b.element)
        case .lateTakeover, .stop, .repeatFailure, .success, .timeout:
            try await until { client.switching && client.video == nil }
            XCTAssertFalse(client.hasPicture || host.controlEnabled)
            try await until { fresh.deliver != nil && client.video != nil }
            XCTAssertNil(client.grant)
            XCTAssertFalse(client.hasPicture || host.controlEnabled || client.send(.delete))
            XCTAssertFalse(client.switching)
            XCTAssertNil(host.controlRequest)
            XCTAssertNotNil(source.focusChanged)
            if route == .stop { host.stopSharing(); break }
            if route == .timeout { break }
            if route == .lateTakeover { fresh.makingInput = { source.sink.interrupted = true } }
            fresh.deliver?(frame) {}
            if route == .lateTakeover { break }
            try await until { client.desktopControl && client.hasPicture }
            XCTAssertNotEqual(client.grant, prior)
            #if DEBUG
            XCTAssertNotNil(host.history.recheck)
            XCTAssertEqual(client.history.recheck, host.history.recheck)
            #endif
            XCTAssertFalse(oldHandler(.text("stale")))
            XCTAssertTrue(fresh.sink.actions.isEmpty)
            XCTAssertFalse(host.recheckAllowed)
            XCTAssertTrue(client.send(.text("fresh")))
            try await until { client.applied == 1 }
            XCTAssertEqual(fresh.sink.actions, [.text("fresh")])
            if route == .success { host.stopSharing() }
            else {
                fresh.staleInventory = inventory
                fresh.failed?()
            }
        default: break
        }
        try await until(attempts: 1000) { host.sharing == nil && !client.hasPicture && !client.switching }
        XCTAssertFalse(host.controlEnabled || client.desktopControl || host.recheckAllowed)
        XCTAssertEqual(activations, 1)
        XCTAssertEqual(source.sink.actions, [action])
        XCTAssertEqual(source.sink.releases, route == .dragging ? 1 : 0)
        XCTAssertLessThanOrEqual(captures, 2)
        if route != .success && route != .repeatFailure { XCTAssertTrue(fresh.sink.actions.isEmpty) }
    }

    @MainActor
    func testVisibleSelectionConsumesTapAndWaitsForFreshDestination() async throws {
        try await exerciseDesktopSelection(visible: true)
    }

    @MainActor
    private func exerciseDesktopSelection(visible: Bool) async throws {
        let before = SyntheticSource(.display), after = SyntheticSource(.display)
        let a = try XCTUnwrap(before.focus)
        var b = HostModel.Focus(name: "Reader", owner: getpid() + 1, window: 22, frame: a.frame,
                                element: AXUIElementCreateApplication(getpid() + 1))
        b.visibleSelection = visible
        var observing = false
        after.focus = b
        for page in [before, after] {
            page.selectedFrame = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
            page.entireDisplayID = CGMainDisplayID()
        }
        var current = a
        var activations = 0
        let dockPoint = CGPoint(x: 0.4, y: 0.95)
        let nav = HostModel.Navigation(current: { current }, valid: { $0 == b }, desktopCapture: { focus, id in
            XCTAssertEqual(id, CGMainDisplayID())
            XCTAssertEqual(b, focus)
            return after
        }, appAction: { point, from, _, miss in
            guard point == dockPoint, from == a else {
                miss.window = .inventory
                miss.dock = .window
                return nil
            }
            if !visible { miss.window = .application } // Dock activation still succeeds.
            return DesktopInput.AppAction(destination: b) { valid in
                guard valid() else { return false }
                XCTAssertTrue(before.stopped)
                XCTAssertEqual(observing, visible)
                current = b
                activations += 1
                return true
            }
        }, watchSelection: { focus, _ in
            XCTAssertEqual(focus, b)
            observing = true
            return AnyCancellable { observing = false }
        })
        let (host, client, mac, phone, _) = fixture(navigation: nav)
        defer { host.shutdown() }
        mac.record = Trust(address: "192.168.1.1", key: Invitation.randomKey())
        phone.record = mac.record
        host.restore()
        client.restore()
        try await until { host.state == .paired }
        client.reconnect()
        try await until { host.state == .connected && client.state == .connected }
        let frame = try await VideoTests.frame()
        host.startSharing(before)
        before.deliver?(frame) {}
        try await until { host.displayed }
        XCTAssertFalse(client.send(.click(dockPoint)))
        let offer = try XCTUnwrap(host.controlRequest)
        before.entireDisplayID = nil
        host.enableControl(for: offer, desktop: true)
        host.enableControl(for: try XCTUnwrap(host.controlRequest), desktop: true)
        XCTAssertFalse(host.controlEnabled)
        before.entireDisplayID = CGMainDisplayID()
        host.enableControl(for: offer)
        try await until { client.grant != nil }
        XCTAssertTrue(client.send(.click(dockPoint)))
        try await until { client.outsideTap == 1 }
        XCTAssertFalse(host.desktopControl || client.desktopControl)
        XCTAssertFalse(client.desktopEditing || client.send(.key(.paste)))
        XCTAssertEqual(activations, 0)
        host.disableControl()
        try await until { client.grant == nil }
        host.enableControl(for: offer, desktop: true)
        XCTAssertFalse(host.controlEnabled)
        host.enableControl(for: try XCTUnwrap(host.controlRequest), desktop: true)
        try await until { client.desktopControl }
        let grant = try XCTUnwrap(client.grant)
        XCTAssertTrue(client.send(.click(.zero))) // No app or verified Dock item.
        try await until { client.outsideTap == 1 }
        XCTAssertEqual(client.grant, grant)
        XCTAssertTrue(before.sink.actions.isEmpty)
        XCTAssertEqual(activations, 0)
        XCTAssertTrue(client.send(.click(dockPoint)))
        XCTAssertTrue(client.send(.click(CGPoint(x: 0.4, y: 0.4))))
        XCTAssertTrue(client.send(.text("stale")))
        try await until { after.deliver != nil }
        XCTAssertEqual(observing, visible)
        XCTAssertNil(client.grant)
        XCTAssertNil(host.controlRequest)
        XCTAssertFalse(client.hasPicture || host.controlEnabled || client.send(.delete))
        before.deliver?(frame) { XCTFail("Old picture acknowledged") }
        XCTAssertFalse(host.displayed)
        after.deliver?(frame) {}
        try await until { client.desktopControl && client.hasPicture }
        XCTAssertFalse(observing)
        XCTAssertNotEqual(client.grant, grant)
        XCTAssertTrue(before.sink.actions.isEmpty && after.sink.actions.isEmpty)
        XCTAssertEqual(activations, 1)
        #if DEBUG
        XCTAssertTrue(host.history.report.contains("ignoredOutside#1 window=inventory dock=window"))
        XCTAssertFalse(host.history.report.contains("window=application"))
        XCTAssertFalse(client.history.report.contains("window=inventory"))
        XCTAssertFalse(client.history.report.contains("dock=window"))
        #endif
        let firstClick = RemoteAction.click(CGPoint(x: 0.5, y: 0.5))
        XCTAssertTrue(client.send(firstClick))
        try await until { client.applied == 1 }
        XCTAssertEqual(after.sink.actions, [firstClick])
        XCTAssertTrue(client.send(.text("fresh")))
        try await until { client.applied == 2 }
        XCTAssertEqual(after.sink.actions, [firstClick, .text("fresh")])
        XCTAssertTrue(client.desktopEditing)
        let shortcuts: [RemoteAction] = [.key(.copy), .key(.cut), .key(.paste), .key(.redo)]
        for action in shortcuts { XCTAssertTrue(client.send(action)) }
        try await until { client.applied == 6 }
        XCTAssertEqual(after.sink.actions, [firstClick, .text("fresh")] + shortcuts)
        client.restore()
        XCTAssertFalse(client.desktopEditing || client.send(.key(.paste)))
        try await until { host.sharing == nil }
        XCTAssertFalse(client.desktopControl || host.desktopControl || host.controlEnabled)
        client.reconnect()
        try await until { client.state == .connected }
        XCTAssertFalse(client.desktopControl || host.controlEnabled || client.hasPicture)
    }

    @MainActor
    func testMissAcknowledgedWithoutDeliveryOrLossOfNextTap() async throws {
        let (host, client, mac, phone, _) = fixture()
        defer { host.shutdown() }
        mac.record = Trust(address: "192.168.1.1", key: Invitation.randomKey())
        phone.record = mac.record
        host.restore()
        client.restore()
        try await until { host.state == .paired }
        client.reconnect()
        try await until { host.state == .connected && client.state == .connected }
        let source = SyntheticSource(.display)
        source.selectedFrame = CGRect(x: 0.3, y: 0.3, width: 0.4, height: 0.4)
        let frame = try await VideoTests.frame()
        host.startSharing(source)
        source.deliver?(frame) {}
        try await until { host.displayed }
        host.enableControl(for: try XCTUnwrap(host.controlRequest))
        try await until { client.grant != nil }
        let grant = client.grant
        XCTAssertTrue(client.send(.click(.zero)))
        try await until { client.outsideTap == 1 }
        XCTAssertTrue(source.sink.actions.isEmpty)
        let click = RemoteAction.click(CGPoint(x: 0.5, y: 0.5))
        XCTAssertTrue(client.send(click))
        try await until { client.applied == 2 }
        XCTAssertEqual(client.grant, grant)
        XCTAssertNil(client.outsideTap)
        XCTAssertEqual(source.sink.actions, [click])
        host.stopSharing()
        try await until { client.video == nil }
        #if DEBUG
        for report in [host.history.report, client.history.report] {
            XCTAssertTrue(report.contains("actions=2 handled=1 ignored=1"))
            XCTAssertTrue(report.contains("ignoredOutside#1"))
        }
        #endif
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
        XCTAssertEqual(host.controlledApp, "Synthetic")
        XCTAssertTrue(client.send(.begin(.zero)))
        try await until { next.sink.actions.count == 1 }
        next.failed?()
        try await until { client.grant == nil && !client.hasPicture }
        XCTAssertNil(host.controlledApp)
        XCTAssertEqual(next.sink.releases, 1)
        XCTAssertFalse(client.send(.delete))
        XCTAssertEqual(next.sink.actions, [.begin(.zero)])
    }

    @MainActor
    func testScrollDisplacementWithDelayedAcknowledgment() async throws {
        let (host, client, mac, phone, _) = fixture()
        defer { host.shutdown() }
        mac.record = Trust(address: "192.168.1.1", key: Invitation.randomKey())
        phone.record = mac.record
        host.restore()
        client.restore()
        try await until { host.state == .paired }
        client.reconnect()
        try await until { client.state == .connected && host.state == .connected }
        let source = SyntheticSource(.display)
        let frame = try await VideoTests.frame()
        host.startSharing(source)
        source.deliver?(frame) {}
        try await until { host.displayed }
        host.enableControl(for: try XCTUnwrap(host.controlRequest))
        try await until { client.grant != nil }
        let grant = try XCTUnwrap(client.grant)
        let point = CGPoint(x: 0.5, y: 0.45)
        // Stay on the main actor without yielding to acknowledgments.
        // A pan recognizer retains translation until the send succeeds.
        let size = CGSize(width: 100, height: 100)
        let view = Viewport(bounds: size, content: size)
        var translation: CGFloat = 0
        for index in 1...35 {
            translation = view.scrollRemainder(at: CGPoint(x: 50, y: 45), distance: translation - 8,
                                               phase: index == 35 ? .lifted : .moving) {
                client.sendScroll($0, $1, $2, grant)
            }
        }
        XCTAssertEqual(translation, 0)
        try await until { source.sink.actions.count >= 2 }
        XCTAssertEqual(source.sink.actions, [.scroll(point, -120), .scroll(point, -160)])
        host.disableControl()
        try await until { client.grant == nil }
        host.enableControl(for: try XCTUnwrap(host.controlRequest))
        try await until { client.grant != nil }
        XCTAssertFalse(client.sendScroll(point, -20, true, grant))
        XCTAssertEqual(source.sink.actions.count, 2)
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
