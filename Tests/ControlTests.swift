import AppKit
import Carbon.HIToolbox
import XCTest
@testable import RemotePair

final class RecordingInput: InputSink {
    #if DEBUG
    var clickTarget: ClickTarget?
    #endif
    var inventory: WindowInventory?
    var inputMode = InputMode.full
    var interrupted = false
    var movedWindow: DesktopInput.Foreground?
    var available = true
    var failure: InputFailure?
    var delivery: Delivery?
    var rejectNext: InputFailure?
    var interruptDuringAction = false
    var actions: [RemoteAction] = []
    var releases = 0
    func perform(_ action: RemoteAction, before deadline: ContinuousClock.Instant) -> Bool {
        // An injected refusal can arrive after the deadline. Only delivery needs a fresh budget.
        if let rejectNext {
            if interruptDuringAction { interrupted = true }
            failure = rejectNext
            self.rejectNext = nil
            return false
        }
        guard ContinuousClock.now < deadline else { return false }
        actions.append(action)
        if action.finishesDrag { releaseDrag() }
        return true
    }
    func releaseDrag() { releases += 1 }
}

final class ControlTests: XCTestCase {
    func testColdLaunchRequiresAnInstalledOrdinaryDockAppAndMatchingActivation() throws {
        let ordinary = ["CFBundlePackageType": "APPL"] as [String: Any]
        XCTAssertTrue(DesktopInput.DockLaunch.ordinaryApplication(ordinary))
        XCTAssertFalse(DesktopInput.DockLaunch.ordinaryApplication([:]))
        for key in ["LSUIElement", "LSBackgroundOnly"] {
            for value: Any in [true, "1", "unknown"] as [Any] {
                var info = ordinary
                info[key] = value
                XCTAssertFalse(DesktopInput.DockLaunch.ordinaryApplication(info))
            }
        }
        for path in ["/tmp/Calculator.app", "/Applications/../Calculator.app",
                     "/System/Applications/System Settings.app", "/Applications/Unknown.txt"] {
            XCTAssertNil(DesktopInput.DockLaunch(URL(fileURLWithPath: path)))
        }
        let url = URL(fileURLWithPath: "/System/Applications/Calculator.app")
        let launch = try XCTUnwrap(DesktopInput.DockLaunch(url))
        XCTAssertFalse(launch.observe(.current))
        XCTAssertNil(launch.activated)
        XCTAssertFalse(launch.awaitingFirstWindow)
        XCTAssertFalse(launch.matches(.init(name: "Calculator", owner: getpid(), window: 3,
                                               frame: .zero, element: AXUIElementCreateApplication(getpid()))))
    }

    func testDesktopDeniesHostAmbiguityAndProtectedPrompts() {
        let origin = getpid() + 1, reader = origin + 1
        func permits(_ bundle: String, _ pid: pid_t, _ count: Int = 1) -> Bool {
            DesktopInput.permitsDockTarget(bundle, owner: pid, from: origin, matches: count)
        }
        XCTAssertTrue(permits("com.apple.Safari", reader))
        XCTAssertFalse(permits("com.apple.Safari", reader, 2))
        XCTAssertFalse(permits("com.apple.Safari", origin))
        XCTAssertFalse(permits("MacRemote", getpid()))
        for app in ["com.apple.SecurityAgent", "com.apple.TCCUIService", "com.apple.CoreServicesUIAgent",
                    "com.apple.coreservices.uiagent", "com.apple.UserNotificationCenter"] {
            XCTAssertTrue(DesktopInput.protectedSurface(app))
            XCTAssertFalse(permits(app, reader))
        }
        for app in ["com.apple.systempreferences", "com.apple.Passwords", "com.apple.loginwindow"] {
            XCTAssertFalse(permits(app, reader))
        }
    }

    func testWebFieldMustMatchAcrossBothObservations() throws {
        let nodes = (1...4).map { AXUIElementCreateApplication(pid_t($0)) }
        func sample(_ hit: Int = 0, web: Int? = 1, focus: Int? = 2, x: Int = 0, role: String? = kAXTextFieldRole,
                    status: AXError = .noValue, subrole: CFTypeRef? = nil) -> DesktopInput.WebField? {
            DesktopInput.WebField(hit: nodes[hit], web: web.map { nodes[$0] }, focus: focus.map { nodes[$0] },
                                  frame: CGRect(x: x, y: 0, width: 100, height: 100), point: CGPoint(x: 50, y: 50),
                                  role: role, status: status, subrole: subrole)
        }
        let first = try XCTUnwrap(sample())
        XCTAssertEqual(first, sample(status: .attributeUnsupported))
        for changed in [sample(3), sample(web: 3), sample(focus: 3), sample(x: 1)] {
            XCTAssertNotEqual(first, changed)
        }
        for unknown in [sample(web: nil), sample(focus: nil), sample(focus: 0), sample(x: 51), sample(role: nil),
                        sample(role: kAXComboBoxRole), sample(status: .cannotComplete), sample(status: .success),
                        sample(status: .success, subrole: kAXSecureTextFieldSubrole as CFString),
                        sample(subrole: kAXSecureTextFieldSubrole as CFString)] {
            XCTAssertNil(unknown)
        }
    }

    func testSkippedFieldProtectsTheNextCommand() throws {
        let stream = UUID(), tap = RemoteAction.click(CGPoint(x: 0.5, y: 0.4))
        let frame = CGRect(x: 0.2, y: 0.2, width: 0.6, height: 0.6)
        func packet(_ session: ControlSession, _ action: RemoteAction, _ token: UUID? = nil) -> ControlPacket {
            ControlPacket(stream: stream, grant: session.id, sequence: session.sequence + 1,
                          sent: .now, action: action, afterSkip: token)
        }
        for attempt in [tap, .click(.zero), .begin(.zero), .scroll(.zero, 10), .delete, .text("a"), .key(.paste),
                        .modifiedClick(.zero, .secondary)] {
            let sink = RecordingInput(), c = ControlSession(stream: stream, sink: sink, selectedFrame: frame, fieldSkip: true)
            sink.rejectNext = .webField
            XCTAssertTrue(c.receive(packet(c, tap)))
            let token = try XCTUnwrap(c.pendingTap)
            XCTAssertFalse(c.canPause)
            XCTAssertFalse(c.receive(packet(c, attempt, attempt.clickMode == .single ? nil : token)))
            XCTAssertFalse(c.active)
            XCTAssertTrue(sink.actions.isEmpty)
        }
        let sink = RecordingInput(), c = ControlSession(stream: stream, sink: sink, selectedFrame: frame, fieldSkip: true)
        sink.rejectNext = .webField
        XCTAssertTrue(c.receive(packet(c, tap)))
        let first = try XCTUnwrap(c.pendingTap)
        sink.rejectNext = .webField
        XCTAssertTrue(c.receive(packet(c, tap, first)))
        XCTAssertNotEqual(first, try XCTUnwrap(c.pendingTap))
        XCTAssertFalse(c.receive(packet(c, tap, first)))
        XCTAssertTrue(sink.actions.isEmpty)
    }

    func testSkipNeedsAgreementAndNoDelivery() {
        let stream = UUID()
        for scenario in ["legacy", "wrong", "expired", "takeover", "unsolicited", "partial", "unsafe", "outside", "button", "modified"] {
            let sink = RecordingInput()
            let frame = CGRect(x: 0.1, y: 0.1, width: 0.7, height: 0.7)
            let c = ControlSession(stream: stream, sink: sink, selectedFrame: scenario == "outside" ? nil : frame,
                                   fieldSkip: scenario != "legacy")
            sink.rejectNext = scenario == "unsafe" ? .unsafeElement : .webField
            if scenario == "partial" { sink.delivery = .posted }
            if scenario == "takeover" { sink.interruptDuringAction = true }
            if scenario == "button" { sink.inputMode = .tap }
            let point = CGPoint(x: 0.5, y: 0.5)
            let p = ControlPacket(stream: stream, grant: scenario == "wrong" ? UUID() : c.id, sequence: 1, sent: .now,
                                  action: scenario == "modified" ? .modifiedClick(point, .double) : .click(point),
                                  afterSkip: scenario == "unsolicited" ? UUID() : nil)
            XCTAssertFalse(c.receive(p, videoDeadline: scenario == "expired" ? .now : nil), scenario)
            if scenario == "expired" { XCTAssertEqual(c.rejection, .deadline) }
            if scenario == "takeover" { XCTAssertEqual(c.rejection, .takeover) }
            XCTAssertFalse(c.active)
            XCTAssertNil(c.pendingTap)
            XCTAssertEqual(c.sequence, 0)
            XCTAssertTrue(sink.actions.isEmpty)
        }
    }

    func testSkipLocksKeysUntilVerifiedFocus() throws {
        let stream = UUID(), tap = RemoteAction.click(CGPoint(x: 0.4, y: 0.5))
        for delivery in [Delivery.press, .posted, .focus, nil] {
            let sink = RecordingInput()
            let c = ControlSession(stream: stream, sink: sink, selectedFrame: CGRect(x: 0.1, y: 0.1, width: 0.7, height: 0.7),
                                   fieldSkip: true)
            sink.rejectNext = .webField
            XCTAssertTrue(c.receive(.init(stream: stream, grant: c.id, sequence: 1, sent: .now, action: tap)))
            let token = try XCTUnwrap(c.pendingTap)
            sink.delivery = delivery
            XCTAssertTrue(c.receive(.init(stream: stream, grant: c.id, sequence: 2, sent: .now,
                                          action: delivery == nil ? .click(.zero) : tap, afterSkip: token)))
            XCTAssertNil(c.pendingTap)
            XCTAssertEqual(c.canPause, delivery == .focus)
            XCTAssertEqual(c.receive(.init(stream: stream, grant: c.id, sequence: 3, sent: .now, action: .text("a"))),
                           delivery == .focus)
            XCTAssertEqual(sink.actions.contains(.text("a")), delivery == .focus)
        }
    }

    func testTapOnlyGrantRejectsOtherActionsAtTheHost() {
        for action: RemoteAction in [.scroll(.zero, 5), .begin(.zero), .text("a"), .modifiedClick(.zero, .double)] {
            let sink = RecordingInput()
            sink.inputMode = .tap
            let stream = UUID()
            let control = ControlSession(stream: stream, sink: sink)
            XCTAssertFalse(control.receive(ControlPacket(stream: stream, grant: control.id, sequence: 1,
                                                          sent: .now, action: action)))
            XCTAssertEqual(control.rejection, .unsupported)
            XCTAssertTrue(sink.actions.isEmpty)
        }
    }

    func testGrantModesLimitTheSurfaceWithoutGrantingAuthority() {
        for mode: InputMode in [.tap, .reading, .editing, .full] {
            XCTAssertTrue(mode.permits(.click(.zero)))
            XCTAssertEqual(mode.permits(.scroll(.zero, 1)), mode == .reading || mode == .full)
            for action: RemoteAction in [.begin(.zero), .move(.zero), .end, .drop(.zero), .delete,
                                         .key(.enter), .text("sample"), .modifiedClick(.zero, .secondary)] {
                XCTAssertEqual(mode.permits(action), mode == .editing || mode == .full)
            }
        }
    }

    func testToolbarPressRequiresTheSameEnabledButtonAndNativeAncestry() throws {
        let button = AXUIElementCreateApplication(12345), other = AXUIElementCreateApplication(12346)
        let bar = AXUIElementCreateApplication(12347)
        func candidate(_ hit: AXUIElement, parent: AXUIElement? = nil, frameX: CGFloat = 568,
                       enabled: Bool? = true, press: Bool = true, identifier: String = "BackButton",
                       web: Bool = false) -> DesktopInput.ToolbarButton? {
            DesktopInput.ToolbarButton(hit: hit, path: web ? [] : [parent ?? other, bar],
                identifier: identifier, enabled: enabled, actions: press ? [kAXPressAction] : [],
                frame: CGRect(x: frameX, y: 53, width: 36, height: 32), point: CGPoint(x: 585, y: 69))
        }
        let initial = try XCTUnwrap(candidate(button))
        XCTAssertEqual(initial, candidate(button))
        XCTAssertNotEqual(initial, candidate(other))
        XCTAssertNotEqual(initial, candidate(button, parent: bar))
        XCTAssertNotEqual(initial, candidate(button, frameX: 569))
        XCTAssertNotEqual(initial, candidate(button, identifier: "ForwardButton"))
        XCTAssertNil(candidate(button, enabled: false))
        XCTAssertNil(candidate(button, enabled: nil))
        XCTAssertNil(candidate(button, press: false))
        XCTAssertNil(candidate(button, identifier: ""))
        XCTAssertNil(candidate(button, web: true))
        XCTAssertNil(candidate(button, frameX: 605))
    }

    func testToolbarReplyBudgetExpiresAndStaysBounded() {
        let timeout = DesktopInput.ToolbarButton.replyTimeout(remaining:)
        XCTAssertNil(timeout(.milliseconds(-1)))
        XCTAssertNil(timeout(.microseconds(999)))
        XCTAssertEqual(timeout(.milliseconds(1)), 0.001)
        XCTAssertEqual(timeout(.microseconds(145_999)), 0.145)
        XCTAssertEqual(timeout(.seconds(1)), 0.3)
    }

    func testToolbarContainersCannotFallbackToAPositionalClick() {
        XCTAssertTrue(DesktopInput.ambiguousToolbarContainer(kAXToolbarRole, inToolbar: false))
        for role in [kAXGroupRole, kAXRadioGroupRole, "AXSegmentedControl"] {
            XCTAssertTrue(DesktopInput.ambiguousToolbarContainer(role, inToolbar: true))
            XCTAssertTrue(DesktopInput.ambiguousToolbarContainer(role, inToolbar: nil))
            XCTAssertFalse(DesktopInput.ambiguousToolbarContainer(role, inToolbar: false))
        }
        for role in [kAXButtonRole, kAXStaticTextRole, kAXTextFieldRole, "AXLink"] {
            XCTAssertFalse(DesktopInput.ambiguousToolbarContainer(role, inToolbar: true))
        }
    }

    #if DEBUG
    func testRecheckedFieldCannotRelabelOriginalHit() {
        var target = ClickTarget(app: .safari, region: .toolbar, element: DesktopInput.clickElement(kAXStaticTextRole))
        target.verifiedAddress(original: false)
        XCTAssertEqual(target.summary, " app=safari region=toolbar element=text")
        target.region = .web
        target.verifiedAddress(original: true)
        XCTAssertFalse(target.address)
        XCTAssertEqual(DesktopInput.clickElement("private"), .other)
        let hit = AXUIElementCreateApplication(12345)
        var errors = [ElementCheck]()
        target.region = .toolbar
        XCTAssertNil(DesktopInput.fieldRoute(role: kAXStaticTextRole, inToolbar: nil, hit: hit,
                                              focused: hit, miss: { errors.append($0) }))
        XCTAssertNil(DesktopInput.fieldRoute(role: kAXStaticTextRole, inToolbar: true, hit: hit,
                                              focused: nil, miss: { errors.append($0) }))
        XCTAssertEqual(errors, [.fieldRegion, .fieldFocus])
    }
    #endif

    func testToolbarFieldAndItsPresentationLabelCanRequestFocus() {
        let hit = AXUIElementCreateApplication(12345), other = AXUIElementCreateApplication(12346)
        for role in [kAXStaticTextRole, kAXTextFieldRole] {
            XCTAssertEqual(DesktopInput.fieldRoute(role: role, inToolbar: true, hit: hit, focused: other), .focus)
            XCTAssertEqual(DesktopInput.fieldRoute(role: role, inToolbar: false, hit: hit, focused: other), .posted)
            XCTAssertNil(DesktopInput.fieldRoute(role: role, inToolbar: nil, hit: hit, focused: other))
            XCTAssertNil(DesktopInput.fieldRoute(role: role, inToolbar: true, hit: hit, focused: nil))
            XCTAssertNil(DesktopInput.fieldRoute(role: role, inToolbar: true, hit: hit, focused: kCFBooleanTrue))
        }
        for role in [kAXTextFieldRole, kAXTextAreaRole, kAXButtonRole, kAXGroupRole] {
            XCTAssertEqual(DesktopInput.fieldRoute(role: role, inToolbar: true, hit: hit, focused: hit), .posted)
        }
        XCTAssertTrue(DesktopInput.matchesPresentation(kAXStaticTextRole, hit: hit, field: other))
        XCTAssertTrue(DesktopInput.matchesPresentation(kAXTextFieldRole, hit: hit, field: hit))
        XCTAssertFalse(DesktopInput.matchesPresentation(kAXTextFieldRole, hit: hit, field: other))
        XCTAssertFalse(DesktopInput.matchesPresentation(kAXButtonRole, hit: hit, field: other))
        XCTAssertFalse(DesktopInput.matchesPresentation(nil, hit: hit, field: hit))
    }

    func testNativeAddressRequiresKnownIdentifierAndExplicitSubroleResult() {
        let address = DesktopInput.addressID
        XCTAssertTrue(DesktopInput.addressType(identifier: address, status: .attributeUnsupported, subrole: nil))
        XCTAssertTrue(DesktopInput.addressType(identifier: address, status: .noValue, subrole: nil))
        XCTAssertFalse(DesktopInput.addressType(identifier: nil, status: .noValue, subrole: nil))
        XCTAssertFalse(DesktopInput.addressType(identifier: "other", status: .noValue, subrole: nil))
        XCTAssertFalse(DesktopInput.addressType(identifier: address, status: .cannotComplete, subrole: nil))
        XCTAssertFalse(DesktopInput.addressType(identifier: address, status: .success, subrole: nil))
        XCTAssertFalse(DesktopInput.addressType(identifier: address, status: .success, subrole: kAXSecureTextFieldSubrole))
    }

    func testToolbarLabelRequiresOneUnambiguousCover() {
        let point = CGPoint(x: 960, y: 69)
        let field = CGRect(x: 710, y: 51, width: 510, height: 36)
        let accessory = field.offsetBy(dx: 520, dy: 0)
        XCTAssertEqual(DesktopInput.uniqueCover([accessory, field], at: point), 1)
        XCTAssertNil(DesktopInput.uniqueCover([field, field], at: point))
        XCTAssertNil(DesktopInput.uniqueCover([nil, field], at: point))
        XCTAssertNil(DesktopInput.uniqueCover([accessory], at: point))
    }

    func testFieldIdentityRejectsUnavailableOrChangedHitAndFocus() {
        // Opaque handles only. Do not query any live application.
        let field = AXUIElementCreateApplication(12345)
        XCTAssertTrue(DesktopInput.sameField(field, field))
        XCTAssertFalse(DesktopInput.sameField(field, nil))
        XCTAssertFalse(DesktopInput.sameField(field, kCFBooleanTrue))
        XCTAssertFalse(DesktopInput.sameField(field, AXUIElementCreateApplication(12346)))
    }

    func testNamedWindowGrantCannotWriteASelection() {
        XCTAssertFalse(DesktopInput.permitsTextDrag(entireDesktop: false, role: kAXTextAreaRole))
        XCTAssertFalse(DesktopInput.permitsTextDrag(entireDesktop: true, role: kAXTextFieldRole))
        XCTAssertFalse(DesktopInput.permitsTextDrag(entireDesktop: true, role: nil))
        XCTAssertTrue(DesktopInput.permitsTextDrag(entireDesktop: true, role: kAXTextAreaRole))
    }

    func testTextDragSelectsOnlyInteriorSpanInEitherDirection() throws {
        func hit(_ index: Int, _ offset: CGFloat, length: Int = 1, count: Int = 19,
                 selected: NSRange = NSRange(location: 0, length: 0)) -> TextBoundary? {
            TextBoundary(point: CGPoint(x: 240 + offset, y: 118), glyph: NSRange(location: index, length: length),
                         bounds: CGRect(x: 240, y: 100, width: 20, height: 36), count: count, selected: selected)
        }
        let start = try XCTUnwrap(hit(4, 2)), end = try XCTUnwrap(hit(13, 18))
        let expected = NSRange(location: 4, length: 10)
        XCTAssertEqual(start.selection(to: end, rechecked: start), expected)
        XCTAssertEqual(end.selection(to: start, rechecked: end), expected)
        XCTAssertEqual(hit(2, 19, length: 2)?.index, 4)
        XCTAssertNil(hit(1, 22))
        XCTAssertNil(hit(19, 5))
        XCTAssertNil(hit(1, 9, length: Int.max))
        XCTAssertNil(hit(1, 9, length: 0))
        XCTAssertNil(hit(0, 2, count: 0))
        XCTAssertNil(hit(4, 2, selected: NSRange(location: Int.max, length: 1)))
        XCTAssertFalse(try XCTUnwrap(hit(4, 2, selected: expected)).canStart)
        XCTAssertNil(start.selection(to: end, rechecked: hit(5, 2)))
        XCTAssertNil(start.selection(to: end, rechecked: nil))
        XCTAssertNil(start.selection(to: try XCTUnwrap(hit(13, 18, selected: expected)), rechecked: start))
        XCTAssertNil(start.selection(to: try XCTUnwrap(hit(13, 18, count: 20)), rechecked: start))
    }

    func testSelectAllRequiresSameFocusedFinderListAndDesktopControl() {
        let list = AXUIElementCreateApplication(4), other = AXUIElementCreateApplication(5)
        func allowed(_ action: RemoteAction = .key(.selectAll), desktop: Bool = true, finder: Bool = true,
                     role: String? = kAXOutlineRole, id: String? = "ListView", focus: AXUIElement? = nil) -> Bool {
            DesktopInput.permitsListKey(action, desktop: desktop, finder: finder, role: role, id: id,
                                        original: list, focused: focus ?? list)
        }
        XCTAssertTrue(allowed())
        for key in EditorKey.allCases where key != .selectAll { XCTAssertFalse(allowed(.key(key))) }
        XCTAssertFalse(allowed(.text("a")))
        XCTAssertFalse(allowed(.delete))
        XCTAssertFalse(allowed(desktop: false))
        XCTAssertFalse(allowed(finder: false))
        XCTAssertFalse(allowed(role: nil))
        XCTAssertFalse(allowed(role: kAXTextFieldRole))
        XCTAssertFalse(allowed(id: nil))
        XCTAssertFalse(allowed(id: "Sidebar"))
        XCTAssertFalse(allowed(focus: other))
    }

    func testListSelectionAndDisclosureRequireStableRowsAndExactReadback() throws {
        let list = AXUIElementCreateApplication(4), a = AXUIElementCreateApplication(5)
        let b = AXUIElementCreateApplication(6)
        func hit(id: String? = "ListView", row: AXUIElement? = nil, x: CGFloat = 5,
                 selection: [AXUIElement]? = [], disclosure: Bool = false, open: Bool? = nil) -> DesktopInput.ListHit? {
            DesktopInput.ListHit(row: row ?? a, outline: list, id: id, frame: CGRect(x: x, y: 0, width: 90, height: 20),
                                 point: CGPoint(x: 25, y: 8), selected: selection, disclosure: disclosure, expanded: open)
        }
        let target = try XCTUnwrap(hit())
        XCTAssertNil(hit(id: "Sidebar"))
        XCTAssertNil(hit(id: nil))
        XCTAssertNil(hit(x: 26))
        XCTAssertNil(hit(selection: nil))
        XCTAssertNil(hit(disclosure: true))
        XCTAssertNotEqual(target, hit(row: b))
        XCTAssertNotEqual(target, hit(x: 6))
        XCTAssertNotEqual(target, hit(selection: [b]))
        XCTAssertTrue(target.confirmed(selected: [a], expanded: nil))
        for wrong in [nil, [], [b], [a, b]] as [[AXUIElement]?] {
            XCTAssertFalse(target.confirmed(selected: wrong, expanded: nil))
        }
        for open in [false, true] {
            let triangle = try XCTUnwrap(hit(selection: [b], disclosure: true, open: open))
            XCTAssertTrue(triangle.confirmed(selected: [b], expanded: !open))
            XCTAssertFalse(triangle.confirmed(selected: [b], expanded: open))
            XCTAssertFalse(triangle.confirmed(selected: [b], expanded: nil))
            XCTAssertFalse(triangle.confirmed(selected: [a], expanded: !open))
        }
    }

    func testClickCarriesWindowRelativePositionAndCount() throws {
        let frame = CGRect(x: 213, y: 77, width: 610, height: 860)
        let point = CGPoint(x: 332, y: 292)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp] {
            let cg = try XCTUnwrap(DesktopInput.clickEvent(type, window: 12345, frame: frame, point: point, count: 2))
            let event = try XCTUnwrap(NSEvent(cgEvent: cg))
            XCTAssertEqual(event.type, type)
            XCTAssertEqual(event.windowNumber, 12345)
            XCTAssertEqual(event.locationInWindow, CGPoint(x: 119, y: 645))
            XCTAssertEqual(event.clickCount, 2)
        }
        XCTAssertNil(DesktopInput.clickEvent(.leftMouseDown, window: 0, frame: frame, point: point, count: 1))
        XCTAssertNil(DesktopInput.clickEvent(.leftMouseDown, window: 12, frame: frame, point: .zero, count: 1))
    }

    func testDesktopEditKeysRequireDesktopPermissionAndTheExpectedLayout() throws {
        let mappings: [(EditorKey, String, Int)] = [
            (.cut, "x", kVK_ANSI_X), (.copy, "c", kVK_ANSI_C),
            (.paste, "v", kVK_ANSI_V), (.redo, "z", kVK_ANSI_Z)
        ]
        let redo: CGEventFlags = [.maskCommand, .maskShift]
        XCTAssertFalse(DesktopInput.matchesCommand(.key(.redo), character: "z", flags: .maskCommand))
        XCTAssertFalse(DesktopInput.matchesCommand(.key(.redo), character: "z", flags: .maskShift))
        XCTAssertFalse(DesktopInput.matchesCommand(.key(.redo), character: "z", flags: redo.union(.maskAlternate)))
        XCTAssertFalse(DesktopInput.matchesCommand(.key(.undo), character: "z", flags: redo))
        XCTAssertFalse(DesktopInput.matchesCommand(.key(.cut), character: "x", flags: redo))
        XCTAssertFalse(DesktopInput.matchesCommand(.key(.undo), character: "Z", flags: .maskCommand))
        for (key, character, code) in mappings {
            let action = RemoteAction.key(key)
            let (actualKey, flags) = try XCTUnwrap(DesktopInput.keystroke(action))
            XCTAssertEqual(actualKey, CGKeyCode(code))
            XCTAssertTrue(DesktopInput.matchesCommand(action, character: character, flags: flags))
            XCTAssertFalse(DesktopInput.matchesCommand(action, character: "q", flags: flags))
            XCTAssertFalse(DesktopInput.matchesCommand(action, character: nil, flags: flags))
            XCTAssertFalse(InputMode.full.permits(action))
            for mode: InputMode in [.full, .reading, .editing, .tap] {
                XCTAssertEqual(mode.permits(action, desktopEditing: true), mode == .full)
            }
            let stream = UUID()
            let sink = RecordingInput()
            let session = ControlSession(stream: stream, sink: sink)
            XCTAssertFalse(session.receive(ControlPacket(stream: stream, grant: session.id, sequence: 1,
                                                          sent: .now, action: action)))
            XCTAssertEqual(session.rejection, .unsupported)
            XCTAssertTrue(sink.actions.isEmpty)
        }
    }

    func testEditorKeysAreBoundedAndNeverLeaveACommandModifier() throws {
        var codes = Set<[UInt64]>()
        for key in EditorKey.allCases {
            let action = RemoteAction.key(key)
            XCTAssertFalse(action.valid(dragging: true))
            XCTAssertTrue(action.valid(dragging: false))
            XCTAssertEqual(try JSONDecoder().decode(RemoteAction.self, from: JSONEncoder().encode(action)), action)
            let (code, flags) = try XCTUnwrap(DesktopInput.keystroke(action))
            XCTAssertTrue(codes.insert([UInt64(code), flags.rawValue]).inserted)
            switch key {
            case .cut, .copy, .paste, .selectAll, .undo: XCTAssertEqual(flags, .maskCommand)
            case .redo: XCTAssertEqual(flags, [.maskCommand, .maskShift])
            default: XCTAssertTrue(flags.isEmpty)
            }
            XCTAssertTrue(try XCTUnwrap(DesktopInput.keystroke(.text("a"))).1.isEmpty)
            XCTAssertTrue(try XCTUnwrap(DesktopInput.keystroke(.delete)).1.isEmpty)
        }
        XCTAssertNil(DesktopInput.keystroke(.begin(.zero)))
        XCTAssertNil(EditorKey(rawValue: "Quit"))
        XCTAssertTrue(DesktopInput.matchesCommand(.key(.selectAll), character: "a", flags: .maskCommand))
        XCTAssertTrue(DesktopInput.matchesCommand(.key(.undo), character: "z", flags: .maskCommand))
        XCTAssertFalse(DesktopInput.matchesCommand(.key(.selectAll), character: "q", flags: .maskCommand))
        XCTAssertFalse(DesktopInput.matchesCommand(.key(.undo), character: "y", flags: .maskCommand))
        XCTAssertFalse(DesktopInput.matchesCommand(.key(.undo), character: nil, flags: .maskCommand))
        XCTAssertFalse(DesktopInput.matchesCommand(.text("a"), character: "a", flags: .maskCommand))
    }

    func testClickModesNeverPermitInvalidCoordinatesOrInterruptDrags() {
        for mode in ClickMode.allCases {
            XCTAssertEqual(mode.count, mode == .double ? 2 : 1)
            let click = mode == .single ? RemoteAction.click(.zero) : .modifiedClick(.zero, mode)
            XCTAssertEqual(click.clickMode, mode)
            XCTAssertTrue(click.valid(dragging: false))
            XCTAssertFalse(click.valid(dragging: true))
            XCTAssertFalse(RemoteAction.modifiedClick(CGPoint(x: 1, y: 0), mode).valid(dragging: false))
        }
    }

    func testWindowListRefusalsPreserveThePinnedDocumentBoundary() {
        // Identity tokens only. All attribute reads are local to this fixture.
        let pinned = AXUIElementCreateApplication(1)
        let other = AXUIElementCreateApplication(2)
        let dialog = AXUIElementCreateApplication(3)
        func check(_ windows: [AXUIElement]?, _ reason: String?, missing: String? = nil, active: String? = nil,
                   role: String = kAXDialogSubrole, keys: [String]? = nil) {
            var misses: [String] = []
            var queries: [String] = []
            let result = DesktopInput.soleStandardWindow(windows, matching: pinned, read: { item, key in
                let name = key as String
                queries.append(name)
                if name == missing { return (.noValue, nil) }
                if name == kAXSubroleAttribute {
                    return (.success, (CFEqual(item, dialog) ? role : kAXStandardWindowSubrole) as CFString)
                }
                return (.success, NSNumber(value: name == active))
            }, miss: { misses.append($0.rawValue) })
            XCTAssertEqual(misses, reason.map { [$0] } ?? [])
            if let keys { XCTAssertEqual(queries, keys) }
            XCTAssertEqual(result.map { CFEqual($0, pinned) }, reason == nil ? true : nil)
        }
        check([pinned], nil)
        check([dialog, pinned], nil)
        check(nil, "windowList")
        check([], "noDocument")
        check([dialog], "noDocument")
        check([pinned, other], "multipleDocuments")
        check([other], "differentDocument")
        check([pinned], "pinnedMissing", missing: kAXSubroleAttribute)
        let roles = [kAXSubroleAttribute, kAXSubroleAttribute]
        check([pinned, dialog], "siblingUnexpectedRole", role: "PRIVATE_ROLE", keys: roles)
        let flags = [kAXFocusedAttribute, kAXModalAttribute, kAXMainAttribute]
        for (index, reason) in ["siblingFocused", "siblingModal", "siblingMain"].enumerated() {
            let keys = roles + flags.prefix(index + 1)
            check([pinned, dialog], "siblingMissing", missing: flags[index], keys: keys)
            check([pinned, dialog], reason, active: flags[index], keys: keys)
        }
        check([pinned, dialog], nil, keys: roles + flags)
    }

    func testRecheckRequiresSameNonTargetInventoryAndSubroleError() throws {
        let a = AXUIElementCreateApplication(1), b = AXUIElementCreateApplication(2)
        let c = AXUIElementCreateApplication(3)
        let old = try XCTUnwrap(WindowInventory([a, b], pinned: a))
        XCTAssertTrue(old.allowsRecheck(after: .siblingInvalid, observed: old))
        for bad in [[a], [a, c], [a, b, c], [b, a], [a, b, b], [b]] {
            XCTAssertFalse(old.allowsRecheck(after: .siblingInvalid, observed: WindowInventory(bad, pinned: a)))
        }
        for miss: WindowMiss in [.pinnedInvalid, .siblingInvalidFocus, .siblingInvalidModal,
                                 .siblingInvalidMain, .siblingCannotComplete, .siblingFocused, .inventory] {
            XCTAssertFalse(old.allowsRecheck(after: miss, observed: old))
        }
        XCTAssertFalse(old.allowsRecheck(after: nil, observed: old))
        XCTAssertFalse(old.allowsRecheck(after: .siblingInvalid, observed: nil))
    }

    func testInvalidSiblingReadStopsAtTheOriginalAttribute() {
        let main = AXUIElementCreateApplication(1), peer = AXUIElementCreateApplication(2)
        let fields = [kAXSubroleAttribute, kAXFocusedAttribute, kAXModalAttribute, kAXMainAttribute]
        let reasons = ["siblingInvalid", "siblingInvalidFocus", "siblingInvalidModal", "siblingInvalidMain"]
        for (index, key) in fields.enumerated() {
            var reads = [String](), misses = [String]()
            let result = DesktopInput.soleStandardWindow([main, peer], matching: main, read: { item, field in
                if CFEqual(item, main) { return (.success, kAXStandardWindowSubrole as CFString) }
                reads.append(field as String)
                if field as String == key { return (.invalidUIElement, nil) }
                if field as String == kAXSubroleAttribute { return (.success, kAXDialogSubrole as CFString) }
                return (.success, NSNumber(value: false))
            }, miss: { misses.append($0.rawValue) })
            XCTAssertNil(result)
            XCTAssertEqual(reads, Array(fields.prefix(index + 1)))
            XCTAssertEqual(misses, [reasons[index]])
        }
    }

    func testWindowReadClassifiesOnlyTheFirstFailure() {
        let pinned = AXUIElementCreateApplication(1), sibling = AXUIElementCreateApplication(2)
        let cases: [(AXError, String)] = [
            (.cannotComplete, "CannotComplete"), (.invalidUIElement, "Invalid"),
            (.attributeUnsupported, "Missing"), (.noValue, "Missing"), (.failure, "Error"), (.success, "Type")
        ]
        for (status, reason) in cases {
            for item in [pinned, sibling] {
                var queries = 0, misses = [String]()
                let read: DesktopInput.WindowRead = { _, _ in
                    queries += 1
                    // Even a plausible returned value cannot override a failed status.
                    let value: CFTypeRef = status == .success ? NSNumber(value: 1) : kAXStandardWindowSubrole as CFString
                    return (status, value)
                }
                XCTAssertNil(DesktopInput.soleStandardWindow([item, pinned], matching: pinned, read: read,
                                                            miss: { misses.append($0.rawValue) }))
                XCTAssertEqual(queries, 1)
                XCTAssertEqual(misses, [(CFEqual(item, pinned) ? "pinned" : "sibling") + reason])
                XCTAssertFalse(DesktopInput.standardRole(pinned, read: read, miss: { misses.append($0.rawValue) }))
                XCTAssertEqual(queries, 2)
                XCTAssertEqual(misses.last, "pinned" + reason)
            }
        }
        var misses = [WindowMiss]()
        for role in [kAXDialogSubrole, kAXStandardWindowSubrole] {
            XCTAssertEqual(DesktopInput.standardRole(pinned, read: { _, _ in (.success, role as CFString) },
                                                     miss: { misses.append($0) }), role == kAXStandardWindowSubrole)
        }
        XCTAssertEqual(misses, [.pinnedUnexpectedRole])
    }

    func testWindowRequiresReadableChildrenAndNoSheet() {
        XCTAssertTrue(DesktopInput.permitsWindowChild(role: "AXButton"))
        XCTAssertFalse(DesktopInput.permitsWindowChild(role: "AXSheet"))
        XCTAssertFalse(DesktopInput.permitsWindowChild(role: nil))
        XCTAssertFalse(DesktopInput.permitsWindowChild(role: ""))
    }

    func testWindowDragAnchorsAndRejectsChangedGeometry() throws {
        let local = WindowDrag.local(CGPoint(x: 0.4, y: 0.1),
                                     in: CGRect(x: 360, y: 92, width: 640, height: 860),
                                     display: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        XCTAssertEqual(local.x, 0.6375, accuracy: 0.001)
        XCTAssertEqual(local.y, 16.0 / 860, accuracy: 0.001)
        let area = CGRect(x: 0, y: 30, width: 1400, height: 900)
        let frame = CGRect(x: 10, y: 60, width: 600, height: 800)
        let start = CGPoint(x: 0.60, y: 0.02)
        let move = try XCTUnwrap(WindowDrag(frame: frame, unit: start, workArea: area))
        XCTAssertEqual(move.anchor, CGPoint(x: 370, y: 76))
        XCTAssertEqual(move.destination(CGPoint(x: 0.70, y: 0.02), workArea: area), frame.offsetBy(dx: 60, dy: 0))
        XCTAssertEqual(move.destination(CGPoint(x: 0.80, y: 0.02), workArea: area), frame.offsetBy(dx: 120, dy: 0))
        XCTAssertNil(move.destination(start, workArea: area.offsetBy(dx: 1, dy: 0)))
        XCTAssertNil(move.destination(CGPoint(x: 0.1, y: 0.02), workArea: area))
        XCTAssertNil(move.destination(CGPoint(x: 1.1, y: 0.02), workArea: area))
        XCTAssertNil(move.destination(CGPoint(x: 0.60, y: 0.15), workArea: area))
        XCTAssertNil(WindowDrag(frame: frame, unit: CGPoint(x: 0.05, y: 0.02), workArea: area))
        XCTAssertNil(WindowDrag(frame: frame, unit: CGPoint(x: 0.60, y: 0.1), workArea: area))
    }

    func testCornerDragKeepsOriginAndAllowsOnlyBoundedSizeChanges() throws {
        let area = CGRect(x: 0, y: 30, width: 1400, height: 950)
        let frame = CGRect(x: 15, y: 50, width: 600, height: 800)
        let anchor = CGPoint(x: 0.98, y: 0.98)
        XCTAssertNil(WindowDrag(frame: frame, unit: anchor, workArea: area))
        let drag = try XCTUnwrap(WindowDrag(frame: frame, unit: anchor, workArea: area, allowsResize: true))
        XCTAssertTrue(drag.resizing)
        XCTAssertFalse(WindowDrag.corner(CGPoint(x: 0.98, y: 0.8), in: frame))
        let smaller = CGRect(x: 15, y: 50, width: 540, height: 720)
        let end = CGPoint(x: 0.88, y: 0.88)
        XCTAssertEqual(drag.destination(end, workArea: area), smaller)
        XCTAssertEqual(drag.destination(anchor, workArea: area), frame)
        XCTAssertEqual(drag.destination(CGPoint(x: 1.08, y: 1.08), workArea: area)?.size,
                       CGSize(width: 660, height: 880))
        for bad in [CGPoint(x: 0.6, y: 0.88), CGPoint(x: 1.4, y: 1), CGPoint(x: 1, y: 1.16),
                    CGPoint(x: 1, y: CGFloat.nan)] {
            XCTAssertNil(drag.destination(bad, workArea: area))
        }
        XCTAssertNil(drag.destination(end, workArea: area.offsetBy(dx: 1, dy: 0)))
        XCTAssertTrue(WindowDrag.approaches(smaller, from: frame, observed: smaller))
        XCTAssertFalse(WindowDrag.approaches(smaller, from: frame, observed: smaller.offsetBy(dx: 1, dy: 0)))
        XCTAssertFalse(WindowDrag.approaches(smaller, from: frame,
                                             observed: CGRect(x: 15, y: 50, width: 539, height: 740)))
    }

    func testShortSwipeCommitsOnceAtLift() {
        let size = CGSize(width: 300, height: 300)
        let view = Viewport(bounds: size, content: size)
        var sent = [Int]()
        var rest: CGFloat = 0
        for phase in [Viewport.ScrollPhase.moving, .moving, .moving, .lifted] {
            rest = view.scrollRemainder(at: CGPoint(x: 20, y: 60), distance: rest - 20, phase: phase) {
                _, delta, final in
                XCTAssertTrue(final)
                sent.append(delta)
                return true
            }
        }
        XCTAssertEqual(sent, [-80])
        XCTAssertEqual(rest, 0)
    }

    func testScrollTimeLimitsRemainBounded() {
        let stream = UUID(), now = Date(timeIntervalSince1970: 10)
        for age in [-0.501, -0.5, 0, 0.999, 1.001] {
            let sink = RecordingInput()
            let gate = ControlSession(stream: stream, sink: sink)
            let packet = ControlPacket(stream: stream, grant: gate.id, sequence: 1,
                                       sent: now.addingTimeInterval(-age), action: .scroll(.zero, 80))
            let allowed = (-0.5...1).contains(age)
            XCTAssertEqual(gate.receive(packet, now: now), allowed)
            XCTAssertEqual(sink.actions.count, allowed ? 1 : 0)
            XCTAssertEqual(gate.active, allowed)
        }
    }

    func testScrollCannotSurviveCancellationOrExitThePicture() {
        let view = Viewport(bounds: CGSize(width: 200, height: 100), content: CGSize(width: 100, height: 100))
        let middle = CGPoint(x: 100, y: 50)
        for (point, phase) in [(middle, Viewport.ScrollPhase.cancelled), (CGPoint.zero, .lifted)] {
            XCTAssertEqual(view.scrollRemainder(at: point, distance: 80, phase: phase) { _, _, _ in
                XCTFail("Invalid gesture sent input")
                return true
            }, 0)
        }
        var sent: [Int] = []
        for phase in [Viewport.ScrollPhase.moving, .lifted] {
            let rest = view.scrollRemainder(at: middle, distance: 600, phase: phase) { point, delta, final in
                XCTAssertEqual(point, CGPoint(x: 0.5, y: 0.5))
                XCTAssertEqual(final, phase == .lifted)
                sent.append(delta)
                return true
            }
            XCTAssertEqual(rest, phase == .lifted ? 0 : 120)
        }
        XCTAssertEqual(sent, [480, 480])
        XCTAssertEqual(view.scrollRemainder(at: middle, distance: 80, phase: .lifted) { _, _, _ in false }, 0)
    }

    func testAnimatedTitleMoveMustStayOnCourse() {
        var current = CGRect(x: 237, y: 77, width: 610, height: 860)
        let target = current.offsetBy(dx: -24, dy: 0)
        for x in [237, 230, 222, 217, 214, 213] {
            let observed = CGRect(x: x, y: 77, width: 610, height: 860)
            XCTAssertTrue(WindowDrag.approaches(target, from: current, observed: observed))
            XCTAssertFalse(WindowDrag.approaches(target, from: current, observed: observed.offsetBy(dx: 0, dy: 1)))
            XCTAssertFalse(WindowDrag.approaches(target, from: current, observed: current.offsetBy(dx: 1, dy: 0)))
            XCTAssertFalse(WindowDrag.approaches(target, from: current, observed: target.offsetBy(dx: -1, dy: 0)))
            XCTAssertFalse(WindowDrag.approaches(target, from: current, observed: observed.insetBy(dx: 1, dy: 0)))
            current = observed
        }
    }

    func testStagedWindowChecksFitNineMovesAndDropWithinOriginalBudget() throws {
        let frame = CGRect(x: 242, y: 106, width: 610, height: 860)
        let area = CGRect(x: 0, y: 32, width: 1920, height: 960)
        let start = CGPoint(x: 0.64, y: 0.02)
        let move = try XCTUnwrap(WindowDrag(frame: frame, unit: start, workArea: area))
        let origin = ContinuousClock.now
        var clock = origin
        var checks = 0
        func validate() -> InputFailure? {
            checks += 1
            clock += .milliseconds(45)
            return nil
        }
        // Synthetic costs, not device measurements. Each packet waits behind
        // previous checks and retains both its age limit and its own 500 ms cap.
        for i in 0..<10 {
            let sent = origin.advanced(by: .milliseconds(i * 30))
            let deadline = min(sent.advanced(by: .seconds(1)), clock.advanced(by: .milliseconds(500)))
            XCTAssertNil(validate()) // ControlSession.ineligible
            let point = CGPoint(x: start.x - CGFloat(i + 1) * 10 / frame.width, y: start.y)
            let next = try move.step(point, workArea: area, before: deadline,
                                     now: { clock }, validate: validate).get()
            XCTAssertEqual(next, frame.offsetBy(dx: -10 * CGFloat(i + 1), dy: 0))
            if i == 9 {
                XCTAssertNil(validate()) // final availability after the anchor check
                XCTAssertLessThan(clock, deadline)
            }
        }
        XCTAssertEqual(checks, 21)
    }

    func testStagedDestinationRejectsInvalidMotionChangedTargetAndExpiredVideo() throws {
        let frame = CGRect(x: 242, y: 106, width: 610, height: 860)
        let area = CGRect(x: 0, y: 32, width: 1920, height: 960)
        let start = CGPoint(x: 0.64, y: 0.02)
        let move = try XCTUnwrap(WindowDrag(frame: frame, unit: start, workArea: area))
        let end = ContinuousClock.now.advanced(by: .milliseconds(20))
        let live = end.advanced(by: .milliseconds(-1))
        XCTAssertEqual(move.step(.zero, workArea: area, before: end, now: { live }) { nil },
                       .failure(.dragDestination))
        XCTAssertEqual(move.step(start, workArea: area.offsetBy(dx: 1, dy: 0), before: end,
                                 now: { live }) { nil }, .failure(.dragDestination))
        XCTAssertEqual(move.step(start, workArea: area, before: end, now: { live }) { .foreground },
                       .failure(.foreground))
        XCTAssertEqual(move.step(start, workArea: area, before: end, now: { end }) { nil },
                       .failure(.deadline))
    }

    func testWindowCommitObservesOnceWrittenWithinOriginalDeadline() {
        let start = ContinuousClock.now
        func run(until deadline: Int, ready: Int, write: Int = 0, read: Int = 0,
                 outcome: WindowDrag.Observation = .confirmed) -> InputFailure? {
            var elapsed = 0, writes = 0
            let failure = WindowDrag.commit(before: start.advanced(by: .milliseconds(deadline)),
                now: { start.advanced(by: .milliseconds(elapsed)) },
                pause: { elapsed += 50 },
                write: { writes += 1; elapsed += write; return true }) {
                    XCTAssertLessThan(elapsed, deadline)
                    guard elapsed >= ready else { return .pending }
                    elapsed += read
                    return outcome
                }
            XCTAssertEqual(writes, deadline > 0 ? 1 : 0)
            return failure
        }
        XCTAssertNil(run(until: 500, ready: 350))
        XCTAssertEqual(run(until: 500, ready: 0, write: 500), .windowSettle)
        XCTAssertEqual(run(until: 500, ready: 500), .windowSettle)
        XCTAssertEqual(run(until: 500, ready: 250, read: 250), .windowSettle)
        XCTAssertEqual(run(until: 275, ready: 250, read: 30), .windowSettle)
        XCTAssertEqual(run(until: 275, ready: 350), .windowSettle)
        XCTAssertEqual(run(until: 500, ready: .max), .windowSettle)
        XCTAssertEqual(run(until: 500, ready: 50, outcome: .failed(.windowGeometry)), .windowGeometry)
        XCTAssertEqual(run(until: 0, ready: 0), .deadline)
    }

    func testRejectedWindowWriteIsNeverRepeatedOrConfirmed() {
        let start = ContinuousClock.now
        var writes = 0
        let failure = WindowDrag.commit(before: start.advanced(by: .milliseconds(500)), now: { start },
            write: { writes += 1; return false }) {
                XCTFail("No readback after a rejected window write")
                return .confirmed
            }
        XCTAssertEqual(failure, .windowWrite)
        XCTAssertEqual(writes, 1)
    }

    func testRefusedDropRetainsFirstCheckAndReleasesOnce() {
        for failure: InputFailure in [.dragAnchor, .dragDestination, .windowWrite, .windowSettle, .deadline] {
            let stream = UUID(), sink = RecordingInput()
            let gate = ControlSession(stream: stream, sink: sink)
            func send(_ action: RemoteAction, _ sequence: UInt64) -> Bool {
                gate.receive(ControlPacket(stream: stream, grant: gate.id, sequence: sequence,
                                           sent: Date(), action: action))
            }
            XCTAssertTrue(send(.begin(.zero), 1))
            for index in 2...10 { XCTAssertTrue(send(.move(.zero), UInt64(index))) }
            sink.rejectNext = failure
            XCTAssertFalse(send(.drop(.zero), 11))
            XCTAssertFalse(send(.drop(.zero), 11))
            XCTAssertEqual(gate.rejection, failure)
            XCTAssertEqual(gate.sequence, 10)
            XCTAssertFalse(gate.active)
            XCTAssertTrue(gate.releasedDrag)
            XCTAssertEqual(sink.releases, 1)
            XCTAssertFalse(sink.actions.contains(.drop(.zero)))
        }
    }

    func testDropCannotCommitAfterCancellationOrStop() {
        for stop in [false, true] {
            let stream = UUID()
            let sink = RecordingInput()
            let gate = ControlSession(stream: stream, sink: sink)
            func send(_ action: RemoteAction, _ index: UInt64) -> Bool {
                gate.receive(ControlPacket(stream: stream, grant: gate.id, sequence: index, sent: Date(), action: action))
            }
            XCTAssertTrue(send(.begin(.zero), 1))
            XCTAssertTrue(send(.move(.zero), 2))
            if stop { gate.stop() } else { XCTAssertTrue(send(.end, 3)) }
            XCTAssertFalse(send(.drop(.zero), stop ? 3 : 4))
            XCTAssertEqual(sink.releases, 1)
            XCTAssertFalse(sink.actions.contains(.drop(.zero)))
        }
    }

    func testTrialViewportRefusesUnknownGeometryAndMovement() throws {
        typealias Trial = DesktopInput.ReadingTrial
        let window = CGRect(x: 20, y: 40, width: 900, height: 700)
        var origin = CGPoint(x: 20, y: 100)
        var size = CGSize(width: 800, height: 580)
        let position = try XCTUnwrap(AXValueCreate(.cgPoint, &origin))
        let dimensions = try XCTUnwrap(AXValueCreate(.cgSize, &size))
        let frame = try Trial.viewport(from: [position, dimensions], in: window, expected: nil)
        XCTAssertEqual(frame, CGRect(x: 26, y: 106, width: 788, height: 568))
        func refuse(_ values: [AnyObject], _ reason: Trial.FrameError) {
            XCTAssertThrowsError(try Trial.viewport(from: values, in: window, expected: frame)) {
                XCTAssertEqual($0 as? Trial.FrameError, reason)
            }
        }
        refuse([position], .unavailable)
        refuse([dimensions, position], .unavailable)
        refuse([position, NSNull()], .unavailable)
        origin.x += 1
        refuse([try XCTUnwrap(AXValueCreate(.cgPoint, &origin)), dimensions], .changed)
        origin = CGPoint(x: 20, y: 101)
        refuse([try XCTUnwrap(AXValueCreate(.cgPoint, &origin)), dimensions], .changed)
        origin.y = 79
        refuse([try XCTUnwrap(AXValueCreate(.cgPoint, &origin)), dimensions], .toolbar)
        for (width, reason): (CGFloat, Trial.FrameError) in [
            (-400, .tooSmall), (0, .tooSmall), (901, .outside), (.infinity, .nonfinite), (.nan, .nonfinite)
        ] {
            size.width = width
            refuse([position, try XCTUnwrap(AXValueCreate(.cgSize, &size))], reason)
        }
    }

    func testWebPressRequiresADirectControlAndDesktopGrant() {
        for role in [kAXCheckBoxRole, kAXButtonRole] {
            XCTAssertTrue(DesktopInput.WebPress.directControl(role, desktop: true))
            XCTAssertFalse(DesktopInput.WebPress.directControl(role, desktop: false))
        }
        for role in [kAXStaticTextRole, kAXPopUpButtonRole, kAXTextFieldRole, kAXGroupRole] {
            XCTAssertFalse(DesktopInput.WebPress.directControl(role, desktop: true))
        }
    }

    func testSafariControlsDistinguishWebToolbarAndConfirmedWindow() {
        let hit = AXUIElementCreateApplication(7), parent = AXUIElementCreateApplication(8)
        let front = AXUIElementCreateApplication(9)
        func region(_ role: String?, ancestor: AXUIElement? = nil) -> DesktopInput.SafariRegion? {
            DesktopInput.safariRegion(hit, front: front) { item, key in
                if key as String == kAXRoleAttribute {
                    if CFEqual(item, hit) { return kAXButtonRole as CFString }
                    if CFEqual(item, front) { return kAXWindowRole as CFString }
                    return role as CFString?
                }
                return CFEqual(item, hit) ? parent : ancestor
            }
        }
        let original = region(kAXGroupRole, ancestor: front)
        XCTAssertEqual(original, .window)
        XCTAssertEqual(region("AXWebArea", ancestor: front), .web)
        XCTAssertNotEqual(original, region("AXWebArea", ancestor: front))
        XCTAssertEqual(region(kAXToolbarRole, ancestor: front), .toolbar([parent]))
        XCTAssertNil(region(kAXToolbarRole, ancestor: hit))
        XCTAssertNil(region(nil, ancestor: front))
        XCTAssertNil(region(kAXGroupRole))
        XCTAssertNil(region(kAXGroupRole, ancestor: parent)) // cycle exhausts the walk
    }

    func testWebControlMustRemainEnabledAndOnTheSamePageInTheSameState() throws {
        let hit = AXUIElementCreateApplication(7), page = AXUIElementCreateApplication(9)
        let frame = CGRect(x: 100, y: 70, width: 32, height: 32)
        func press(role: String = kAXCheckBoxRole, desktop: Bool = true, enabled: Bool? = true,
                   value: NSNumber? = 0, missing: Bool = false) -> DesktopInput.WebPress? {
            DesktopInput.WebPress(element: hit, web: missing ? nil : page, frame: frame,
                                  role: role, desktop: desktop, enabled: enabled, value: value)
        }
        let first = try XCTUnwrap(press())
        XCTAssertNil(press(missing: true))
        XCTAssertNil(press(enabled: nil))
        XCTAssertNil(press(enabled: false))
        XCTAssertNil(press(desktop: false))
        XCTAssertNil(press(value: nil))
        XCTAssertNil(press(value: 2))
        XCTAssertNil(press(value: 0.5))
        XCTAssertNil(press(role: kAXPopUpButtonRole))
        XCTAssertNil(press(role: kAXButtonRole, enabled: false))
        XCTAssertNotEqual(first, try XCTUnwrap(press(role: kAXButtonRole, value: nil)))
        XCTAssertNotEqual(first, try XCTUnwrap(press(value: 1)))
    }

    func testWebLinkRequiresExactHitOrItsDirectStaticLabel() throws {
        typealias Link = DesktopInput.WebPress
        XCTAssertEqual(Link.linkCandidate(role: "AXLink", parent: nil), true)
        XCTAssertEqual(Link.linkCandidate(role: kAXStaticTextRole, parent: "AXLink"), true)
        XCTAssertNil(Link.linkCandidate(role: kAXStaticTextRole, parent: nil))
        XCTAssertEqual(Link.linkCandidate(role: kAXButtonRole, parent: "AXLink"), false)
        XCTAssertEqual(Link.linkCandidate(role: kAXStaticTextRole, parent: kAXGroupRole), false)
        let link = AXUIElementCreateApplication(101), web = AXUIElementCreateApplication(102)
        let rect = CGRect(x: 145, y: 260, width: 90, height: 44)
        func target(_ element: AXUIElement, _ page: AXUIElement, _ frame: CGRect) -> Link? {
            Link(element: element, web: page, frame: frame, role: "AXLink", desktop: false, enabled: nil, value: nil)
        }
        let first = try XCTUnwrap(target(link, web, rect))
        XCTAssertNotEqual(first, target(web, web, rect))
        XCTAssertNotEqual(first, target(link, link, rect))
        XCTAssertNotEqual(first, target(link, web, rect.offsetBy(dx: 0, dy: 1)))
    }

    func testWebScrollRevalidationRejectsReplacedAreaBarAndGeometry() {
        let web = AXUIElementCreateApplication(101)
        let area = AXUIElementCreateApplication(102)
        let bar = AXUIElementCreateApplication(103)
        let rect = CGRect(x: 150, y: 90, width: 600, height: 400)
        func binding(_ scroll: AXUIElement, _ handle: AXUIElement, _ frame: CGRect, _ value: Double = 0) -> DesktopInput.WebScroll {
            .init(web: web, area: scroll, frame: frame, change: .init(bar: handle, current: value, next: 0.04))
        }
        let before = binding(area, bar, rect)
        XCTAssertEqual(before, binding(area, bar, rect))
        XCTAssertNotEqual(before, binding(web, bar, rect))
        XCTAssertNotEqual(before, binding(area, web, rect))
        XCTAssertNotEqual(before, binding(area, bar, rect.offsetBy(dx: 0, dy: 1)))
        XCTAssertNotEqual(before, binding(area, bar, rect, 0.01))
    }

    func testTrialScrollStaysInTheVerifiedDocument() {
        func next(_ position: Double, _ delta: Int) -> Double? {
            DesktopInput.ReadingTrial.scrollValue(position, delta: delta, visibleHeight: 800, pageHeight: 2400)
        }
        XCTAssertEqual(next(0, -80), 0.05)
        XCTAssertEqual(next(0.05, 80), 0)
        XCTAssertEqual(next(0.99, -200), 1)
        XCTAssertNil(next(1.1, -10))
        XCTAssertNil(next(.nan, -1))
        XCTAssertNil(next(0, Int.min))
    }

    func testBrowserFrameRejectsOffsetOrPaddedContent() {
        let window = CGRect(x: 210, y: 40, width: 1000, height: 800)
        let content = CGRect(x: 0, y: 0, width: 500, height: 400)
        func accepts(_ frame: CGRect, _ image: CGRect, _ scale: CGFloat) -> Bool {
            DesktopInput.ReadingTrial.validFrame(bounds: window, pixels: window.size, screen: frame,
                                                 content: image, scale: 2, contentScale: scale)
        }
        XCTAssertTrue(accepts(window, content, 0.5))
        XCTAssertFalse(accepts(window.offsetBy(dx: 1, dy: 0), content, 0.5))
        XCTAssertFalse(accepts(window, content.offsetBy(dx: 0, dy: 8), 0.5))
        XCTAssertFalse(accepts(window, content.insetBy(dx: 5, dy: 4), 0.5))
        XCTAssertFalse(accepts(window, content, 1))
    }

    func testReadingTrialURLAndLinkAreExact() throws {
        let page = URL(fileURLWithPath: "/test/Resources/trial.html")
        for suffix in ["", "#start", "#arrival", "#other", "?private", ".bak", "/../trial.html"] {
            let value = try XCTUnwrap(URL(string: page.absoluteString + suffix))
            XCTAssertEqual(DesktopInput.ReadingTrial.accepts(value, page: page), ["", "#start", "#arrival"].contains(suffix))
            XCTAssertEqual(DesktopInput.ReadingTrial.accepts(value, page: page, link: true), suffix == "#arrival")
        }
        XCTAssertFalse(DesktopInput.ReadingTrial.accepts(URL(fileURLWithPath: "/other/trial.html"), page: page))
    }

    func testScratchFileMustBeLocalAndSeparateFromPersonalDocuments() throws {
        let valid = "file:///private/tmp/MacRemote-KeyboardTrial/Scratch.rtf"
        XCTAssertTrue(DesktopInput.ScratchDocument.accepts(try XCTUnwrap(URL(string: valid))))
        for wrong in ["file:///Documents/Scratch.rtf", "file:///private/tmp/Other/Scratch.rtf",
                      valid + ".txt", valid + "?other", valid + "#other",
                      "file://server/private/tmp/MacRemote-KeyboardTrial/Scratch.rtf",
                      "https://example.org/private/tmp/MacRemote-KeyboardTrial/Scratch.rtf"] {
            XCTAssertFalse(DesktopInput.ScratchDocument.accepts(try XCTUnwrap(URL(string: wrong))))
        }
    }

    func testPhysicalScratchPathAndLinkRefusal() throws {
        let root = URL(fileURLWithPath: "/private/tmp/MacRemote-" + UUID().uuidString, isDirectory: true)
        let files = FileManager.default
        try files.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: root) }
        let file = root.appendingPathComponent("Scratch.rtf")
        XCTAssertTrue(files.createFile(atPath: file.path, contents: Data(), attributes: [.posixPermissions: 0o600]))
        XCTAssertTrue(DesktopInput.ScratchDocument.localScratch(file))
        let moved = root.appendingPathComponent("Other.rtf")
        try files.moveItem(at: file, to: moved)
        try files.createSymbolicLink(at: file, withDestinationURL: moved)
        XCTAssertFalse(DesktopInput.ScratchDocument.localScratch(file))
    }

    func testDocumentRequiresExactSurfaceAndOnlySmallTitleControls() {
        let frame = CGRect(x: 50, y: 40, width: 900, height: 650)
        func surface(_ bounds: CGRect, layer: Int = 0) -> [String: Any] {
            [kCGWindowBounds as String: bounds.dictionaryRepresentation, kCGWindowLayer as String: layer]
        }
        let document = surface(frame)
        let controls = surface(CGRect(x: 66, y: 56, width: 66, height: 20))
        XCTAssertNil(DesktopInput.surfaceIssue([document], frame: frame))
        XCTAssertNil(DesktopInput.surfaceIssue([controls, document], frame: frame))
        XCTAssertEqual(DesktopInput.surfaceIssue([controls], frame: frame), "No matching window frame.")
        XCTAssertEqual(DesktopInput.surfaceIssue([document, [:]], frame: frame), "Missing surface bounds.")
        XCTAssertEqual(DesktopInput.surfaceIssue([surface(frame, layer: 1)], frame: frame), "Unexpected window layer.")
        for extra in [document, surface(frame.offsetBy(dx: 1, dy: 0)),
                      surface(CGRect(x: 50, y: 40, width: 80, height: 20)),
                      surface(CGRect(x: 50, y: 40, width: 66, height: 30)),
                      surface(CGRect(x: 66, y: 61, width: 66, height: 20))] {
            XCTAssertEqual(DesktopInput.surfaceIssue([document, extra], frame: frame), "Unexpected window surface.")
        }
    }

    func testGrantRequiresOriginalVisibleWindowAndGeometry() {
        let bounds = CGRect(x: 30, y: 40, width: 230, height: 408)
        var item: [String: Any] = [
            kCGWindowBounds as String: bounds.dictionaryRepresentation,
            kCGWindowNumber as String: CGWindowID(2), kCGWindowOwnerPID as String: pid_t(3),
            kCGWindowIsOnscreen as String: true, kCGWindowLayer as String: 0
        ]
        func matches() -> Bool { DesktopInput.matchesWindow(item, id: 2, owner: 3, bounds: bounds) }
        XCTAssertTrue(matches())
        for (key, change) in [(kCGWindowNumber, 4), (kCGWindowOwnerPID, 4), (kCGWindowLayer, 1)] {
            let original = item[key as String]
            item[key as String] = change
            XCTAssertFalse(matches())
            item[key as String] = original
        }
        item[kCGWindowIsOnscreen as String] = false
        XCTAssertFalse(matches())
        item[kCGWindowIsOnscreen as String] = true
        item[kCGWindowBounds as String] = bounds.offsetBy(dx: 1, dy: 0).dictionaryRepresentation
        XCTAssertFalse(matches())
        item[kCGWindowBounds as String] = nil
        XCTAssertFalse(matches())
    }

    func testMouseHitMustResolveToTheCapturedWindow() {
        let point = CGPoint(x: 70, y: 110)
        XCTAssertEqual(DesktopInput.appKitPoint(point, primaryHeight: 900), CGPoint(x: 70, y: 790))
        let frame = CGRect(x: 20, y: 30, width: 230, height: 408)
        var item: [String: Any] = [
            kCGWindowBounds as String: frame.dictionaryRepresentation, kCGWindowAlpha as String: 1.0,
            kCGWindowNumber as String: CGWindowID(5), kCGWindowOwnerPID as String: pid_t(7),
            kCGWindowIsOnscreen as String: true, kCGWindowLayer as String: 0
        ]
        func accepts(_ number: Int, owner: pid_t = 7, window: CGWindowID? = 5) -> Bool {
            DesktopInput.acceptsHit(item, number: number, point: point, owner: owner,
                                    window: window, bounds: frame)
        }
        XCTAssertTrue(accepts(5))
        XCTAssertFalse(accepts(0))
        XCTAssertFalse(accepts(6))
        XCTAssertFalse(accepts(5, owner: 8))
        XCTAssertFalse(accepts(5, window: 6))
        XCTAssertFalse(accepts(5, owner: 8, window: nil))
        item[kCGWindowLayer as String] = 20
        XCTAssertFalse(accepts(5))
        item[kCGWindowLayer as String] = 0
        item[kCGWindowBounds as String] = frame.offsetBy(dx: 1, dy: 0).dictionaryRepresentation
        XCTAssertFalse(accepts(5))
        item[kCGWindowBounds as String] = frame.offsetBy(dx: 500, dy: 0).dictionaryRepresentation
        XCTAssertFalse(accepts(5, window: nil))
    }

    func testSwitchedCaptureNeedsOriginalAndBindingForSameWindowAndSelectionMode() {
        let frame = CGRect(x: 100, y: 60, width: 610, height: 860)
        let focus = DesktopInput.Foreground(name: "Editor", owner: 7, window: 11, frame: frame,
                                             element: AXUIElementCreateApplication(7))
        let sibling = DesktopInput.Foreground(name: "Editor", owner: 7, window: 12, frame: frame,
                                               element: focus.element)
        XCTAssertEqual(focus.currentMiss(nil), .currentUnavailable)
        XCTAssertEqual(focus.currentMiss(sibling), .currentMismatch)
        XCTAssertNil(focus.currentMiss(focus))
        for visible in [false, true] {
            var destination = focus
            destination.visibleSelection = visible
            var wrongMode = focus
            wrongMode.visibleSelection = !visible
            XCTAssertTrue(destination.matchesCapture(original: focus, bound: destination))
            XCTAssertFalse(destination.matchesCapture(original: nil, bound: destination))
            XCTAssertFalse(destination.matchesCapture(original: sibling, bound: destination))
            XCTAssertFalse(destination.matchesCapture(original: focus, bound: nil))
            XCTAssertFalse(destination.matchesCapture(original: focus, bound: sibling))
            XCTAssertFalse(destination.matchesCapture(original: focus, bound: wrongMode))
        }
    }

    func testExposedDocumentRejectsOcclusionAndNewSiblingWithoutFocusChange() {
        let display = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let frame = CGRect(x: 200, y: 80, width: 920, height: 800)
        let target = DesktopInput.Foreground(name: "Reader", owner: 7, window: 11, frame: frame,
                                              element: AXUIElementCreateApplication(7))
        func row(_ id: CGWindowID, _ owner: pid_t, _ rect: CGRect, layer: CGWindowLevel = 0) -> [String: Any] {
            [kCGWindowBounds as String: rect.dictionaryRepresentation, kCGWindowAlpha as String: 1.0,
             kCGWindowNumber as String: id, kCGWindowOwnerPID as String: owner,
             kCGWindowIsOnscreen as String: true, kCGWindowLayer as String: NSNumber(value: layer)]
        }
        let doc = row(11, 7, frame)
        let dock = row(12, 8, display, layer: CGWindowLevelForKey(.dockWindow))
        let panel = row(13, 8, frame, layer: CGWindowLevelForKey(.dockWindow))
        let other = row(14, 9, frame)
        let sibling = row(15, 7, CGRect(x: 1200, y: 80, width: 240, height: 240))
        func exposed(_ list: [[String: Any]], dockPID: pid_t? = 8) -> Bool {
            target.exposed(in: list, at: CGPoint(x: 260, y: 190), display: display, systemDock: dockPID)
        }
        XCTAssertTrue(exposed([doc, other]))
        XCTAssertTrue(exposed([dock, doc]))
        XCTAssertFalse(exposed([dock, doc], dockPID: nil))
        XCTAssertFalse(exposed([dock, dock, doc]))
        XCTAssertFalse(exposed([panel, doc]))
        XCTAssertFalse(exposed([other, doc]))
        XCTAssertFalse(exposed([[:], doc]))
        XCTAssertFalse(exposed([row(11, 7, frame.offsetBy(dx: 1, dy: 0))]))
        XCTAssertTrue(target.visibleInventory([dock, doc, other]))
        XCTAssertFalse(target.visibleInventory([doc, sibling]))
        XCTAssertFalse(target.visibleInventory([row(16, 7, frame)]))
    }

    func testSplitContactsStayLocalThroughLiftAndCancellation() {
        for firstOnImage in [true, false] {
            var route = SurfaceContacts()
            route.begin(added: 1, total: 1, onSurface: firstOnImage)
            XCTAssertEqual(route.single, firstOnImage)
            route.begin(added: 1, total: 2, onSurface: !firstOnImage)
            XCTAssertTrue(route.pair)
            XCTAssertFalse(route.single)
            route.end()
            XCTAssertFalse(route.single || route.pair)
            // A replacement contact while the other finger is down cannot restart input.
            route.begin(added: 1, total: 2, onSurface: true)
            XCTAssertFalse(route.single || route.pair)
            route.begin(added: 2, total: 2, onSurface: true)
            XCTAssertTrue(route.pair)
            route.cancel()
            XCTAssertFalse(route.single || route.pair)
            route.begin(added: 1, total: 1, onSurface: true)
            route.end()
            XCTAssertTrue(route.single, "A fresh single tap can complete on lift")
        }
    }

    func testOverlayOnlyAndThirdContactCannotMoveViewport() {
        var route = SurfaceContacts()
        route.begin(added: 2, total: 2, onSurface: false)
        XCTAssertFalse(route.single || route.pair)
        route.begin(added: 1, total: 1, onSurface: false)
        route.begin(added: 1, total: 2, onSurface: false)
        XCTAssertFalse(route.single || route.pair)
        route.begin(added: 2, total: 2, onSurface: true)
        XCTAssertTrue(route.pair)
        route.begin(added: 1, total: 3, onSurface: true)
        XCTAssertFalse(route.single || route.pair)
        route.end()
        XCTAssertFalse(route.single || route.pair)
        route.begin(added: 1, total: 1, onSurface: true)
        route.cancel()
        XCTAssertFalse(route.single || route.pair)
    }

    func testPanInsideLetterboxAndTrackpadEdges() throws {
        let bounds = CGSize(width: 414, height: 896)
        let content = CGSize(width: 1920, height: 1080)
        let motion = CGSize(width: -80, height: 90)
        XCTAssertEqual(Viewport(bounds: bounds, content: content, pan: motion).pan, .zero)
        let view = Viewport(bounds: bounds, content: content, zoom: 2, pan: motion)
        XCTAssertEqual(view.pan, motion)
        let center = try XCTUnwrap(view.pointer(nil))
        XCTAssertEqual(center, CGPoint(x: 207, y: 538))
        XCTAssertEqual(view.pointer(center, movingBy: CGPoint(x: 15, y: -7)), CGPoint(x: 222, y: 531))
        for sign: CGFloat in [-1, 1] {
            let edge = try XCTUnwrap(view.pointer(center, movingBy: CGPoint(x: 5000 * sign, y: 5000 * sign)))
            let point = try XCTUnwrap(view.normalized(edge))
            XCTAssertTrue(RemoteAction.click(point).valid(dragging: false))
            XCTAssertNil(view.normalized(CGPoint(x: 207, y: edge.y + sign)))
        }
        XCTAssertNil(Viewport(bounds: bounds, content: .zero).pointer(nil))
        XCTAssertNil(view.pointer(nil, movingBy: CGPoint(x: CGFloat.nan, y: 0)))
        let landscape = Viewport(bounds: CGSize(width: 896, height: 414),
                                 content: CGSize(width: 230, height: 408), zoom: 2, pan: motion)
        XCTAssertEqual(landscape.pan, motion)
        XCTAssertNil(landscape.normalized(.zero))
    }

    func testFitPanZoomAndLetterbox() {
        let bounds = CGSize(width: 400, height: 300)
        let display = CGSize(width: 1600, height: 900)
        let fit = Viewport(bounds: bounds, content: display)
        XCTAssertEqual(fit.image, CGRect(x: 0, y: 37.5, width: 400, height: 225))
        XCTAssertNil(fit.normalized(CGPoint(x: 10, y: 37)))
        XCTAssertNil(fit.normalized(CGPoint(x: 10, y: 263)))
        XCTAssertEqual(fit.normalized(CGPoint(x: 200, y: 150)), CGPoint(x: 0.5, y: 0.5))
        let enlarged = Viewport(bounds: bounds, content: display, zoom: 2, pan: CGSize(width: 2000, height: -1000))
        XCTAssertEqual(enlarged.pan, CGSize(width: 200, height: -75))
        XCTAssertEqual(enlarged.normalized(CGPoint(x: 200, y: 75)), CGPoint(x: 0.25, y: 0.5))
        XCTAssertNil(enlarged.normalized(CGPoint(x: -1, y: 10)))
        let portrait = Viewport(bounds: bounds, content: CGSize(width: 200, height: 300))
        XCTAssertNil(portrait.normalized(CGPoint(x: 99, y: 60)))
        XCTAssertEqual(portrait.normalized(CGPoint(x: 100, y: 60)), CGPoint(x: 0, y: 0.2))
        XCTAssertNil(Viewport(bounds: bounds, content: .zero).normalized(.zero))
    }

    func testZoomedMarginAndRefreshedTap() throws {
        let bounds = CGSize(width: 768, height: 213.5)
        let content = CGSize(width: 230, height: 408)
        let fit = Viewport(bounds: bounds, content: content)
        let moved = Viewport(bounds: bounds, content: content, zoom: 1.35, pan: CGSize(width: 0, height: -60))
        let key = CGPoint(x: 0.625, y: 0.525)
        func location(in view: Viewport) -> CGPoint {
            CGPoint(x: view.image.minX + view.image.width * key.x, y: view.image.minY + view.image.height * key.y)
        }
        for y in [0.65, 0.38] {
            XCTAssertNil(moved.normalized(CGPoint(x: bounds.width * 0.2, y: bounds.height * y)))
        }
        let fresh = try XCTUnwrap(moved.normalized(location(in: moved)))
        XCTAssertEqual(fresh.x, key.x, accuracy: 0.0001)
        XCTAssertEqual(fresh.y, key.y, accuracy: 0.0001)
        let stale = try XCTUnwrap(moved.normalized(location(in: fit)))
        XCTAssertGreaterThan(abs(stale.y - key.y), 0.1)
    }

    func testBoundedInput() throws {
        let invalid: [RemoteAction] = [.click(CGPoint(x: -0.01, y: 0)), .click(CGPoint(x: 1, y: 0)),
            .click(CGPoint(x: CGFloat.nan, y: 0)), .move(.zero), .end, .scroll(.zero, Int.min),
            .text(""), .text("tab\t"), .text(String(repeating: "x", count: 65))]
        for event in invalid { XCTAssertFalse(event.valid(dragging: false)) }
        let text = RemoteAction.text(String(repeating: "\\", count: 64))
        XCTAssertTrue(text.valid(dragging: false))
        XCTAssertFalse(text.valid(dragging: true))
        let packet = ControlPacket(stream: UUID(), grant: UUID(), sequence: 1, sent: Date(), action: text)
        XCTAssertLessThan(try JSONEncoder().encode(Message.input(packet)).count, 1024)
    }

    func testOutsideClickStillRequiresAValidPacketAndStableTarget() {
        let stream = UUID()
        let frame = CGRect(x: 0.2, y: 0.2, width: 0.5, height: 0.5)
        for failure in [InputFailure.outOfOrder, .unavailable, .late, .invalidAction, .outsideBounds] {
            let sink = RecordingInput()
            let session = ControlSession(stream: stream, sink: sink, selectedFrame: frame)
            var packet = ControlPacket(stream: stream, grant: session.id, sequence: 1,
                                       sent: Date(), action: .click(.zero))
            switch failure {
            case .outOfOrder:
                XCTAssertTrue(session.receive(packet))
                XCTAssertTrue(session.ignoredOutside)
            case .unavailable: sink.available = false
            case .late: break
            case .invalidAction:
                packet = ControlPacket(stream: stream, grant: session.id, sequence: 1,
                                        sent: Date(), action: .click(CGPoint(x: -1, y: 0)))
            default:
                sink.rejectNext = .outsideBounds
                packet = ControlPacket(stream: stream, grant: session.id, sequence: 1,
                                        sent: Date(), action: .click(CGPoint(x: 0.5, y: 0.5)))
            }
            XCTAssertFalse(session.receive(packet, now: Date().addingTimeInterval(failure == .late ? 2 : 0)))
            XCTAssertEqual(session.rejection, failure)
            XCTAssertFalse(session.active)
            XCTAssertTrue(sink.actions.isEmpty)
        }
    }

    func testPointerRefusalsRemainDistinct() {
        let frame = CGRect(x: 20, y: 20, width: 40, height: 40)
        let point = CGPoint(x: 40, y: 40)
        XCTAssertEqual(DesktopInput.windowFailure(number: 0, point: point, pinned: 1, frame: frame), .noWindow)
        XCTAssertEqual(DesktopInput.windowFailure(number: 2, point: point, pinned: 1, frame: frame), .otherWindow)
        XCTAssertEqual(DesktopInput.windowFailure(number: 2, point: .zero, pinned: 1, frame: frame), .outsideBounds)
        XCTAssertNil(DesktopInput.windowFailure(number: 1, point: point, pinned: 1, frame: frame))
        for cause: InputFailure in [.appLookup, .elementWindow, .unsafeElement, .systemLookup, .ownerMismatch, .elementMismatch] {
            let stream = UUID(), sink = RecordingInput()
            let session = ControlSession(stream: stream, sink: sink)
            sink.rejectNext = cause
            let packet = ControlPacket(stream: stream, grant: session.id, sequence: 1, sent: Date(), action: .click(.zero))
            XCTAssertFalse(session.receive(packet))
            XCTAssertFalse(session.receive(packet))
            XCTAssertEqual(session.rejection, cause)
            XCTAssertTrue(sink.actions.isEmpty)
        }
    }

    func testStaleOrInvalidGrantStopsExactlyOnce() {
        let stream = UUID()
        for issue in 0...6 {
            let sink = RecordingInput()
            let gate = ControlSession(stream: stream, sink: sink)
            let time = Date()
            XCTAssertTrue(gate.receive(ControlPacket(stream: stream, grant: gate.id, sequence: 1,
                                                      sent: time, action: .begin(.zero))))
            if issue == 4 { sink.available = false }
            XCTAssertFalse(gate.eligible(at: ContinuousClock.now.advanced(by: .seconds(2))))
            let next = ControlPacket(stream: issue == 0 ? UUID() : stream, grant: issue == 1 ? UUID() : gate.id,
                                     sequence: issue == 2 ? 1 : 2,
                                     sent: time.addingTimeInterval(issue == 3 ? -3 : issue == 5 ? 3 : 0),
                                     action: issue == 6 ? .click(.zero) : .move(.zero))
            XCTAssertFalse(gate.receive(next))
            let expected: [InputFailure] = [.wrongGrant, .wrongGrant, .outOfOrder, .late, .unavailable, .clockAhead, .invalidAction]
            XCTAssertEqual(gate.rejection, expected[issue])
            XCTAssertTrue(gate.releasedDrag)
            gate.stop()
            XCTAssertEqual(sink.releases, 1)
            XCTAssertEqual(sink.actions, [.begin(.zero)])
            XCTAssertFalse(gate.active)
        }
    }

    func testSafetyLossDuringDragRefusesDropAndReleasesOnce() {
        // Model both a failed eligibility check and a change detected by
        // the input sink after that check, before it commits the drop.
        for cause: InputFailure in [.locked, .secureInput, .takeover, .foreground, .elementMismatch, .permission] {
            for atDelivery in [false, true] {
                let stream = UUID(), sink = RecordingInput()
                let control = ControlSession(stream: stream, sink: sink)
                func packet(_ sequence: UInt64, _ action: RemoteAction) -> ControlPacket {
                    ControlPacket(stream: stream, grant: control.id, sequence: sequence, sent: .now, action: action)
                }
                XCTAssertTrue(control.receive(packet(1, .begin(.zero))))
                if atDelivery {
                    sink.rejectNext = cause
                } else {
                    sink.available = false
                    sink.failure = cause
                }
                let drop = packet(2, .drop(CGPoint(x: 0.4, y: 0.6)))
                XCTAssertFalse(control.receive(drop))
                XCTAssertFalse(control.active)
                XCTAssertTrue(control.releasedDrag)
                sink.available = true
                sink.failure = nil
                XCTAssertFalse(control.receive(drop))
                control.stop()
                XCTAssertEqual(control.rejection, cause)
                XCTAssertEqual(sink.actions, [.begin(.zero)])
                XCTAssertEqual(sink.releases, 1)
            }
        }
    }

    func testScratchBodyExcludesWindowControlsAndEdges() {
        XCTAssertTrue(DesktopInput.inScratchBody(CGPoint(x: 0.5, y: 0.5)))
        for point in [CGPoint(x: 0.6, y: 0.02), CGPoint(x: 0.9, y: 0.5), CGPoint(x: 0.5, y: 0.95)] {
            XCTAssertFalse(DesktopInput.inScratchBody(point))
        }
    }

    func testExpiredFrameDeadlineBlocksDeliveryBeforeTimerRuns() {
        let stream = UUID()
        let sink = RecordingInput()
        let control = ControlSession(stream: stream, sink: sink)
        let packet = ControlPacket(stream: stream, grant: control.id, sequence: 1, sent: Date(), action: .click(.zero))
        XCTAssertFalse(control.receive(packet, videoDeadline: .now.advanced(by: .milliseconds(-1))))
        XCTAssertTrue(sink.actions.isEmpty)
        XCTAssertFalse(control.active)
    }

    func testDropUsesLiftPointWithoutAnIntermediateMove() throws {
        let drag = DragRelease()
        let frame = CGRect(x: 242, y: 106, width: 610, height: 860)
        let start = CGPoint(x: 345, y: 227), end = CGPoint(x: 700, y: 300)
        let (down, initialUp) = try XCTUnwrap(DesktopInput.pointerEvents(window: 12345, frame: frame,
                                                                        at: start, dragging: false))
        let (move, up) = try XCTUnwrap(DesktopInput.pointerEvents(window: 12345, frame: frame,
                                                                 at: end, dragging: true))
        XCTAssertNil(DesktopInput.pointerEvents(window: 0, frame: frame, at: start, dragging: false))
        XCTAssertNil(DesktopInput.pointerEvents(window: 12345, frame: frame, at: .zero, dragging: true))
        var posted: [CGEvent] = []
        XCTAssertTrue(drag.post(.begin(.zero), event: { posted.append(down) },
                                release: { XCTFail("Released at the initial position") }))
        XCTAssertTrue(drag.post(.drop(CGPoint(x: 0.7, y: 0.3)), event: { posted.append(move) },
                                release: { posted.append(up) }))
        XCTAssertEqual(posted.map(\.type), [.leftMouseDown, .leftMouseDragged, .leftMouseUp])
        for event in posted + [initialUp] {
            let native = try XCTUnwrap(NSEvent(cgEvent: event))
            XCTAssertEqual(native.windowNumber, 12345)
            let first = event === down || event === initialUp
            XCTAssertEqual(native.locationInWindow, first ? CGPoint(x: 103, y: 739) : CGPoint(x: 458, y: 666))
        }
        XCTAssertFalse(drag.finish())
        XCTAssertFalse(drag.post(.drop(end), event: { XCTFail() }, release: { XCTFail() }))
    }

    func testStopReleasesLatestMousePositionOnceEvenAfterWatchdog() {
        let drag = DragRelease(timeout: 0.05)
        let duplicate = expectation(description: "No second release")
        duplicate.isInverted = true
        var ups = 0
        XCTAssertTrue(drag.post(.begin(.zero), event: {}, release: { XCTFail("Old position") }))
        XCTAssertTrue(drag.post(.move(.zero), event: {}, release: {
            ups += 1
            if ups > 1 { duplicate.fulfill() }
        }))
        XCTAssertTrue(drag.finish())
        XCTAssertFalse(drag.finish())
        XCTAssertEqual(ups, 1)
        wait(for: [duplicate], timeout: 0.12)
        XCTAssertFalse(drag.timedOut)
    }

    func testDragWatchdogReleasesLatestPositionOnce() {
        let drag = DragRelease(timeout: 0.05)
        let released = expectation(description: "Released on a separate queue")
        XCTAssertTrue(drag.post(.begin(.zero), event: {}, release: { XCTFail("Stale mouse-up") }))
        XCTAssertTrue(drag.post(.move(.zero), event: {}, release: { released.fulfill() }))
        wait(for: [released], timeout: 1)
        XCTAssertTrue(drag.timedOut)
        XCTAssertFalse(drag.finish())
        XCTAssertFalse(drag.post(.move(.zero), event: {}, release: {}))
    }

    func testDelayedActionAfterRegrantCannotReachNewWindow() {
        let stream = UUID()
        let first = RecordingInput()
        let old = ControlSession(stream: stream, sink: first)
        XCTAssertTrue(old.receive(ControlPacket(stream: stream, grant: old.id, sequence: 1,
                                                sent: Date(), action: .begin(.zero))))
        old.stop()
        let next = RecordingInput()
        let fresh = ControlSession(stream: stream, sink: next)
        XCTAssertFalse(fresh.receive(ControlPacket(stream: stream, grant: old.id, sequence: 1,
                                                   sent: Date(), action: .click(.zero))))
        XCTAssertEqual(first.releases, 1)
        XCTAssertTrue(next.actions.isEmpty)
        XCTAssertEqual(next.releases, 0)
        XCTAssertFalse(fresh.active)
    }
}
