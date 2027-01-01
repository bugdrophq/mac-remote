import XCTest
@testable import RemotePair

final class DiagnosticsTests: XCTestCase {
    #if DEBUG
    func testClickEvidenceBelongsToTheAttemptEvenWhenItIsRefused() {
        let stream = UUID(), sink = RecordingInput(), history = ControlHistory()
        let session = ControlSession(stream: stream, sink: sink)
        history.begin(.display, switching: false)
        func send(_ sequence: UInt64) -> Bool {
            let packet = ControlPacket(stream: stream, grant: session.id, sequence: sequence,
                                       sent: .now, action: .click(CGPoint(x: 0.12345, y: 0.34567)))
            let result = session.receive(packet, now: packet.sent)
            history.action(packet.action, sequence: sequence, handled: result, target: session.clickTarget)
            return result
        }
        sink.clickTarget = ClickTarget(app: .safari, region: .toolbar, element: .text)
        sink.clickTarget?.verifiedAddress(original: true)
        XCTAssertTrue(send(1))
        sink.clickTarget = ClickTarget(app: .safari, region: .web, element: .field, failed: .addressGroup)
        sink.rejectNext = .unsafeElement
        XCTAssertFalse(send(2))
        history.finish(ControlNotice(label: 1, reason: .target, trigger: 2), origin: .packet,
                       handled: session.sequence, check: session.rejection)
        XCTAssertTrue(history.report.contains("click#1 app=safari region=toolbar element=text address=verified"))
        XCTAssertTrue(history.report.contains("click#2 app=safari region=web element=field failed=addressGroup"))
        XCTAssertTrue(history.report.contains("trigger=2 actions=2 handled=1"))
        XCTAssertFalse(history.report.contains("12345"))
        XCTAssertFalse(send(3))
        XCTAssertNil(session.clickTarget)
        let next = ControlSession(stream: stream, sink: sink,
                                  selectedFrame: CGRect(x: 0.2, y: 0.2, width: 0.5, height: 0.5))
        let outside = ControlPacket(stream: stream, grant: next.id, sequence: 1, sent: .now, action: .click(.zero))
        XCTAssertTrue(next.receive(outside, now: outside.sent))
        XCTAssertTrue(next.ignoredOutside)
        XCTAssertNil(next.clickTarget)
        history.begin(.display, switching: false)
        history.finish(ControlNotice(label: 2, reason: .timeout), origin: .timer, handled: 0)
        XCTAssertFalse(history.report.components(separatedBy: "v1 2 ").last!.contains("element="))
    }
    #endif

    private enum Old: Codable, Equatable {
        case viewing(CaptureTarget, UUID)
        case displayed(UUID)
        case control(UUID, UUID?, alternate: String? = nil)
    }

    func testLegacyDisplayReadinessCannotOptIn() throws {
        let id = UUID(), encoder = JSONEncoder(), decoder = JSONDecoder()
        XCTAssertEqual(try decoder.decode(Message.self, from: encoder.encode(Old.displayed(id))), .displayed(id))
        XCTAssertEqual(try decoder.decode(Old.self, from: encoder.encode(Message.displayed(id, inputVersion: 1))),
                       .displayed(id))
        for version in [nil, -1, 0, 99] { XCTAssertEqual(InputVersion(peer: version), .strict) }
        XCTAssertEqual(InputVersion(peer: 1), .outsideTap)
    }

    func testEditKeysAreOptionalForBothDesktopPeers() throws {
        enum Previous: Codable, Equatable {
            case displayed(UUID, inputVersion: Int?)
            case control(UUID, UUID?, desktop: Bool?)
        }
        let stream = UUID(), grant = UUID()
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        let ready = Previous.displayed(stream, inputVersion: 2)
        let allowed = Previous.control(stream, grant, desktop: true)
        XCTAssertEqual(try decoder.decode(Message.self, from: encoder.encode(ready)),
                       .displayed(stream, inputVersion: 2))
        XCTAssertEqual(try decoder.decode(Message.self, from: encoder.encode(allowed)),
                       .control(stream, grant, desktop: true))
        let updated = Message.displayed(stream, inputVersion: InputVersion.desktop.rawValue, editKeys: true,
                                        recheck: true, fieldSkip: true)
        let ack = Message.control(stream, grant, mode: .full, desktop: true, editKeys: true)
        XCTAssertEqual(try decoder.decode(Previous.self, from: encoder.encode(updated)), ready)
        XCTAssertEqual(try decoder.decode(Previous.self, from: encoder.encode(ack)), allowed)
    }

    func testFieldReceiptCompatibilityAndSkippedCount() throws {
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        enum Previous: Codable, Equatable { case applied(UUID, UInt64) }
        let grant = UUID(), token = UUID()
        let legacy = Previous.applied(grant, 1)
        XCTAssertEqual(try decoder.decode(Message.self, from: encoder.encode(legacy)), .applied(grant, 1))
        XCTAssertEqual(try decoder.decode(Previous.self, from: encoder.encode(Message.applied(grant, 1, focused: true))), legacy)
        let skipped = Message.skippedField(grant, 1, token)
        XCTAssertEqual(try decoder.decode(Message.self, from: encoder.encode(skipped)), skipped)
        let history = ControlHistory()
        history.begin(.display, switching: false)
        for i in 1...3 { history.action(.click(.zero), sequence: UInt64(i)) }
        history.skipField(1)
        history.ignoreOutside(2)
        history.finish(ControlNotice(label: 1, reason: .stopped), origin: .peer, handled: 3)
        XCTAssertTrue(history.report.contains("actions=3 handled=1 ignored=1 fields=1 keyboard=0"))
        XCTAssertTrue(history.report.contains("skippedField#1"))
        XCTAssertFalse(history.report.contains(token.uuidString))
    }

    func testNoticeDoesNotDecideControl() throws {
        let stream = UUID(), grant = UUID()
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        let viewing = Old.viewing(.display, stream)
        XCTAssertEqual(try decoder.decode(Message.self, from: encoder.encode(viewing)), .viewing(.display, stream))
        let current = Message.viewing(.display, stream, requestID: UUID())
        XCTAssertEqual(try decoder.decode(Old.self, from: encoder.encode(current)), viewing)
        for id in [grant, nil] {
            let old = Old.control(stream, id, alternate: "TextEdit")
            let legacy = try decoder.decode(Message.self, from: encoder.encode(old))
            XCTAssertEqual(legacy, .control(stream, id, alternate: "TextEdit"))
            let detail = ControlNotice(label: .max, reason: .unsupported, trigger: .max)
            let data = try encoder.encode(Message.control(stream, id, alternate: "TextEdit", notice: detail, mode: .editing, requestID: UUID()))
            XCTAssertLessThanOrEqual(data.count, 1024)
            XCTAssertEqual(try decoder.decode(Old.self, from: data), old)
            for value: Any in [false, ["label": "invalid"], ["label": 1, "reason": "future"], []] {
                var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: [String: Any]])
                fields["control"]?["notice"] = value
                fields["control"]?["mode"] = "future"
                let altered = try JSONSerialization.data(withJSONObject: fields)
                guard case .control(let actual, let authority, _, let notice, let mode, _, _, _, _) = try decoder.decode(Message.self, from: altered)
                else { return XCTFail() }
                XCTAssertEqual(mode, .tap)
                XCTAssertEqual(actual, stream)
                XCTAssertEqual(authority, id)
                XCTAssertEqual(notice?.matched(to: 1, sent: 1).reason, .unknown)
            }
        }
        let stale = ControlNotice(label: 1, reason: .takeover, trigger: 1)
        XCTAssertEqual(stale.matched(to: 2, sent: 1).reason, .unknown)
        XCTAssertEqual(stale.matched(to: 1, sent: 0).reason, .unknown)
    }

    #if DEBUG
    func testIdleCaptureReportsOnlyValidatedFramesOnMac() {
        let mac = ControlHistory(), phone = ControlHistory(), timing = PointerTiming()
        let notice = ControlNotice(label: 7, reason: .captureFailed)
        for history in [mac, phone] { history.begin(.display, switching: false) }
        for _ in 0..<3 { timing.sample(); timing.encode() }
        timing.validatedFrame()
        mac.captureMiss(.afterEncode, .siblingCannotComplete)
        mac.finish(notice, origin: .lifecycle, handled: 0, pointerTiming: timing)
        phone.finish(notice, origin: .peer, handled: 0)
        XCTAssertTrue(mac.report.contains("complete=3 encodeStarts=3 validated=1"))
        XCTAssertTrue(mac.report.contains("capture=afterEncode window=siblingCannotComplete"))
        XCTAssertFalse(phone.report.contains("sibling") || phone.report.contains("validated="))
        for _ in 0..<10005 { timing.validatedFrame() }
        XCTAssertTrue(timing.captureSummary.contains("validated=9999"))
        let fresh = PointerTiming()
        XCTAssertEqual(fresh.captureSummary, "complete=0 encodeStarts=0 validated=0")
        mac.begin(.display, switching: false)
        mac.action(.text("sample"), sequence: 1)
        mac.finish(ControlNotice(label: 8, reason: .disconnected), origin: .lifecycle, handled: 1, pointerTiming: fresh)
        XCTAssertFalse(mac.report.contains("validated=0"))
    }

    @MainActor
    func testFreshDestinationFirstClickTimingAndRefusalAreIndependentOfScrolling() {
        let point = CGPoint(x: 0.41732, y: 0.63821)
        let frame = CGRect(x: 0.2, y: 0.2, width: 0.6, height: 0.6)
        for late in [true, false] {
            let sink = RecordingInput(), stream = UUID()
            let session = ControlSession(stream: stream, sink: sink, selectedFrame: frame)
            let packet = ControlPacket(stream: stream, grant: session.id, sequence: 1, sent: Date(), action: .click(point))
            let history = ControlHistory(), timing = PointerTiming()
            history.begin(.display, switching: true)
            timing.start()
            timing.checked(.milliseconds(68))
            let age = late ? 1.2 : 0.05
            let accepted = session.receive(packet, now: packet.sent.addingTimeInterval(age))
            timing.click(age: age, received: ContinuousClock.now.advanced(by: late ? .seconds(2) : .zero),
                         bodyDelay: late ? .milliseconds(580) : .milliseconds(10))
            XCTAssertEqual(accepted, !late)
            XCTAssertEqual(session.rejection, late ? .late : nil)
            history.action(packet.action, sequence: 1, age: age, handled: accepted)
            history.finish(ControlNotice(label: 7, reason: late ? .timeout : .stopped, trigger: late ? 1 : nil),
                           origin: .packet, handled: session.sequence, check: session.rejection, pointerTiming: timing)
            let report = history.report
            XCTAssertTrue(report.contains(late ? "peakClickAge=1s+" : "peakClickAge=<100ms"))
            XCTAssertFalse(report.contains("peakScrollAge") || report.contains("41732") || report.contains("63821"))
            XCTAssertTrue(report.contains("peakCaptureCheck=<100ms"))
            XCTAssertTrue(report.contains(late ? "peakClickBody=<1000ms peakQueueDelay=1s+" : "peakClickBody=<50ms"))
            if late {
                XCTAssertTrue(report.contains("check=late trigger=1 actions=1 handled=0"))
                XCTAssertFalse(session.receive(packet, now: packet.sent))
            }
            XCTAssertEqual(sink.actions, late ? [] : [packet.action])
        }
    }

    @MainActor
    func testReadingDelayIsBoundedAndFrozenPerGrant() {
        let history = ControlHistory()
        let timing = PointerTiming()
        timing.start()
        XCTAssertNil(timing.summary)
        for _ in 0..<10001 { timing.sample() }
        timing.encode()
        timing.checked(.milliseconds(128))
        timing.checked(.milliseconds(49))
        timing.scroll(age: 1.2, received: ContinuousClock.now.advanced(by: .seconds(2)))
        timing.scroll(age: 0.1, received: .now)
        history.begin(.display, switching: false)
        history.finish(ControlNotice(label: 1, reason: .timeout), origin: .packet, handled: 0,
                       check: .late, pointerTiming: timing)
        let first = history.report
        XCTAssertTrue(first.contains("peakScrollAge=1s+ peakQueueDelay=1s+ peakCaptureCheck=<250ms complete=9999 encodeStarts=1"))
        timing.checked(.seconds(3))
        XCTAssertEqual(first, history.report)
        history.begin(.display, switching: false)
        history.finish(ControlNotice(label: 2, reason: .stopped), origin: .operatorAction, handled: 0)
        XCTAssertFalse(history.normal?.contains("peak") ?? true)
    }

    func testDropTimingIsBandedAndCannotDescribeAnotherRefusal() {
        let timing = PointerTiming()
        timing.drop = .init(videoLimited: true, received: .milliseconds(85),
                            eligible: .milliseconds(28), finished: .zero)
        XCTAssertTrue(timing.summary?.hasPrefix("dropLimit=video remainingAtReceipt=<100ms " +
                      "afterEligibility=<50ms afterDeliveryCheck=expired ") == true)
        let stream = UUID(), sink = RecordingInput()
        let session = ControlSession(stream: stream, sink: sink)
        func send(_ action: RemoteAction, _ sequence: UInt64) -> Bool {
            let packet = ControlPacket(stream: stream, grant: session.id, sequence: sequence,
                                       sent: .now, action: action)
            return session.receive(packet, now: packet.sent)
        }
        XCTAssertTrue(send(.begin(.zero), 1))
        XCTAssertTrue(send(.drop(.zero), 2))
        timing.drop = session.dropBudget
        XCTAssertTrue(timing.summary?.hasPrefix("dropLimit=input ") == true)
        XCTAssertFalse(send(.move(.zero), 3))
        timing.drop = session.dropBudget
        XCTAssertNil(timing.summary)
        let history = ControlHistory()
        history.begin(.display, switching: false)
        history.finish(ControlNotice(label: 1, reason: .unknown), origin: .packet,
                       handled: session.sequence, check: session.rejection, pointerTiming: timing)
        XCTAssertFalse(history.report.contains("dropLimit"))
    }

    func testPrivateValuesAndKeyboardCadenceNeverEnterReport() {
        let history = ControlHistory()
        history.begin(.textEdit, switching: false)
        let privateText = "DO_NOT_KEEP_41593"
        history.action(.text(privateText), sequence: 1)
        history.action(.key(.selectAll), sequence: 2)
        history.action(.delete, sequence: 3)
        history.action(.click(CGPoint(x: 0.913577, y: 0.512823)), sequence: 4)
        history.finish(ControlNotice(label: 1, reason: .disabled), origin: .peer, handled: 4)
        let report = history.report
        XCTAssertTrue(report.contains("keyboard=3"))
        XCTAssertTrue(report.contains("click#4"))
        for seed in [privateText, "selectAll", "delete", "913577", "512823", "#1", "#2", "#3"] {
            XCTAssertFalse(report.contains(seed))
        }
        XCTAssertEqual(report.split(separator: "\n").count, 3)
    }

    func testPartialDoubleClickRetainsAttemptWithoutCreditingSuccess() {
        let stream = UUID()
        let sink = RecordingInput()
        let session = ControlSession(stream: stream, sink: sink)
        let packet = ControlPacket(stream: stream, grant: session.id, sequence: 1, sent: .now,
                                   action: .modifiedClick(.zero, .double))
        sink.delivery = .posted
        sink.rejectNext = .appLookup
        let handled = session.receive(packet)
        XCTAssertFalse(handled)
        let history = ControlHistory()
        history.begin(.display, switching: false)
        history.action(packet.action, sequence: 1, delivery: session.delivery, handled: handled)
        history.finish(ControlNotice(label: 1, reason: .target), origin: .packet, handled: session.sequence)
        XCTAssertTrue(history.report.contains("attempted=posted"))
        XCTAssertTrue(history.report.contains("handled=0"))
        XCTAssertFalse(session.receive(packet))
        XCTAssertNil(session.delivery)
    }

    func testBoundedMotionAndLifecycleDoNotReplaceIncidents() {
        let history = ControlHistory()
        for label: UInt64 in 1...3 {
            history.begin(.calculator, switching: false)
            for _ in 1...300 { history.note(.drawerOpen) }
            for sequence: UInt64 in 1...400 { history.action(.move(.zero), sequence: sequence) }
            history.finish(ControlNotice(label: label, reason: .target), origin: .timer, handled: 400)
        }
        let incidents = history.incidents
        XCTAssertEqual(incidents.count, 2)
        XCTAssertTrue(incidents.first?.contains("v1 2 timer") == true)
        XCTAssertTrue(incidents.last?.contains("eventsDropped=46") == true)
        XCTAssertTrue(incidents.last?.contains("move#1-400") == true)
        for reason: ControlReason in [.disabled, .switching, .stopped, .suspended, .disconnected] {
            history.begin(.display, switching: false)
            history.finish(ControlNotice(label: 4, reason: reason), origin: .lifecycle, handled: 0)
        }
        XCTAssertEqual(history.incidents, incidents)
        XCTAssertTrue(history.report.contains("disconnected"))
        XCTAssertFalse(ControlHistory().hasReport)
    }
    #endif
}
