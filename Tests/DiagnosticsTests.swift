import XCTest
@testable import RemotePair

final class DiagnosticsTests: XCTestCase {
    private enum Old: Codable, Equatable {
        case viewing(CaptureTarget, UUID)
        case control(UUID, UUID?, alternate: String? = nil)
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
                guard case .control(let actual, let authority, _, let notice, let mode, _) = try decoder.decode(Message.self, from: altered)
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
