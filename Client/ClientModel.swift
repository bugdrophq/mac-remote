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
    enum ControlAsk: Equatable {
        case unavailable, available(UUID), pending(UUID), closed
    }
    @Published private(set) var controlAsk = ControlAsk.unavailable
    private enum Approval: Equatable {
        case offered(OneUseOffer), starting(UUID), viewing, requestingControl(UUID), controlling, switching
    }
    @Published private var approval: Approval?
    var oneUseOffer: OneUseOffer? {
        if case .offered(let offer) = approval { return offer }
        return nil
    }
    var oneUseViewing: Bool { approval != nil && video != nil }
    var startingView: Bool {
        if case .starting = approval { return true }
        return false
    }
    @Published private(set) var inputMode = InputMode.tap
    @Published private(set) var grant: UUID?
    @Published private(set) var alternate: String?
    @Published private(set) var switching = false
    @Published private(set) var nextClick = ClickMode.single
    @Published private(set) var controlLoss: ControlReason?
    @Published private(set) var outsideTap: UInt64?
    @Published private(set) var stoppedReason: ControlReason?
    @Published private(set) var pendingTap: UUID?
    @Published private(set) var needsFocus = false
    private(set) var touchRevision: UInt64 = 0
    @Published private(set) var desktopControl = false
    private(set) var desktopEditing = false
    private var label: UInt64?
    private var requestedSwitch: UUID?
    #if DEBUG
    private(set) var history = ControlHistory()
    func clearReport() {
        guard video == nil else { return }
        history = ControlHistory()
        objectWillChange.send()
    }
    #endif

    var finishTouches: (() -> Void)?
    var idleSurface: ((UUID) -> Bool)?
    func gestureStart() -> UInt64 { sent }
    func record(_ gesture: GestureSummary, from start: UInt64, for expected: UUID?) {
        #if DEBUG
        guard grant == expected, video != nil else { return }
        history.gesture(gesture, before: start, after: sent)
        #endif
    }

    #if DEBUG
    private(set) var sent: UInt64 = 0
    var inputSummary: String {
        guard let label, grant != nil else { return "" }
        return "Sent \(sent) · " + String(label, radix: 16)
    }
    @Published private(set) var applied: UInt64 = 0
    #else
    private var sent: UInt64 = 0
    private(set) var applied: UInt64 = 0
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
            channel?.send(invitation == nil ? .reconnectScoped(only: only, oneUse: only == nil ? true : nil) : .request)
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
                #if DEBUG
                self.history.picture()
                #endif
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
            case (.connected, .oneUse(let offer)) where only == nil && invitation == nil:
                guard self.active else { self.restore(); return }
                switch offer {
                case .view?:
                    guard self.video == nil, !self.switching, self.approval == nil else { channel.close(); return }
                case .control(_, let stream)?:
                    guard self.approval == .viewing, self.hasPicture, self.target == .display,
                          self.streamID == stream, self.grant == nil else { channel.close(); return }
                case nil:
                    guard self.approval != nil, self.grant == nil else { channel.close(); return }
                }
                self.stoppedReason = nil
                self.approval = offer.map(Approval.offered) ?? (self.video == nil ? nil : .viewing)
            case (.connected, .viewing(let target, let id, let requestID)) where self.video == nil:
                guard self.active, only == nil || target == only else { channel.close(); return }
                if let approval = self.approval {
                    guard target == .display, requestID == nil,
                          approval == .starting(id) || (self.switching && approval == .switching)
                    else { channel.close(); return }
                    self.approval = self.switching ? .requestingControl(id) : .viewing
                }
                self.stoppedReason = nil
                self.switching = false
                self.target = target
                #if DEBUG
                self.history.note(.viewing)
                #endif
                self.streamID = id
                self.controlAsk = requestID.map(ControlAsk.available) ?? .unavailable
                let video = AVSampleBufferDisplayLayer()
                video.videoGravity = .resizeAspect
                self.video = video
            case (.connected, .requestClosed(let id)):
                if self.controlAsk == .pending(id) { self.controlAsk = .closed }
            case (.connected, .control(let id, let grant, let alternate, let notice, let mode, let requestID,
                                       let desktop, let editKeys, let needsFocus))
                where id == self.streamID:
                guard self.active else { self.restore(); return }
                if let approval = self.approval {
                    guard requestID == nil else { channel.close(); return }
                    if grant != nil {
                        guard approval == .requestingControl(id), desktop == true, self.hasPicture
                        else { channel.close(); return }
                        self.approval = .controlling
                    } else {
                        guard approval == .controlling else { channel.close(); return }
                        let matched = notice?.matched(to: self.label, sent: self.sent)
                        self.approval = matched?.reason == .switching ? .switching : .viewing
                    }
                }
                if desktop == true && (grant == nil || self.target != .display || only != nil || alternate != nil) {
                    channel.close()
                    return
                }
                if self.grant != nil || self.requestedSwitch != nil {
                    let detail = (notice ?? ControlNotice(label: nil)).matched(to: self.label, sent: self.sent)
                    self.finishGrant(detail)
                    self.controlLoss = detail.reason == .switching || detail.reason == .stopped ? nil : detail.reason
                }
                self.label = grant == nil ? nil : notice?.label
                if grant != nil {
                    self.controlLoss = nil
                    #if DEBUG
                    self.history.begin(self.target, switching: alternate != nil)
                    #endif
                }
                self.alternate = grant == nil ? nil : alternate
                self.needsFocus = grant != nil && needsFocus == true
                self.desktopControl = desktop == true
                self.desktopEditing = self.desktopControl && mode == .full && editKeys == true
                self.resetClick()
                self.controlAsk = grant == nil ? requestID.map(ControlAsk.available) ?? .unavailable : .unavailable
                self.inputMode = grant == nil ? .tap : mode ?? .tap
                self.grant = grant
                self.sent = 0
                self.applied = 0
                self.dragging = false
            case (.connected, .skippedField(let id, let count, let token)):
                guard id == self.grant else { return }
                guard self.active, self.hasPicture, self.desktopControl, self.inputMode == .full,
                      count == self.sent, count == self.applied + 1, !self.dragging
                else { channel.close(); return }
                #if DEBUG
                self.history.skipField(count)
                #endif
                self.applied = count
                self.touchRevision += 1
                self.resetClick()
                self.outsideTap = nil
                self.needsFocus = true
                self.pendingTap = token
            case (.connected, .applied(let id, let count, _)), (.connected, .ignoredOutside(let id, let count)):
                guard id == self.grant || id == self.requestedSwitch else { return }
                guard count == self.applied + 1, count <= self.sent else { channel.close(); return }
                self.applied = count
                self.pendingTap = nil
                if case .applied(_, _, true) = message { self.needsFocus = false }
                if case .ignoredOutside = message {
                    #if DEBUG
                    self.history.ignoreOutside(count)
                    #endif
                    self.outsideTap = count
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                        guard self?.grant == id, self?.outsideTap == count else { return }
                        self?.outsideTap = nil
                    }
                } else {
                    self.outsideTap = nil
                }
            case (.connected, .recheck(let stream, let grant, let handled)):
                guard self.active, self.approval == nil, self.desktopControl, self.hasPicture,
                      self.streamID == stream, self.grant == grant else { channel.close(); return }
                let idle = self.waitingSince == nil && !self.dragging && self.nextClick == .single && self.requestedSwitch == nil &&
                    self.sent == handled && self.applied == handled && self.idleSurface?(grant) == true
                #if DEBUG
                if idle, let label = self.label { self.history.recordRecheck(label, handled: handled) }
                #endif
                self.clearVideo(.switching)
                self.switching = idle
                channel.send(.clearedForRecheck(stream: stream, grant: grant, idle: idle))
            case (.connected, .switching):
                guard self.approval == nil || self.approval == .switching else { channel.close(); return }
                self.clearVideo(.switching)
                self.switching = true
            case (.connected, .stopped):
                self.clearVideo(.stopped)
            case (_, .denied) where invitation != nil && self.state != .connected:
                if self.trust == nil { self.restore() }
                else { self.forget() }
            case (_, .revoked):
                self.disconnect()
                #if DEBUG
                self.clearReport()
                #endif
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
            #if DEBUG
            clearReport()
            #endif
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
                    if let id = self.streamID {
                        channel.send(.displayed(id, inputVersion: InputVersion.desktop.rawValue,
                                                editKeys: true, recheck: true, fieldSkip: true))
                    }
                }
            }
            if self.lastResponse.duration(to: .now) > .seconds(5) { channel.close() }
            else { channel.send(.ping) }
        }
    }

    func selectClick(_ mode: ClickMode, for expected: UUID) {
        guard grant == expected, inputMode.edits, pendingTap == nil, !dragging,
              target == .textEdit || target == .display else { return }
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
        { [weak self, grant, touchRevision] action in
            guard let self, let grant, self.grant == grant, self.touchRevision == touchRevision else { return false }
            return self.send(action)
        }
    }

    @discardableResult
    func send(_ action: RemoteAction) -> Bool {
        guard active, state == .connected, hasPicture, let streamID, let grant, let peer,
              inputMode.permits(action, desktopEditing: desktopEditing), action.valid(dragging: dragging) else { return false }
        guard !needsFocus || !action.usesKeyboard else { return false }
        if pendingTap != nil {
            guard case .click = action, nextClick == .single, sent == applied else { return false }
        }
        guard sent - applied < (action.finishesDrag ? 9 : 8) else {
            switch action {
            case .move, .scroll:
                #if DEBUG
                history.note(.backpressure)
                #endif
                return false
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
        #if DEBUG
        history.action(outgoing, sequence: sent)
        #endif
        peer.send(.input(ControlPacket(stream: streamID, grant: grant, sequence: sent, sent: Date(),
                                       action: outgoing, afterSkip: pendingTap)))
        return true
    }

    func redeem(_ offer: OneUseOffer) {
        guard active, state == .connected, !switching, grant == nil, offer == oneUseOffer, let peer else { return }
        switch offer {
        case .view(let id):
            guard video == nil else { return }
            approval = .starting(id)
        case .control(_, let stream):
            guard oneUseViewing, target == .display, hasPicture, streamID == stream else { return }
            approval = .requestingControl(stream)
        }
        peer.send(.redeem(offer))
    }

    func requestControl(_ id: UUID) {
        guard active, state == .connected, hasPicture, !switching, grant == nil,
              controlAsk == .available(id), let peer else { return }
        controlAsk = .pending(id)
        peer.send(.askForControl(id))
    }

    func switchApp() {
        guard active, state == .connected, hasPicture, target == .display, alternate != nil,
              let streamID, let grant, let peer else { return }
        resetClick()
        // Stop sending now, but keep evidence until the host confirms
        // whether it switched, refused the last action or ended control.
        finishTouches?()
        requestedSwitch = grant
        self.grant = nil
        alternate = nil
        peer.send(.switchApp(stream: streamID, grant: grant, sent: Date()))
    }

    private func finishGrant(_ detail: ControlNotice) {
        #if DEBUG
        if grant != nil || requestedSwitch != nil {
            if grant != nil { finishTouches?() }
            history.finish(detail, origin: detail.reason == .switching ? .transition :
                detail.reason == .disconnected || detail.reason == .suspended ? .lifecycle : .peer, handled: applied)
        }
        #endif
        label = nil
        requestedSwitch = nil
        outsideTap = nil
        pendingTap = nil
        needsFocus = false
        desktopControl = false
        desktopEditing = false
        inputMode = .tap
        controlAsk = .unavailable
    }

    private func clearVideo(_ reason: ControlReason) {
        // A one-use refusal arrives as a matched loss followed by Stop.
        // Keep the explanation after flushing video, never an offer or grant.
        if reason == .stopped, approval == .viewing, let loss = controlLoss, !loss.normal, loss != .unknown {
            stoppedReason = loss
        } else {
            stoppedReason = nil
        }
        if reason != .switching { approval = nil }
        finishGrant(ControlNotice(label: label, reason: reason))
        #if DEBUG
        if video != nil || state == .connected {
            switch reason {
            case .stopped: history.note(.stopped)
            case .switching: history.note(.switching)
            case .suspended: history.note(.suspended)
            default: history.note(.disconnected)
            }
        }
        #endif
        controlLoss = nil
        resetClick()
        alternate = nil
        switching = false
        contentSize = .zero
        grant = nil
        dragging = false
        idleSurface = nil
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
        clearVideo(active ? .disconnected : .suspended)
        timeout?.cancel()
        timeout = nil
        let old = peer
        peer = nil
        old?.close()
    }
}
