import XCTest
import Vision

// During a switch the phone removes the old video before the next grant.
// Check one hierarchy snapshot so a new surface cannot escape a series of queries.
private let activeStream = NSPredicate(format: "identifier IN %@ OR label == %@",
                                       ["liveView", "waitingView", "streamSurface"], "Switching windows…")

final class CleanupTests: XCTestCase {
    func testTransitionRequiresCleanupButIdleAndReportDoNot() {
        for id in ["liveView", "waitingView", "streamSurface"] {
            XCTAssertTrue(activeStream.evaluate(with: ["identifier": id, "label": ""]))
        }
        XCTAssertTrue(activeStream.evaluate(with: ["identifier": "", "label": "Switching windows…"]))
        for id in ["authenticated", "viewOff", "controlReport"] {
            XCTAssertFalse(activeStream.evaluate(with: ["identifier": id, "label": ""]))
        }
    }
}

private extension XCTestCase {
    func launchForMeasurement(_ app: XCUIApplication) {
        continueAfterFailure = false
        if ProcessInfo.processInfo.environment["ORDINARY_DESKTOP"] == "1" {
            XCTAssertEqual(app.state, .notRunning)
        }
        app.launch()
        addTeardownBlock { [weak self] in
            // Limit emergency cleanup to the client launched by this test.
            // No coordinate fallback, alert handling or foreground takeover.
            guard (self?.testRun?.totalFailureCount ?? 0) > 0, app.state == .runningForeground,
                  !app.alerts.firstMatch.exists,
                  app.descendants(matching: .any).matching(activeStream).firstMatch.exists else { return }
            app.terminate()
            XCTAssertTrue(app.wait(for: .notRunning, timeout: 5))
        }
    }
}

private extension XCUIApplication {
    func openControls(swipe: Bool = false) {
        let handle = buttons["Controls"]
        XCTAssertTrue(state == .runningForeground && !alerts.firstMatch.exists)
        XCTAssertTrue(handle.waitForExistence(timeout: 3) && handle.isHittable)
        if swipe { handle.swipeUp() } else { handle.tap() }
        XCTAssertTrue(buttons["Done"].waitForExistence(timeout: 3))
    }

    func sendDraft(_ text: String, field: XCUIElement, check: () -> Void) {
        let app = self
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
        check()
        XCTAssertTrue(field.isHittable && app.textFields.count == 1)
        field.typeText(text)
        // The suggestion row can move the draft bar after typing.
        // Observe two matching layouts before the single Send tap.
        let send = app.buttons["sendDraft"]
        var previous: CGRect?
        for sample in 1...5 {
            check()
            XCTAssertTrue(field.value as? String == text)
            XCTAssertTrue(send.isEnabled && send.isHittable && send.label == "Send")
            let keyboard = app.keyboards.firstMatch.frame
            let bounds = send.frame
            XCTAssertTrue(bounds.width >= 44 && bounds.height >= 44 && app.frame.contains(bounds))
            XCTAssertTrue(keyboard.height > 0 && bounds.maxY <= keyboard.minY)
            if previous == bounds { break }
            if let previous { print("Draft button moved by \(bounds.minY - previous.minY) points.") }
            guard sample < 5 else { return XCTFail("Draft layout did not settle") }
            previous = bounds
        }
        send.tap()
    }

    func checkControls(next: String? = nil, keyboard: Bool) {
        openControls()
        if let next { XCTAssertTrue(buttons["Switch to " + next].isHittable) }
        XCTAssertEqual(buttons["Keyboard"].exists, keyboard)
        buttons["Done"].tap()
    }
}

// Calculator checks use window-only capture unless a separately selected
// cleared-display case explicitly requests a desktop session.
final class ViewingTests: XCTestCase {
    private var dockRotation: CGImagePropertyOrientation?
    func testWindowOnlyReconnect() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CHECK_SAVED"] == "1")
        continueAfterFailure = false
        let app = XCUIApplication()
        launchForMeasurement(app)
        let button = app.buttons["windowOnly"]
        XCTAssertTrue(button.waitForExistence(timeout: 8))
        XCTAssertEqual(app.state, .runningForeground)
        button.tap()
        XCTAssertTrue(app.staticTexts["authenticated"].waitForExistence(timeout: 12))
        XCTAssertTrue(app.staticTexts["viewOff"].exists)
        XCTAssertFalse(app.staticTexts["liveView"].exists)
        app.buttons["Disconnect"].tap()
        XCTAssertTrue(button.waitForExistence(timeout: 5))
    }

    // An operator restarts only the signed Mac host after each ready signal.
    // Explicitly reconnect on the physical phone without opening a scanner.
    func testThreeHostRestarts() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CHECK_RESTARTS"] == "1")
        continueAfterFailure = false
        let app = XCUIApplication()
        launchForMeasurement(app)
        let reconnect = app.buttons["windowOnly"]
        for cycle in 0...3 {
            XCTAssertTrue(reconnect.waitForExistence(timeout: 8))
            XCTAssertEqual(app.state, .runningForeground)
            XCTAssertFalse(app.alerts.firstMatch.exists)
            reconnect.tap()
            XCTAssertTrue(app.staticTexts["authenticated"].waitForExistence(timeout: 12))
            XCTAssertTrue(app.staticTexts["viewOff"].exists)
            XCTAssertFalse(app.staticTexts["Control on"].exists)
            XCTAssertFalse(app.otherElements["streamSurface"].exists)
            guard cycle < 3 else { break }
            print("Ready to restart the test host, cycle \(cycle + 1)")
            let back = app.buttons["Back"]
            XCTAssertTrue(back.waitForExistence(timeout: 90))
            XCTAssertFalse(app.otherElements["streamSurface"].exists)
            XCTAssertFalse(app.staticTexts["Control on"].exists)
            // Leave time for the operator to bring the same signed host back.
            Thread.sleep(forTimeInterval: 12)
            XCTAssertEqual(app.state, .runningForeground)
            XCTAssertFalse(app.alerts.firstMatch.exists)
            back.tap()
        }
        app.buttons["Disconnect"].tap()
        XCTAssertTrue(reconnect.waitForExistence(timeout: 5))
    }

    func testTwoResultsAndStop() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["CALCULATOR_ONLY"] == "1")
        continueAfterFailure = false
        let answers = try ["FIRST", "SECOND"].map { try XCTUnwrap(env[$0]) }
        XCTAssertTrue(answers.allSatisfy { $0.count == 3 && $0.allSatisfy(\.isNumber) })
        XCTAssertNotEqual(answers[0], answers[1])
        let app = XCUIApplication()
        launchForMeasurement(app)
        let reconnect = app.buttons["windowOnly"]
        XCTAssertTrue(reconnect.waitForExistence(timeout: 10))
        XCTAssertEqual(app.state, .runningForeground)
        reconnect.tap()
        let off = app.staticTexts["viewOff"]
        XCTAssertTrue(off.waitForExistence(timeout: 10))
        print("View-only client connected. Start Calculator-only sharing.")
        let live = app.staticTexts["liveView"]
        XCTAssertTrue(live.waitForExistence(timeout: 90))
        let surface = app.otherElements["streamSurface"]
        XCTAssertTrue(surface.waitForExistence(timeout: 5))
        XCTAssertTrue(live.label.contains("Calculator"))
        let baseline = try waitForKeypad(app)
        XCTAssertTrue(baseline.answers.isDisjoint(with: answers))
        var verified = 0
        for (index, answer) in answers.enumerated() {
            print("Ready for Calculator change \(index + 1)")
            let deadline = ContinuousClock.now.advanced(by: .seconds(60))
            var consecutive = 0
            repeat {
                guard app.state == .runningForeground else { return XCTFail("Lost foreground") }
                guard live.exists, live.label.contains("Calculator"), surface.exists else { break }
                let sample = try pixels(app)
                if index == 0 && sample.answers.contains(answers[1]) { break }
                consecutive = sample.keypad && sample.answers == [answer] ? consecutive + 1 : 0
                if consecutive < 2 { Thread.sleep(forTimeInterval: 0.35) }
            } while consecutive < 2 && ContinuousClock.now < deadline
            guard consecutive == 2 else { break }
            verified += 1
            print("Verified Calculator change \(index + 1)")
        }
        print("Stop sharing on the Mac.")
        XCTAssertTrue(off.waitForExistence(timeout: 60))
        XCTAssertFalse(live.exists)
        XCTAssertFalse(surface.exists)
        let cleared = try pixels(app)
        XCTAssertFalse(cleared.keypad)
        XCTAssertTrue(cleared.answers.isDisjoint(with: answers))
        XCTAssertEqual(verified, 2, "Missing or out-of-order results on phone")
    }

    func testDisconnectWhileLive() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["CHECK_DISCONNECT"] == "1")
        continueAfterFailure = false
        let answer = try XCTUnwrap(env["FIRST"])
        XCTAssertTrue(answer.count == 3 && answer.allSatisfy(\.isNumber))
        let app = XCUIApplication()
        launchForMeasurement(app)
        let reconnect = app.buttons["windowOnly"]
        XCTAssertTrue(reconnect.waitForExistence(timeout: 10))
        XCTAssertEqual(app.state, .runningForeground)
        reconnect.tap()
        XCTAssertTrue(app.staticTexts["viewOff"].waitForExistence(timeout: 10))
        let live = app.staticTexts["liveView"]
        XCTAssertTrue(live.waitForExistence(timeout: 90))
        XCTAssertTrue(live.label.contains("Calculator"))
        let frame = try pixels(app)
        XCTAssertTrue(app.otherElements["streamSurface"].exists)
        if env["CHECK_DENIAL"] == "1" {
            XCTAssertFalse(app.staticTexts["Control on"].exists)
            XCTAssertTrue(frame.answers == [answer])
            let key = try XCTUnwrap(frame.seven)
            XCTAssertEqual(app.state, .runningForeground)
            XCTAssertTrue(live.exists && live.label.contains("Calculator"))
            XCTAssertTrue(app.otherElements["streamSurface"].exists)
            XCTAssertFalse(app.alerts.firstMatch.exists)
            XCTAssertFalse(app.staticTexts["Control on"].exists)
            app.coordinate(withNormalizedOffset: CGVector(dx: key.x, dy: key.y)).tap()
            for _ in 0..<3 {
                Thread.sleep(forTimeInterval: 0.35)
                XCTAssertFalse(app.staticTexts["Control on"].exists)
                XCTAssertTrue(try pixels(app).answers == [answer])
            }
            print("View-only Calculator tap left the answer unchanged.")
        }
        XCTAssertEqual(app.state, .runningForeground)
        app.openControls()
        app.buttons["Disconnect"].tap()
        XCTAssertTrue(reconnect.waitForExistence(timeout: 5))
        XCTAssertFalse(live.exists)
        XCTAssertFalse(app.otherElements["streamSurface"].exists)
        let after = try pixels(app)
        XCTAssertFalse(after.keypad)
        XCTAssertFalse(after.answers.contains(answer))
        reconnect.tap()
        XCTAssertTrue(app.staticTexts["viewOff"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.otherElements["streamSurface"].exists)
        XCTAssertFalse(try pixels(app).keypad)
        app.buttons["Disconnect"].tap()
        XCTAssertTrue(reconnect.waitForExistence(timeout: 5))
        XCTAssertTrue(frame.keypad)
        XCTAssertTrue(frame.answers == [answer], "Unexpected Calculator answer")
    }

    // The operator must independently check the Mac window and result.
    // No grant, OS dialog or Mac-side action is handled by this test.
    func testOwnerGrantedCalculator() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["OWNER_CALCULATOR"] == "1")
        try calculate(display: false)
    }

    func testClearedDisplayCalculator() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CLEARED_DISPLAY_CALCULATOR"] == "1")
        try calculate(display: true)
    }

    func testApprovedWindowRoundTrip() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["WINDOW_ROUND_TRIP"] == "1")
        try calculate(display: true, roundTrip: true)
    }

    func testIntegratedDesktop() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["INTEGRATED_DESKTOP"] == "1")
        try calculate(display: true, roundTrip: true, integrated: true)
    }

    private func calculate(display: Bool, roundTrip: Bool = false, integrated: Bool = false) throws {
        continueAfterFailure = false
        let env = ProcessInfo.processInfo.environment
        if integrated {
            let x = try XCTUnwrap(Int(env["EDITOR_X"] ?? ""))
            let y = try XCTUnwrap(Int(env["EDITOR_Y"] ?? ""))
            XCTAssertTrue((120...1170).contains(x) && (40...180).contains(y))
        }
        if env["CHECK_FIT"] == "1" {
            guard !display && env["ZOOM_PAN"] == "1" else {
                return XCTFail("Fit requires the zoomed Calculator-only case")
            }
        }
        let swipe = env["CHECK_SWIPE"] == "1"
        let ordinary = env["ORDINARY_DESKTOP"] == "1"
        let dock = env["CHECK_DOCK"]
        let spaceReturn = ordinary && dock == "spaceReturn"
        let spaceDeparture = spaceReturn || (ordinary && dock == "spaceDeparture")
        let twoSpaces = dock == "everyday"
        let editorCapture = dock == "editorCapture"
        let guideCapture = dock == "guideCapture"
        let guide = twoSpaces || editorCapture || guideCapture
        let activeReading = dock == "activeReading"
        let readingReturn = dock == "readingReturn" || guide || activeReading
        let editorSave = dock == "editorSave"
        let editorDock = dock == "editorDock" || editorSave
        let continuity = dock == "continuity" || readingReturn || editorDock
        let exposed = env["CHECK_VISIBLE_WINDOW"] == "1"
        let dockReturn = ordinary && dock == "roundtrip"
        var scratchLine: String?
        if continuity {
            guard ordinary, !exposed, env["CHECK_INTERRUPTED_REPORT"] == nil,
                  let id = Int(env["SCRATCH_NUMBER"] ?? ""), (100...999).contains(id)
            else { return XCTFail("Use a dedicated editor return with a fresh three-digit number") }
            scratchLine = "boat \(id) is ready."
        }
        if exposed && !(ordinary && dock == "roundtrip") {
            return XCTFail("Visible selection requires a dedicated desktop round trip")
        }
        if ordinary {
            guard display && !roundTrip && (continuity || spaceDeparture || ["roundtrip", "handoff", "route", nil].contains(dock))
            else { return XCTFail("Expected an ordinary desktop workflow") }
        }
        let handoff = dock == "handoff"
        let disconnectLive = dock == "route" || handoff
        if let dock {
            guard continuity || spaceDeparture || ["inspect", "roundtrip", "editor", "route", "handoff"].contains(dock), display, !roundTrip,
                  env["CHECK_OUTSIDE"] == nil else { return XCTFail("Use a cleared desktop with no other scenarios") }
        }
        let desktopMiss = env["CHECK_OUTSIDE"] == "desktop"
        if desktopMiss && !ordinary { return XCTFail("This miss requires ordinary desktop control") }
        let miss = desktopMiss || env["CHECK_OUTSIDE"] == "1"
        let regrant = env["CHECK_REGRANT"] == "1"
        let refusal = env["CHECK_DESKTOP_REFUSAL"] == "1"
        let trackpad = env["CHECK_TRACKPAD"] == "1"
        let desktopAim = display && trackpad
        let viewport = env["CHECK_DESKTOP_VIEWPORT"] == "1"
        let rotate = env["CHECK_FITTED_ROTATION"] == "1"
        if rotate && !viewport { return XCTFail("Use rotation with the ordinary desktop viewport case") }
        if desktopAim || viewport {
            guard ordinary && dock == nil && !miss && !regrant && !(desktopAim && viewport)
                    && env["CHECK_INTERRUPTED_REPORT"] == nil else {
                return XCTFail("Use separate ordinary desktop calculations for Trackpad and viewport")
            }
        }
        var pinnedDesktopLabel: String?
        if (regrant || refusal) && (!ordinary || dock != nil || miss || desktopAim || viewport ||
                                    (regrant && refusal) || env["CHECK_INTERRUPTED_REPORT"] != nil) {
            return XCTFail("Use a standalone ordinary desktop calculation for each regrant case")
        }
        let switchToCalculator = dock == "editor" || dock == "route" || continuity || spaceDeparture
        if miss && (!display || roundTrip || dock != nil) { return XCTFail("Use the centered display Calculator only") }
        if swipe && (!roundTrip || integrated || !display) { return XCTFail("Use the two-window route") }
        let diagnostics = env["CHECK_DIAGNOSTICS"]
        if diagnostics != nil && display { return XCTFail("Use only the isolated Calculator window") }
        let oneUse = env["CHECK_ONE_USE"]
        if let oneUse {
            guard ordinary && display && (dock == nil || (dock == "editorDock" && oneUse == "control")),
                  !miss && !regrant && !refusal && !desktopAim && !viewport,
                  env["CHECK_INTERRUPTED_REPORT"] == nil, ["cancel", "view", "control"].contains(oneUse)
            else { return XCTFail("Use one-use Calculator or editorDock with control") }
        }
        let target = display ? "Main display" : "Calculator"
        let a = try XCTUnwrap(Int(env["FACTOR"] ?? ""))
        let b = try XCTUnwrap(Int(env["MULTIPLIER"] ?? ""))
        let digits = [a, b / 10, b % 10]
        XCTAssertTrue(digits.allSatisfy { (7...9).contains($0) })
        if regrant { XCTAssertNotEqual(a, 7, "Distinguish the new first digit from the denied taps") }
        if refusal { XCTAssertNotEqual(a * b, 623, "Use a distinct product before regrant") }
        if desktopAim { XCTAssertEqual(a, 7, "Use the leftmost key away from the original pointer") }
        var expected = String(a * b)
        let app = XCUIApplication()
        launchForMeasurement(app)
        let reconnect = app.buttons[display ? "Reconnect" : "windowOnly"]
        XCTAssertTrue(reconnect.waitForExistence(timeout: 10))
        if app.frame.width < app.frame.height {
            XCTAssertTrue(app.state == .runningForeground && !app.alerts.firstMatch.exists)
            XCUIDevice.shared.orientation = .landscapeLeft
        }
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
        XCTAssertEqual(app.state, .runningForeground)
        reconnect.tap()
        XCTAssertTrue(app.staticTexts["viewOff"].waitForExistence(timeout: 10))
        let live = app.staticTexts["liveView"]
        let surface = app.otherElements["streamSurface"]
        if let oneUse {
            let start = app.buttons["Start Viewing"]
            XCTAssertTrue(start.waitForExistence(timeout: 5) && start.isHittable)
            XCTAssertFalse(surface.exists || live.exists || app.alerts.firstMatch.exists)
            if oneUse == "cancel" {
                print("Unused approval visible. Cancel One Use on the Mac.")
                XCTAssertTrue(start.waitForNonExistence(timeout: 60))
                XCTAssertTrue(app.staticTexts["viewOff"].exists)
                XCTAssertFalse(surface.exists || live.exists || app.alerts.firstMatch.exists)
                app.buttons["Disconnect"].tap()
                XCTAssertTrue(reconnect.waitForExistence(timeout: 6))
                return
            }
            start.tap()
        }
        XCTAssertTrue(live.waitForExistence(timeout: 90))
        XCTAssertEqual(live.label, "Live · " + target)
        let enabled = app.staticTexts["Control on"]
        XCTAssertFalse(enabled.exists)
        XCTAssertTrue(surface.exists)
        func inspectCalculator(_ label: String) {
            guard env["CHECK_TRACKPAD"] == "1" || env["CHECK_FIT"] == "1",
                  !display, app.state == .runningForeground,
                  !app.alerts.firstMatch.exists, live.label == "Live · Calculator",
                  enabled.exists, surface.exists else { return }
            let evidence = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            evidence.name = label
            evidence.lifetime = .keepAlways
            add(evidence)
        }
        let initialSurface = surface.frame
        XCTAssertEqual(initialSurface.width, app.frame.width, accuracy: 1)
        XCTAssertEqual(initialSurface.height, app.frame.height, accuracy: 1)
        app.openControls(swipe: true)
        XCTAssertFalse(app.buttons["Keyboard"].exists || app.buttons["Trackpad"].exists)
        app.buttons["Done"].tap()
        if dock != nil {
            let includeEditor = handoff || guide || editorDock || activeReading
            _ = try dockCenters(app, controlled: false, editor: includeEditor)
            print(includeEditor ? "Three Dock icons located in view only." : "Both Dock icons located in view only.")
            if dock == "inspect" {
                app.openControls()
                app.buttons["Disconnect"].tap()
                XCTAssertTrue(reconnect.waitForExistence(timeout: 5))
                return
            }
        }
        let orientation = XCUIDevice.shared.orientation
        var portrait = false
        // Center the basic Calculator on the test display before reconnecting.
        // Both pinches are phone gestures. A grant resets the viewport to fit.
        func enlargeDesktop() {
            XCTAssertEqual(app.state, .runningForeground)
            XCTAssertFalse(app.alerts.firstMatch.exists)
            XCTAssertEqual(live.label, "Live · Main display")
            surface.pinch(withScale: 2.8, velocity: 1)
        }
        func verifySession() {
            XCTAssertTrue(enabled.exists && live.exists && live.label == "Live · " + target)
            XCTAssertEqual(app.state, .runningForeground)
            XCTAssertFalse(app.alerts.firstMatch.exists)
            if portrait {
                XCTAssertEqual(surface.frame, app.frame)
                XCTAssertEqual(surface.frame.width, initialSurface.height, accuracy: 1)
                XCTAssertEqual(surface.frame.height, initialSurface.width, accuracy: 1)
            } else { XCTAssertEqual(surface.frame, initialSurface) }
            XCTAssertEqual(XCUIDevice.shared.orientation, portrait ? .portrait : orientation)
            if let pinnedDesktopLabel {
                XCTAssertTrue(app.staticTexts["desktopControl"].exists &&
                              (live.value as? String)?.hasSuffix(" · " + pinnedDesktopLabel) == true)
            }
        }
        // Keep just the central keypad area for independent visual comparison.
        // The screen buffer can be portrait even with a landscape interface.
        func inspectCenter(_ label: String) throws {
            verifySession()
            let image = try XCTUnwrap(UIImage(data: XCUIScreen.main.screenshot().pngRepresentation)?.cgImage)
            verifySession()
            let side = CGFloat(min(image.width, image.height)) * (portrait ? 0.30 : 0.64)
            let rect = CGRect(x: (CGFloat(image.width) - side) / 2, y: (CGFloat(image.height) - side) / 2,
                              width: side, height: side)
            let patch = try XCTUnwrap(image.cropping(to: rect))
            let evidence = XCTAttachment(image: UIImage(cgImage: patch))
            evidence.name = label
            evidence.lifetime = .keepAlways
            add(evidence)
        }
        var seen = [String]()
        func checkOneUseDrawer() -> XCUIElement {
            app.openControls()
            let start = app.buttons["Start Desktop Control"]
            XCTAssertFalse(enabled.exists || app.buttons["Request Control"].exists)
            Thread.sleep(forTimeInterval: 12)
            XCTAssertTrue(live.exists && app.state == .runningForeground && !app.alerts.firstMatch.exists)
            XCTAssertFalse(enabled.exists || app.buttons["Request Control"].exists)
            return start
        }
        func checkCleanReconnect() {
            XCTAssertTrue(reconnect.isHittable)
            reconnect.tap()
            XCTAssertTrue(app.staticTexts["viewOff"].waitForExistence(timeout: 10))
            XCTAssertFalse(surface.exists || live.exists || enabled.exists || app.staticTexts["desktopControl"].exists)
            if oneUse != nil { XCTAssertFalse(app.buttons["Start Viewing"].waitForExistence(timeout: 2)) }
            XCTAssertEqual(app.state, .runningForeground)
            XCTAssertFalse(app.alerts.firstMatch.exists)
        }
        func disconnectAfterWindowCheck() throws {
            app.openControls()
            app.buttons["Disconnect"].tap()
            XCTAssertTrue(reconnect.waitForExistence(timeout: 6))
            XCTAssertFalse(surface.exists || live.exists || enabled.exists || app.staticTexts["desktopControl"].exists)
            XCTAssertEqual(app.state, .runningForeground)
            XCTAssertFalse(app.alerts.firstMatch.exists)
            app.buttons["Control report"].tap()
            XCTAssertTrue(try archivePhoneReport(app).elementsEqual(seen.suffix(2).reversed()))
            app.buttons["Done"].tap()
            if oneUse != nil {
                checkCleanReconnect()
                app.buttons["Disconnect"].tap()
                XCTAssertTrue(reconnect.waitForExistence(timeout: 6))
                XCTAssertTrue(app.buttons["Control report"].exists)
            }
        }
        func pinFreshDesktop() throws {
            let start = try XCTUnwrap(live.value as? String)
            let label = String(start.dropFirst("Sent 0 · ".count))
            XCTAssertTrue(!label.isEmpty && start == "Sent 0 · " + label && !seen.contains(label))
            seen.append(label)
            pinnedDesktopLabel = label
            verifySession()
            XCTAssertEqual(enabled.value as? String, "Acknowledged 0")
        }
        // Only the two idle editor-save waits can accept an extra grant.
        // Require the phone's exact cleared interval and settled action count.
        var recovery: String?
        func afterSave(_ count: Int) throws -> Int {
            guard twoSpaces else { return count }
            let old = try XCTUnwrap(pinnedDesktopLabel)
            XCTAssertTrue(enabled.waitForExistence(timeout: 6))
            if live.value as? String == "Sent \(count) · " + old { return count }
            let receipt = "recheck " + old + " handled=\(count)"
            guard recovery == nil, app.staticTexts["desktopControl"].value as? String == receipt else {
                XCTFail("Unexpected grant change during editor save")
                throw CocoaError(.userCancelled)
            }
            try pinFreshDesktop()
            recovery = receipt
            print("One cleared editor interval. Check the Mac recovery receipt.")
            return 0
        }
        func changedDesktop(from prior: String, selection: Bool = false) throws {
            let deadline = ContinuousClock.now.advanced(by: .seconds(15))
            while true {
                if selection, app.staticTexts["outsideTap"].exists {
                    return XCTFail("App selection was ignored. Check the Mac control report.")
                }
                if live.exists, let value = live.value as? String,
                   value.hasPrefix("Sent 0 · "), value != prior { break }
                guard ContinuousClock.now < deadline else { return XCTFail("No fresh desktop grant after transition") }
                Thread.sleep(forTimeInterval: 0.2)
            }
            if continuity || dockReturn || spaceDeparture { try pinFreshDesktop() }
        }
        enum DockItem: Int { case safari, calculator, editor, blankEditor }
        func selectApp(_ item: DockItem) throws {
            verifySession()
            let prior = try XCTUnwrap(live.value as? String)
            let point: CGPoint
            if item == .blankEditor || (readingReturn && item == .safari) {
                XCTAssertTrue(readingReturn)
                let departure = activeReading && item == .safari
                point = try exposedPatch(app, editor: item == .blankEditor, checkCover: guideCapture || departure,
                                         departure: departure,
                                         rotation: XCTUnwrap(dockRotation), check: verifySession)
            } else if let scratchLine, item == .editor, !twoSpaces, !editorDock {
                let before = try XCTUnwrap(pinnedDesktopLabel)
                XCTAssertEqual(prior, "Sent 5 · " + before)
                XCTAssertEqual(enabled.value as? String, "Acknowledged 5")
                point = try verifyText(scratchLine, app: app, surface: surface, enlarge: true,
                                       editorBacking: try XCTUnwrap(dockRotation), check: verifySession)
                let fit = app.frame.height / 1080
                XCTAssertTrue(editorRect(app.frame).insetBy(dx: 10, dy: 10).contains(point))
                XCTAssertLessThan(point.x, app.frame.midX + (800 - 960) * fit)
            } else if exposed && item == .safari {
                // Only the known article heading, above the front Calculator.
                // Selecting the window must not send a click into its page.
                XCTAssertTrue(app.staticTexts["desktopControl"].exists)
                point = try verifyText("The morning ferry", app: app, surface: surface, check: verifySession)
                let scale = app.frame.height / 1080
                let location = CGPoint(x: 960 + (point.x - app.frame.midX) / scale, y: point.y / scale)
                XCTAssertTrue(CGRect(x: 760, y: 191, width: 160, height: 80).contains(location))
                print("Exposed heading verified. Check the unchanged article after activation.")
            } else {
                let includeEditor = handoff || twoSpaces || editorDock
                let stable = try ReadingPixels.settledDock(count: includeEditor ? 3 : 2) {
                    verifySession()
                    XCTAssertEqual(live.value as? String, prior)
                    return try dockCenters(app, controlled: true, editor: includeEditor)
                }
                point = try XCTUnwrap(stable, "Dock moved between fresh readings")[item.rawValue]
            }
            verifySession()
            XCTAssertEqual(live.value as? String, prior)
            XCTAssertFalse(app.staticTexts["outsideTap"].exists, "Previous tap was ignored before app selection")
            app.coordinate(withNormalizedOffset: CGVector(dx: point.x / app.frame.width,
                                                          dy: point.y / app.frame.height)).tap()
            try changedDesktop(from: prior, selection: true)
            if handoff || exposed {
                // A counter reset alone is insufficient proof of a new grant.
                let old = prior.components(separatedBy: " · ")
                let new = try XCTUnwrap(live.value as? String).components(separatedBy: " · ")
                XCTAssertTrue(old.count == 2 && new.count == 2 && !old[1].isEmpty &&
                              !new[1].isEmpty && new[0] == "Sent 0" && old[1] != new[1])
            }
            XCTAssertTrue(app.staticTexts["desktopControl"].exists)
            verifySession()
        }
        func verifyArrival() throws {
            guard twoSpaces || activeReading else {
                try verifyText("Juniper Harbor", app: app, surface: surface, check: verifySession)
                return
            }
            let rotation = try XCTUnwrap(dockRotation), context = CIContext()
            var prior = [String: [CGPoint]]()
            for _ in 0..<6 {
                verifySession()
                XCTAssertFalse(app.textFields["remoteDraft"].exists || app.keyboards.firstMatch.exists)
                let image = try XCTUnwrap(UIImage(data: XCUIScreen.main.screenshot().pngRepresentation)?.cgImage)
                verifySession()
                let (page, punctuatedLink, _) = try readArticle(CIImage(cgImage: image).oriented(rotation),
                                                                context: context, screen: app.frame,
                                                                frame: surface.frame, shortStrokes: true)
                if punctuatedLink {
                    prior = [:]
                    continue
                }
                if ReadingPixels.stableArrival([prior, page]) { return }
                prior = page
            }
            XCTFail("No stable arrival heading on the fresh article frames")
        }
        if switchToCalculator {
            if activeReading {
                XCTAssertEqual(try confirmWindow(app, rect: editorRect(initialSurface), desktop: true), dockRotation)
                _ = try exposedPatch(app, editor: false, checkCover: true, departure: true,
                                     rotation: XCTUnwrap(dockRotation)) {
                    XCTAssertTrue(!enabled.exists && app.state == .runningForeground && !app.alerts.firstMatch.exists)
                }
                print("Covered article in view only. Verify blank editor and local article at the start.")
            } else if guide {
                XCTAssertEqual(try confirmWindow(app, rect: editorRect(initialSurface), desktop: true), dockRotation)
                try verifyText("Ferry guide", app: app, surface: surface) {
                    XCTAssertTrue(!enabled.exists && app.state == .runningForeground && !app.alerts.firstMatch.exists)
                }
                print("Guide and editor view only. Check blank editor in front and Calculator offscreen.")
            } else if readingReturn || spaceDeparture {
                try verifyText("The morning ferry", app: app, surface: surface) {
                    XCTAssertTrue(!enabled.exists && app.state == .runningForeground && !app.alerts.firstMatch.exists)
                }
                print(spaceDeparture ? "Article view only. Verify Calculator on the other Space." :
                      "Article view only. Verify three windows and grant desktop control.")
            } else {
                if continuity {
                    XCTAssertEqual(try confirmWindow(app, rect: editorRect(initialSurface), desktop: true), dockRotation)
                }
                if oneUse == nil { print("Editor view only. Verify empty scratch and grant desktop control.") }
            }
            if oneUse != nil {
                print("Editor view only. Check the blank scratch before the phone starts control.")
                let start = checkOneUseDrawer()
                XCTAssertTrue(start.isHittable)
                start.tap()
            }
            XCTAssertTrue(enabled.waitForExistence(timeout: 90))
            verifySession()
            XCTAssertTrue(app.staticTexts["desktopControl"].exists)
            if continuity || spaceDeparture { try pinFreshDesktop() }
            if activeReading {
                try selectApp(.safari)
                _ = try exposedPatch(app, editor: true, departure: true, rotation: XCTUnwrap(dockRotation),
                                     check: verifySession)
                print("Article uncovered. First command will scroll.")
            } else if guide {
                try selectApp(.safari)
                print("Guide selected. Check local file and single tab.")
                Thread.sleep(forTimeInterval: 10)
                try verifyText("Ferry guide", app: app, surface: surface, check: verifySession)
                if guideCapture {
                    // The heading was already visible. Require the newly exposed page beneath the editor.
                    _ = try exposedPatch(app, editor: true, rotation: XCTUnwrap(dockRotation), check: verifySession)
                    XCTAssertEqual(seen.count, 2)
                    XCTAssertEqual(enabled.value as? String, "Acknowledged 0")
                    XCTAssertTrue(live.value as? String == "Sent 0 · " + (try XCTUnwrap(pinnedDesktopLabel)))
                    try disconnectAfterWindowCheck()
                    return
                }
            }
            if twoSpaces {
                let link = try verifyText("Start reading", app: app, surface: surface, check: verifySession)
                let scale = initialSurface.height / 1080
                let desktop = CGPoint(x: 960 + (link.x - initialSurface.midX) / scale, y: link.y / scale)
                XCTAssertTrue(CGRect(x: 1100, y: 315, width: 235, height: 180).contains(desktop))
                let label = try XCTUnwrap(pinnedDesktopLabel)
                verifySession()
                XCTAssertTrue(live.value as? String == "Sent 0 · " + label && enabled.value as? String == "Acknowledged 0")
                app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: link.x, dy: link.y)).tap()
                try verifyText("The morning ferry", app: app, surface: surface, check: verifySession)
                XCTAssertTrue(live.value as? String == "Sent 1 · " + label && enabled.value as? String == "Acknowledged 1")
                print("Guide link verified. Check distinct article at zero.")
                Thread.sleep(forTimeInterval: 10)
            }
            if (readingReturn && !editorCapture) || spaceDeparture {
                try scrollAndLink(display: true, connected: app, dockRotation: XCTUnwrap(dockRotation),
                                  pinned: XCTUnwrap(pinnedDesktopLabel), preceding: twoSpaces ? 1 : 0,
                                  scrollFirst: activeReading)
                print(spaceDeparture ? "Arrival verified. Check before changing Spaces." :
                      "Arrival verified. Confirm article and exposed blank editor.")
                Thread.sleep(forTimeInterval: 12)
                try verifyArrival()
            }
            if readingReturn {
                try selectApp(.blankEditor)
                print("Editor selected. Check blank scratch, geometry and caret.")
                Thread.sleep(forTimeInterval: 12)
            }
            if continuity {
                XCTAssertEqual(try confirmWindow(app, rect: editorRect(initialSurface), desktop: true), dockRotation)
            }
            if !spaceDeparture {
                let number = continuity ? try XCTUnwrap(Int(env["SCRATCH_NUMBER"] ?? "")) : a * b
                if continuity { XCTAssertNotEqual(number, a * b) }
                try exerciseEditor(app, number: number, desktop: true, desktopGrant: pinnedDesktopLabel)
                print("Corrected editor text verified. Check the Mac.")
                Thread.sleep(forTimeInterval: continuity ? 45 : 8)
                if let scratchLine {
                    let handled = try afterSave(3)
                    try verifyText(scratchLine, app: app, surface: surface, enlarge: true,
                                   editorBacking: try XCTUnwrap(dockRotation), check: verifySession)
                    XCTAssertEqual(enabled.value as? String, "Acknowledged \(handled)")
                    if editorCapture || activeReading {
                        verifySession()
                        XCTAssertEqual(seen.count, 3)
                        XCTAssertEqual(live.value as? String, "Sent 3 · " + (try XCTUnwrap(pinnedDesktopLabel)))
                        try disconnectAfterWindowCheck()
                        return
                    }
                }
            }
            try selectApp(.calculator)
            print("New desktop picture. Check Calculator focus and zero.")
            Thread.sleep(forTimeInterval: 7)
        }
        if display { enlargeDesktop() }
        let viewOnly = try waitForKeypad(app)
        XCTAssertTrue(viewOnly.answers.isEmpty)
        let baseline = try XCTUnwrap(viewOnly.grid)
        if !switchToCalculator {
            XCTAssertFalse(enabled.exists)
            if display || diagnostics != nil {
                XCTAssertFalse(app.alerts.firstMatch.exists || app.buttons["Keyboard"].exists)
                XCTAssertEqual(app.state, .runningForeground)
                XCTAssertEqual(live.label, "Live · " + target)
                XCTAssertEqual(surface.frame, initialSurface)
                XCTAssertEqual(XCUIDevice.shared.orientation, orientation)
                XCTAssertFalse(enabled.exists)
                app.coordinate(withNormalizedOffset: CGVector(dx: baseline.origin.x, dy: baseline.origin.y)).tap()
                XCTAssertFalse(enabled.exists)
                let after = try XCTUnwrap(waitForKeypad(app).grid)
                XCTAssertEqual(after.origin.x, baseline.origin.x, accuracy: 0.005)
                XCTAssertEqual(after.origin.y, baseline.origin.y, accuracy: 0.005)
                print("View-only tap attempted. Verify zero on Mac before grant.")
            }
            print("View-only keypad verified. Waiting for the session grant.")
            if let oneUse {
                let start = checkOneUseDrawer()
                if oneUse == "view" {
                    XCTAssertFalse(start.exists)
                    XCTAssertTrue(app.staticTexts["One-use session · Viewing only"].exists)
                    app.buttons["Disconnect"].tap()
                    XCTAssertTrue(reconnect.waitForExistence(timeout: 6))
                    XCTAssertFalse(surface.exists || live.exists || enabled.exists)
                    return
                }
                XCTAssertTrue(start.isHittable)
                start.tap()
            }
            XCTAssertTrue(enabled.waitForExistence(timeout: 120))
            if (ordinary && !miss) || desktopMiss || dock == "roundtrip" || handoff {
                XCTAssertTrue(app.staticTexts["desktopControl"].exists)
            }
            if regrant {
                verifySession()
                let first = try XCTUnwrap(live.value as? String)
                XCTAssertTrue(first.hasPrefix("Sent 0 · ") && first.count > "Sent 0 · ".count)
                print("First desktop grant verified. Disable Control on the Mac, keep sharing.")
                let loss = app.staticTexts["controlLoss"]
                XCTAssertTrue(loss.waitForExistence(timeout: 60))
                func verifyDisabled() {
                    XCTAssertTrue(app.state == .runningForeground && !app.alerts.firstMatch.exists)
                    XCTAssertTrue(live.exists && live.label == "Live · Main display" && surface.exists)
                    XCTAssertTrue(surface.frame == initialSurface && XCUIDevice.shared.orientation == orientation)
                    XCTAssertFalse(enabled.exists || app.staticTexts["desktopControl"].exists)
                    XCTAssertTrue(loss.label == "Control was turned off on the Mac.")
                }
                verifyDisabled()
                enlargeDesktop()
                let grid = try XCTUnwrap(waitForKeypad(app).grid)
                XCTAssertEqual(grid.origin.x, baseline.origin.x, accuracy: 0.005)
                XCTAssertEqual(grid.origin.y, baseline.origin.y, accuracy: 0.005)
                verifyDisabled()
                app.coordinate(withNormalizedOffset: CGVector(dx: grid.origin.x, dy: grid.origin.y)).tap()
                XCTAssertTrue(try waitForKeypad(app).answers.isEmpty)
                verifyDisabled()
                app.openControls()
                XCTAssertFalse(app.buttons["Keyboard"].exists || app.buttons["Trackpad"].exists)
                XCTAssertTrue(app.buttons["Request Control"].isHittable)
                app.buttons["Request Control"].tap()
                XCTAssertTrue(app.staticTexts["Request sent. Waiting for Mac approval."].waitForExistence(timeout: 3))
                XCTAssertFalse(app.buttons["Request Control"].exists || enabled.exists)
                app.buttons["Done"].tap()
                verifyDisabled()
                print("Disabled tap and request verified. Check zero on Mac before regrant.")
                XCTAssertTrue(enabled.waitForExistence(timeout: 60))
                verifySession()
                XCTAssertTrue(app.staticTexts["desktopControl"].exists && !loss.exists)
                let next = try XCTUnwrap(live.value as? String)
                XCTAssertTrue(next.hasPrefix("Sent 0 · ") && next.count > "Sent 0 · ".count && next != first)
                pinnedDesktopLabel = String(next.dropFirst("Sent 0 · ".count))
            }
            if integrated { app.checkControls(next: "Safari", keyboard: false) }
            XCTAssertEqual(surface.frame, initialSurface)
            XCTAssertEqual(XCUIDevice.shared.orientation, orientation)
            if display { enlargeDesktop() }
        }
        if dockReturn { try pinFreshDesktop() }
        let startLabel = (live.value as? String)?.components(separatedBy: " · ").last
        if desktopAim || viewport || refusal {
            let label = try XCTUnwrap(startLabel)
            XCTAssertTrue(!label.isEmpty && live.value as? String == "Sent 0 · " + label)
            pinnedDesktopLabel = label
        }
        if regrant { XCTAssertTrue(pinnedDesktopLabel != nil && pinnedDesktopLabel == startLabel) }
        let initial = try waitForKeypad(app)
        XCTAssertTrue(initial.answers.isEmpty)
        let zoomed = !display && env["ZOOM_PAN"] == "1"
        var reference = try XCTUnwrap(initial.grid)
        if display {
            // The 54-point key pitch on this 1080-point desktop must be
            // observably larger than it would be at fit scale.
            XCTAssertGreaterThan(reference.dy * app.frame.height, initialSurface.height * 54 / 1080 * 1.1)
        } else { reference = baseline }
        if miss {
            // The operator verifies a clear strip of desktop to the left of Calculator.
            XCTAssertEqual(app.staticTexts["desktopControl"].exists, desktopMiss)
            verifySession()
            let stamp = try XCTUnwrap(live.value as? String)
            XCTAssertTrue(stamp.hasPrefix("Sent 0 · ") && stamp.count > "Sent 0 · ".count)
            if desktopMiss { pinnedDesktopLabel = String(stamp.dropFirst("Sent 0 · ".count)) }
            let x = reference.origin.x - 2 * reference.dx
            XCTAssertTrue((0.1...0.42).contains(x))
            app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: reference.origin.y)).tap()
            XCTAssertTrue(app.staticTexts["outsideTap"].waitForExistence(timeout: 3))
            XCTAssertEqual(app.staticTexts["outsideTap"].label,
                           desktopMiss ? "Tap an exposed window or an available Dock app." : "Outside the selected window")
            XCTAssertEqual(app.staticTexts["desktopControl"].exists, desktopMiss)
            verifySession()
            XCTAssertEqual(enabled.value as? String, "Acknowledged 1")
            XCTAssertEqual(live.value as? String, stamp.replacingOccurrences(of: "Sent 0", with: "Sent 1"))
            XCTAssertTrue(try waitForKeypad(app).answers.isEmpty)
            print("Outside tap ignored. Verify zero and focus on Mac.")
            Thread.sleep(forTimeInterval: 8)
        }
        if zoomed {
            verifySession()
            inspectCalculator("Fitted view")
            surface.pinch(withScale: 1.55, velocity: 0.8)
            let enlarged = try XCTUnwrap(pixels(app).grid)
            XCTAssertGreaterThan(enlarged.dx, baseline.dx * 1.10)
            XCTAssertGreaterThan(enlarged.dy, baseline.dy * 1.10)
            verifySession()
            let start = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.65))
            let end = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.38))
            // Stay left of the optically located first column throughout the pan.
            XCTAssertLessThan(start.screenPoint.x, app.frame.minX + app.frame.width * (enlarged.origin.x - enlarged.dx))
            start.press(forDuration: 0.05, thenDragTo: end)
            let moved = try XCTUnwrap(pixels(app).grid)
            XCTAssertLessThan(moved.origin.y, enlarged.origin.y - 0.015)
            XCTAssertEqual(moved.dx, enlarged.dx, accuracy: 0.003)
            XCTAssertEqual(moved.dy, enlarged.dy, accuracy: 0.005)
            inspectCalculator("Zoomed and panned")
            reference = moved
            print("Enlarged keypad and upward pan verified.")
        }
        if viewport {
            verifySession()
            app.openControls()
            XCTAssertTrue(app.buttons["Direct touch"].isSelected)
            XCTAssertFalse(app.buttons["Keyboard"].exists)
            app.buttons["Done"].tap()
            try inspectCenter("Desktop enlarged")
            // Repeat the original fast inward pinch across the overlay.
            surface.pinch(withScale: 0.25, velocity: -1)
            try inspectCenter("Desktop pinched out")
            enlargeDesktop()
            try inspectCenter("Desktop enlarged again")
            let before = try XCTUnwrap(waitForKeypad(app).grid)
            XCTAssertEqual(before.dx, reference.dx, accuracy: 0.003)
            XCTAssertEqual(before.dy, reference.dy, accuracy: 0.005)
            let key = before.point(column: 1, row: 0)
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: key.x, dy: key.y))
            verifySession()
            XCTAssertEqual(enabled.value as? String, "Acknowledged 0")
            // In the Calculator's tap-only mode a one-finger swipe moves
            // the viewport. This does not test parallel two-finger travel.
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -72)))
            try inspectCenter("Desktop after swipe")
            let moved = try XCTUnwrap(waitForKeypad(app).grid)
            // Move far enough that the old center would miss the target.
            XCTAssertLessThan(moved.origin.y, before.origin.y - max(0.02, before.dy / 2))
            XCTAssertEqual(moved.dx, before.dx, accuracy: 0.003)
            XCTAssertEqual(moved.dy, before.dy, accuracy: 0.005)
            verifySession()
            XCTAssertEqual(enabled.value as? String, "Acknowledged 0")
            reference = moved
            print("Desktop pan verified. Check zero on the Mac before input.")
            Thread.sleep(forTimeInterval: 9)
        }
        // Basic Calculator has four columns. Multiplication is next to 9.
        func fittedTap(_ column: Int, index: Int) throws {
            func locate() throws -> CGPoint {
                verifySession()
                let image = try XCTUnwrap(UIImage(data: XCUIScreen.main.screenshot().pngRepresentation)?.cgImage)
                verifySession()
                return try XCTUnwrap(CalculatorPixels.fittedKey(image, screen: app.frame.size, column: column))
            }
            let first = try locate()
            let fresh = try locate()
            XCTAssertLessThan(hypot((first.x - fresh.x) * app.frame.width,
                                    (first.y - fresh.y) * app.frame.height), 2)
            verifySession()
            XCTAssertTrue(enabled.value as? String == "Acknowledged \(index)" &&
                          live.value as? String == "Sent \(index) · " + (pinnedDesktopLabel ?? ""))
            app.coordinate(withNormalizedOffset: CGVector(dx: fresh.x, dy: fresh.y)).tap()
            let receipt = NSPredicate(format: "value == %@", "Acknowledged \(index + 1)")
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: receipt, object: enabled)],
                                          timeout: 3), .completed)
            try inspectCenter(portrait ? "Portrait fitted digit" : "Landscape fitted multiply")
            print("Fitted tap \(index + 1) acknowledged. Check Mac Calculator.")
            Thread.sleep(forTimeInterval: 9)
            verifySession()
        }
        let keys = [(a - 7, 0), (3, 0), (digits[1] - 7, 0), (digits[2] - 7, 0), (3, 3)]
        for (index, (column, row)) in keys.enumerated() {
            if viewport && index == 1 {
                verifySession()
                app.openControls(swipe: true)
                XCTAssertFalse(app.buttons["Keyboard"].exists)
                app.buttons["Fit"].tap()
                try inspectCenter("Desktop after Fit")
                if rotate {
                    try fittedTap(column, index: index)
                    continue
                }
                enlargeDesktop()
                verifySession()
                XCTAssertEqual(enabled.value as? String, "Acknowledged 1")
                reference = baseline
            }
            if rotate && index == 2 {
                verifySession()
                XCUIDevice.shared.orientation = .portrait
                portrait = true
                verifySession()
                app.checkControls(keyboard: false)
                try inspectCenter("Portrait fitted")
                try fittedTap(column, index: index)
                XCUIDevice.shared.orientation = orientation
                portrait = false
                verifySession()
                app.checkControls(keyboard: false)
                enlargeDesktop()
                reference = baseline
                continue
            }
            if zoomed && index == 1 {
                verifySession()
                if env["CHECK_FIT"] == "1" {
                    app.openControls()
                    inspectCalculator("Controls")
                    app.buttons["Fit"].tap()
                    let fitted = try XCTUnwrap(waitForKeypad(app).grid)
                    XCTAssertEqual(fitted.dx, baseline.dx, accuracy: 0.003)
                    XCTAssertEqual(fitted.dy, baseline.dy, accuracy: 0.005)
                    print("Zoomed tap complete. Fit restored the original scale.")
                } else {
                    surface.pinch(withScale: 0.5, velocity: -1)
                }
                reference = baseline
            }
            let grid = try XCTUnwrap(waitForKeypad(app).grid)
            XCTAssertEqual(grid.origin.x, reference.origin.x, accuracy: 0.005)
            XCTAssertEqual(grid.origin.y, reference.origin.y, accuracy: 0.005)
            XCTAssertEqual(grid.dx, reference.dx, accuracy: 0.003)
            XCTAssertEqual(grid.dy, reference.dy, accuracy: 0.005)
            let location = grid.point(column: column, row: row)
            let frame = app.frame
            let point = CGPoint(x: frame.minX + frame.width * location.x, y: frame.minY + frame.height * location.y)
            XCTAssertTrue(surface.frame.contains(point))
            verifySession()
            #if DEBUG
            XCTAssertEqual(enabled.value as? String, "Acknowledged \(index + (miss ? 1 : 0))")
            #endif
            if index == 0 && trackpad {
                guard !zoomed else { return XCTFail("Use a separate run for margin pan") }
                inspectCalculator("Fitted view")
                surface.twoFingerTap()
                verifySession()
                app.openControls()
                XCTAssertTrue(app.buttons["Direct touch"].isSelected)
                app.buttons["Trackpad"].tap()
                XCTAssertTrue(app.buttons["Trackpad"].isSelected)
                inspectCalculator("Trackpad drawer")
                app.buttons["Done"].tap()
                verifySession()
                if desktopAim { try inspectCenter("Ring before aiming") }
                // Slide left of Calculator. Only the relative pointer should hit the key.
                let start = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5))
                let delta = CGVector(dx: point.x - frame.midX, dy: point.y - frame.midY)
                let finish = start.withOffset(delta)
                XCTAssertLessThan(max(start.screenPoint.x, finish.screenPoint.x), frame.midX - frame.height * 0.30)
                start.press(forDuration: 0.06, thenDragTo: finish)
                verifySession()
                #if DEBUG
                XCTAssertEqual(enabled.value as? String, "Acknowledged 0")
                #endif
                inspectCalculator("Aimed trackpad")
                if desktopAim {
                    try inspectCenter("Ring after aiming")
                    print("Trackpad aimed. Verify zero before the phone taps.")
                    Thread.sleep(forTimeInterval: 9)
                    verifySession()
                    XCTAssertTrue(live.value as? String == "Sent 0 · " + (pinnedDesktopLabel ?? ""))
                }
                start.tap()
            } else {
                app.coordinate(withNormalizedOffset: CGVector(dx: location.x, dy: location.y)).tap()
            }
            #if DEBUG
            let acknowledged = NSPredicate(format: "value == %@", "Acknowledged \(index + (miss ? 2 : 1))")
            let receipt = XCTNSPredicateExpectation(predicate: acknowledged, object: enabled)
            XCTAssertEqual(XCTWaiter.wait(for: [receipt], timeout: 3), .completed)
            print("Host acknowledged tap \(index + 1)")
            #endif
            if index == 0 && trackpad {
                app.openControls()
                app.buttons["Direct touch"].tap()
                XCTAssertTrue(app.buttons["Direct touch"].isSelected)
                app.buttons["Done"].tap()
            }
        }
        print("Check Mac Calculator independently.")
        func verifyAnswer(_ answer: String) throws {
            let deadline = ContinuousClock.now.advanced(by: .seconds(15))
            var matches = 0
            repeat {
                XCTAssertTrue(enabled.exists && live.exists)
                let frame = try pixels(app, requireGrid: true)
                matches = frame.grid != nil && frame.keypad && frame.answers == [answer] ? matches + 1 : 0
                if matches == 2 { break }
                Thread.sleep(forTimeInterval: 0.35)
            } while ContinuousClock.now < deadline
            XCTAssertEqual(matches, 2)
        }
        try verifyAnswer(expected)
        if let scratchLine {
            verifySession()
            print("Calculator result verified. Check Mac before returning to scratch.")
            Thread.sleep(forTimeInterval: 10)
            verifySession()
            app.openControls()
            app.buttons["Fit"].tap()
            try selectApp(.editor)
            let grant = try XCTUnwrap(pinnedDesktopLabel)
            func checkLine(_ line: String) throws -> CGPoint {
                try verifyText(line, app: app, surface: surface, enlarge: true,
                               editorBacking: try XCTUnwrap(dockRotation), check: verifySession)
            }
            _ = try checkLine(scratchLine)
            print("Editor restored. Check original window, text and caret.")
            Thread.sleep(forTimeInterval: 15)
            _ = try checkLine(scratchLine)
            verifySession()
            XCTAssertEqual(live.value as? String, "Sent 0 · " + grant)
            XCTAssertEqual(enabled.value as? String, "Acknowledged 0")
            if editorDock && !editorSave {
                XCTAssertEqual(seen.count, 3)
                try disconnectAfterWindowCheck()
                return
            }
            try exerciseEditor(app, number: a * b, totalOnly: true, desktop: true, desktopGrant: grant)
            let first = try checkLine(scratchLine), second = try checkLine("total " + expected)
            XCTAssertLessThan(first.y, second.y)
            verifySession()
            XCTAssertEqual(live.value as? String, "Sent 2 · " + grant)
            if !readingReturn && !editorSave {
                print("Editor return complete. Verify both lines and Stop sharing.")
                XCTAssertTrue(app.staticTexts["viewOff"].waitForExistence(timeout: 45))
                XCTAssertFalse(surface.exists || live.exists || enabled.exists || app.staticTexts["desktopControl"].exists)
                app.buttons["Disconnect"].tap()
                XCTAssertTrue(reconnect.waitForExistence(timeout: 6))
                app.buttons["Control report"].tap()
                XCTAssertEqual(try archivePhoneReport(app), [grant])
                XCTAssertTrue(app.staticTexts["controlReport"].label.contains("peer stopped trigger=none actions=2 handled=2 keyboard=2 "))
                app.buttons["Done"].tap()
                return
            }
            print(editorSave ? "Editor return complete. Check both lines and save before disconnect." :
                  "Editor return complete. Check both lines and save before title drag.")
            Thread.sleep(forTimeInterval: 45)
            let settled = try afterSave(2)
            let beforeDrag = "Sent \(settled) · " + (try XCTUnwrap(pinnedDesktopLabel))
            let rect = editorRect(initialSurface), fit = rect.width / 610
            XCTAssertEqual(try confirmWindow(app, rect: rect, desktop: true), dockRotation)
            let before = try checkLine(scratchLine)
            if editorSave {
                let total = try checkLine("total " + expected)
                XCTAssertLessThan(before.y, total.y)
                XCTAssertEqual(seen.count, 3)
            }
            verifySession()
            XCTAssertEqual(live.value as? String, beforeDrag)
            XCTAssertEqual(enabled.value as? String, "Acknowledged \(settled)")
            if editorSave {
                try disconnectAfterWindowCheck()
                return
            }
            let title = app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: rect.minX + 0.64 * rect.width, dy: rect.minY + 16 * fit))
            let dx = -100 * fit
            title.press(forDuration: 0.6, thenDragTo: title.withOffset(CGVector(dx: dx, dy: 0)),
                        withVelocity: .slow, thenHoldForDuration: 0.05)
            try changedDesktop(from: beforeDrag)
            XCTAssertEqual(try confirmWindow(app, rect: rect.offsetBy(dx: dx, dy: 0), desktop: true), dockRotation)
            let after = try verifyText(scratchLine, app: app, surface: surface, enlarge: true, check: verifySession)
            XCTAssertEqual(after.x - before.x, dx, accuracy: 3)
            XCTAssertEqual(after.y, before.y, accuracy: 3)
            print("Window moved left. Verify position, release and exposed arrival page.")
            Thread.sleep(forTimeInterval: 12)
            if twoSpaces {
                try selectApp(.calculator)
                print("Calculator revisited. Check original result and third Space change.")
                Thread.sleep(forTimeInterval: 10)
                verifySession()
                enlargeDesktop()
                try verifyAnswer(expected)
                verifySession()
                XCTAssertEqual(enabled.value as? String, "Acknowledged 0")
                app.openControls()
                app.buttons["Fit"].tap()
                try selectApp(.editor)
                print("Moved editor restored. Check fourth Space change and both lines.")
                Thread.sleep(forTimeInterval: 12)
                verifySession()
                XCTAssertEqual(try confirmWindow(app, rect: rect.offsetBy(dx: dx, dy: 0), desktop: true), dockRotation)
                try verifyText(scratchLine, app: app, surface: surface, enlarge: true, check: verifySession)
                try verifyText("total " + expected, app: app, surface: surface, enlarge: true, check: verifySession)
            }
        }
        if spaceReturn {
            verifySession()
            XCTAssertEqual(seen.count, 2)
            XCTAssertEqual(enabled.value as? String, "Acknowledged 5")
            print("Calculation verified. Check the new Space before returning.")
            Thread.sleep(forTimeInterval: 10)
            verifySession()
            app.openControls()
            app.buttons["Fit"].tap()
        }
        if readingReturn || spaceReturn {
            try selectApp(.safari)
            print("Article selected. Check arrival unchanged.")
            Thread.sleep(forTimeInterval: 10)
            try verifyArrival()
            let point = try verifyText("Return to Cedar Island", app: app, surface: surface,
                                       enlarge: true, check: verifySession)
            let fit = editorRect(initialSurface).width / 610
            let location = CGPoint(x: 960 + (point.x - initialSurface.midX) / fit, y: point.y / fit)
            XCTAssertTrue(CGRect(x: 510, y: 305, width: 390, height: 265).contains(location))
            verifySession()
            let final = try XCTUnwrap(pinnedDesktopLabel)
            XCTAssertEqual(live.value as? String, "Sent 0 · " + final)
            XCTAssertEqual(enabled.value as? String, "Acknowledged 0")
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: point.x, dy: point.y)).tap()
            try verifyText("The morning ferry", app: app, surface: surface, check: verifySession)
            XCTAssertEqual(live.value as? String, "Sent 1 · " + final)
            XCTAssertEqual(enabled.value as? String, "Acknowledged 1")
            print("Departure restored. Check article at zero.")
        }
        if dock == "roundtrip" || disconnectLive {
            print("Calculator verified twice. Check the Mac before switching.")
            Thread.sleep(forTimeInterval: 7)
            app.openControls()
            app.buttons["Fit"].tap()
            try selectApp(.safari)
            print("New desktop picture. Check browser focus.")
            if dockReturn { Thread.sleep(forTimeInterval: 8) }
            try scrollAndLink(display: true, connected: app, dockRotation: try XCTUnwrap(dockRotation),
                              pinned: pinnedDesktopLabel)
            print("Phone verified the link twice. Check arrival on the Mac.")
            Thread.sleep(forTimeInterval: 8)
            if handoff {
                try selectApp(.editor)
                let identity = try XCTUnwrap(live.value as? String)
                let fit = initialSurface.height / 1080
                let rect = CGRect(x: initialSurface.midX + (336 - 960) * fit, y: initialSurface.minY + 77 * fit,
                                  width: 610 * fit, height: 860 * fit)
                func checkEditor() throws {
                    verifySession()
                    XCTAssertTrue(app.staticTexts["desktopControl"].exists && identity.hasPrefix("Sent 0 · "))
                    XCTAssertEqual(live.value as? String, identity)
                    XCTAssertEqual(enabled.value as? String, "Acknowledged 0")
                    XCTAssertTrue(initialSurface.contains(rect))
                    try confirmWindow(app, rect: rect, desktop: true)
                }
                try checkEditor()
                print("Blank editor after browser. Check Mac focus and scratch bounds.")
                Thread.sleep(forTimeInterval: 12)
                try checkEditor()
                try exerciseEditor(app, number: a * b, desktop: true)
                print("Corrected editor text verified. Check Mac before the Dock switch.")
                Thread.sleep(forTimeInterval: 8)
            }
            try selectApp(.calculator)
            enlargeDesktop()
            _ = try waitForKeypad(app)
            try verifyAnswer(expected)
            print("Calculator restored. Check Mac before a fresh tap.")
            Thread.sleep(forTimeInterval: 7)
            for (index, column) in [0, 2, 1].enumerated() {
                let grid = try XCTUnwrap(waitForKeypad(app).grid)
                let point = grid.point(column: column, row: 0)
                verifySession()
                XCTAssertEqual(enabled.value as? String, "Acknowledged \(index)")
                app.coordinate(withNormalizedOffset: CGVector(dx: point.x, dy: point.y)).tap()
                let ack = NSPredicate(format: "value == %@", "Acknowledged \(index + 1)")
                let receipt = XCTNSPredicateExpectation(predicate: ack, object: enabled)
                XCTAssertEqual(XCTWaiter.wait(for: [receipt], timeout: 4), .completed)
            }
            try verifyAnswer("798")
            if dock == "roundtrip" {
                print("Check digits 798 and Disable Control.")
                XCTAssertTrue(app.staticTexts["controlLoss"].waitForExistence(timeout: 35))
                XCTAssertEqual(app.staticTexts["controlLoss"].label, "Control was turned off on the Mac.")
                XCTAssertFalse(enabled.exists || app.staticTexts["desktopControl"].exists)
            } else {
                print("Check digits 798 before live disconnect.")
                XCTAssertTrue(app.staticTexts["desktopControl"].exists)
            }
        }
        if swipe {
            print("Phone verified first result twice. Check Mac before the sixth tap.")
            Thread.sleep(forTimeInterval: 8)
            func tapDigit(_ column: Int, receipt: Int) throws {
                verifySession()
                let grid = try XCTUnwrap(waitForKeypad(app).grid)
                XCTAssertEqual(grid.dx, initialGrid.dx, accuracy: 0.004)
                XCTAssertEqual(grid.dy, initialGrid.dy, accuracy: 0.008)
                let p = grid.point(column: column, row: 0)
                verifySession()
                app.coordinate(withNormalizedOffset: CGVector(dx: p.x, dy: p.y)).tap()
                let ack = NSPredicate(format: "value == %@", "Acknowledged \(receipt)")
                let received = XCTNSPredicateExpectation(predicate: ack, object: enabled)
                XCTAssertEqual(XCTWaiter.wait(for: [received], timeout: 3), .completed)
            }
            let initialGrid = try XCTUnwrap(initial.grid)
            try tapDigit(0, receipt: 6)
            let identity = try XCTUnwrap(live.value as? String)
            XCTAssertTrue(identity.hasPrefix("Sent 6 · "))
            func checkContinuity() {
                verifySession()
                XCTAssertEqual(enabled.value as? String, "Acknowledged 6")
                XCTAssertTrue(live.value as? String == identity)
            }
            checkContinuity()
            surface.pinch(withScale: 0.25, velocity: -1)
            checkContinuity()
            app.openControls()
            XCTAssertTrue(app.buttons["Switch to TextEdit"].isHittable)
            XCTAssertFalse(app.buttons["Keyboard"].exists)
            app.buttons["Fit"].tap()
            checkContinuity()
            let center = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            center.press(forDuration: 0.05, thenDragTo: center.withOffset(CGVector(dx: 0, dy: -32)))
            checkContinuity()
            enlargeDesktop()
            let before = try XCTUnwrap(waitForKeypad(app).grid)
            let key = before.point(column: 1, row: 0)
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: key.x, dy: key.y))
            checkContinuity()
            start.press(forDuration: 0.55)
            checkContinuity()
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -36)))
            checkContinuity()
            let after = try XCTUnwrap(waitForKeypad(app).grid)
            XCTAssertLessThan(after.origin.y, before.origin.y - 0.02)
            XCTAssertEqual(after.dx, before.dx, accuracy: 0.003)
            XCTAssertEqual(after.dy, before.dy, accuracy: 0.005)
            app.checkControls(next: "TextEdit", keyboard: false)
            checkContinuity()
            print("Phone verified local pan with six receipts on same grant. Check digit 7 on Mac.")
            Thread.sleep(forTimeInterval: 8)
            try tapDigit(2, receipt: 7)
            XCTAssertTrue((live.value as? String) == identity.replacingOccurrences(of: "Sent 6", with: "Sent 7"))
            // Recenter the readout inside the verified crop before OCR.
            app.openControls()
            app.buttons["Fit"].tap()
            verifySession()
            enlargeDesktop()
            _ = try waitForKeypad(app)
            try tapDigit(1, receipt: 8)
            expected = "798"
            try verifyAnswer(expected)
        }
        let loss = app.staticTexts["controlLoss"]
        if diagnostics == "refusal" || refusal {
            print("Phone verified the answer twice. Check Mac before the readout tap.")
            Thread.sleep(forTimeInterval: 10)
            func readout() throws -> CGPoint {
                verifySession()
                let frame = try pixels(app, requireGrid: true)
                XCTAssertEqual(frame.answers, [expected])
                let point = try XCTUnwrap(frame.readout)
                verifySession()
                XCTAssertEqual(enabled.value as? String, "Acknowledged 5")
                return point
            }
            let first = try readout()
            let result = try readout()
            XCTAssertLessThan(hypot((result.x - first.x) * app.frame.width,
                                    (result.y - first.y) * app.frame.height), 3)
            // Both Calculator modes permit only verified button presses.
            app.coordinate(withNormalizedOffset: CGVector(dx: result.x, dy: result.y)).tap()
            XCTAssertTrue(loss.waitForExistence(timeout: 5))
            XCTAssertFalse(enabled.exists || app.staticTexts["desktopControl"].exists)
            XCTAssertTrue(["That action isn’t allowed here.", "The Mac couldn’t verify the click target."].contains(loss.label))
            XCTAssertEqual(live.label, "Live · " + target)
            if refusal { enlargeDesktop() }
            XCTAssertEqual(try waitForKeypad(app).answers, [expected])
            XCTAssertTrue(loss.exists && !enabled.exists)
            app.openControls()
            XCTAssertFalse(app.buttons["Trackpad"].exists)
            XCTAssertTrue(app.staticTexts["Someone at the Mac must approve."].exists)
            app.buttons["Request Control"].tap()
            XCTAssertTrue(app.staticTexts["Request sent. Waiting for Mac approval."].waitForExistence(timeout: 3))
            XCTAssertFalse(app.buttons["Request Control"].exists || enabled.exists)
            XCTAssertEqual(live.label, "Live · " + target)
            app.buttons["Done"].tap()
            print("Phone confirmed refusal. Verify unchanged Mac before a new grant.")
            XCTAssertTrue(enabled.waitForExistence(timeout: 75))
            XCTAssertFalse(loss.exists)
            if refusal {
                let new = try XCTUnwrap(live.value as? String)
                let prefix = "Sent 0 · "
                let label = String(new.dropFirst(prefix.count))
                XCTAssertTrue(new.hasPrefix(prefix) && !label.isEmpty && label != startLabel)
                pinnedDesktopLabel = label
                verifySession()
                enlargeDesktop()
                try verifyAnswer(expected)
            }
            // New grant, new receipt numbers. 7 × 89 = 623.
            for (index, key) in [(0, 0), (3, 0), (1, 0), (2, 0), (3, 3)].enumerated() {
                verifySession()
                let grid = try XCTUnwrap(waitForKeypad(app).grid)
                XCTAssertEqual(grid.origin.x, baseline.origin.x, accuracy: 0.005)
                XCTAssertEqual(grid.origin.y, baseline.origin.y, accuracy: 0.005)
                XCTAssertEqual(grid.dx, baseline.dx, accuracy: 0.003)
                XCTAssertEqual(grid.dy, baseline.dy, accuracy: 0.005)
                let keyPoint = grid.point(column: key.0, row: key.1)
                verifySession()
                XCTAssertEqual(enabled.value as? String, "Acknowledged \(index)")
                app.coordinate(withNormalizedOffset: CGVector(dx: keyPoint.x, dy: keyPoint.y)).tap()
                let ack = NSPredicate(format: "value == %@", "Acknowledged \(index + 1)")
                let receipt = XCTNSPredicateExpectation(predicate: ack, object: enabled)
                XCTAssertEqual(XCTWaiter.wait(for: [receipt], timeout: 3), .completed)
            }
            try verifyAnswer("623")
            if refusal { expected = "623" }
        }
        if diagnostics != nil {
            print("Phone verified the calculation. Check Mac then Disable Control.")
            XCTAssertTrue(loss.waitForExistence(timeout: 45))
            XCTAssertEqual(loss.label, "Control was turned off on the Mac.")
            XCTAssertFalse(enabled.exists)
            XCTAssertEqual(live.label, "Live · Calculator")
        }
        if roundTrip {
            func change(to name: String, returningTo other: String) {
                verifySession()
                app.openControls()
                let button = app.buttons["Switch to " + name]
                XCTAssertTrue(button.isHittable)
                button.tap()
                XCTAssertTrue(enabled.waitForExistence(timeout: 12))
                XCTAssertTrue(app.buttons["Controls"].waitForExistence(timeout: 12))
                app.openControls()
                XCTAssertTrue(app.buttons["Switch to " + other].isHittable)
                XCTAssertFalse(button.exists)
                app.buttons["Done"].tap()
                verifySession()
                #if DEBUG
                XCTAssertEqual(enabled.value as? String, "Acknowledged 0")
                #endif
                print("Switched to " + name + " with a fresh grant.")
            }
            print("Phone verified calculation twice. Check Mac before the switch.")
            Thread.sleep(forTimeInterval: 6)
            if integrated {
                change(to: "Safari", returningTo: "TextEdit")
                try scrollAndLink(display: true, connected: app)
                print("Reading arrival verified twice. Check Mac before editor.")
                Thread.sleep(forTimeInterval: 7)
            }
            change(to: "TextEdit", returningTo: "Calculator")
            XCTAssertFalse(try pixels(app).keypad)
            if integrated {
                try exerciseEditor(app, number: try XCTUnwrap(Int(expected)), integrated: true)
            } else {
                try exerciseEditor(app, number: try XCTUnwrap(Int(expected)), totalOnly: true)
                try verifyText("total " + expected, app: app, surface: surface, enlarge: true, check: verifySession)
            }
            print("Phone verified editor twice. Check Mac before the return.")
            Thread.sleep(forTimeInterval: 6)
            change(to: "Calculator", returningTo: integrated ? "Safari" : "TextEdit")
            enlargeDesktop()
            try verifyAnswer(expected)
        }
        if integrated || disconnectLive || readingReturn || spaceDeparture {
            if twoSpaces {
                verifySession()
                XCTAssertEqual(seen.count, recovery == nil ? 9 : 10)
                XCTAssertEqual(enabled.value as? String, "Acknowledged 1")
            } else if spaceReturn {
                verifySession()
                XCTAssertEqual(seen.count, 3)
                XCTAssertEqual(enabled.value as? String, "Acknowledged 1")
            } else if spaceDeparture {
                verifySession()
                XCTAssertEqual(seen.count, 2)
                XCTAssertEqual(enabled.value as? String, "Acknowledged 5")
                print("Calculation verified. Check the new Space before disconnect.")
            } else { print("Phone verified the return. Check Mac before disconnect.") }
            Thread.sleep(forTimeInterval: 7)
            verifySession()
            app.openControls()
            app.buttons["Disconnect"].tap()
            XCTAssertTrue(reconnect.waitForExistence(timeout: 6))
            XCTAssertFalse(surface.exists || live.exists || enabled.exists || app.staticTexts["desktopControl"].exists)
            XCTAssertEqual(app.state, .runningForeground)
            XCTAssertFalse(app.alerts.firstMatch.exists)
            reconnect.tap()
            XCTAssertTrue(app.staticTexts["authenticated"].waitForExistence(timeout: 10))
            XCTAssertTrue(app.staticTexts["viewOff"].exists)
            XCTAssertFalse(surface.exists || live.exists || enabled.exists || app.buttons["Keyboard"].exists)
            XCTAssertFalse(app.staticTexts["desktopControl"].exists)
            if disconnectLive || spaceDeparture || twoSpaces {
                let cleared = try pixels(app)
                XCTAssertFalse(cleared.keypad || cleared.answers.contains("798") || cleared.answers.contains(expected))
            }
            print("Phone reauthenticated with no inherited view or control.")
            Thread.sleep(forTimeInterval: 6)
            XCTAssertFalse(surface.exists || live.exists || enabled.exists)
            XCTAssertEqual(app.state, .runningForeground)
            XCTAssertFalse(app.alerts.firstMatch.exists)
            app.buttons["Disconnect"].tap()
            XCTAssertTrue(reconnect.waitForExistence(timeout: 5))
            if readingReturn || spaceDeparture {
                let count = spaceDeparture && !spaceReturn ? 5 : 1
                let last = try XCTUnwrap(pinnedDesktopLabel)
                app.buttons["Control report"].tap()
                let labels = try archivePhoneReport(app)
                XCTAssertTrue(labels.first == last)
                if twoSpaces {
                    let receipts = app.staticTexts["controlReport"].label.split(separator: "\n")
                        .filter { $0.hasPrefix("recheck ") }.map(String.init)
                    XCTAssertEqual(receipts, [recovery].compactMap { $0 })
                }
                if spaceDeparture || twoSpaces {
                    // Only the last two intervals survive the disconnect.
                    XCTAssertTrue(labels.elementsEqual(seen.suffix(2).reversed()))
                } else {
                    XCTAssertTrue(labels.allSatisfy { seen.contains($0) })
                }
                XCTAssertTrue(app.staticTexts["controlReport"].label.hasPrefix(
                    "v1 " + last + " lifecycle disconnected trigger=none actions=\(count) handled=\(count) "))
                app.buttons["Done"].tap()
            }
            return
        }
        print("Phone verified the answer twice. Stop sharing on the Mac.")
        XCTAssertTrue(app.staticTexts["viewOff"].waitForExistence(timeout: 45))
        XCTAssertFalse(surface.exists || live.exists || enabled.exists)
        let cleared = try pixels(app)
        XCTAssertFalse(cleared.keypad)
        XCTAssertFalse(cleared.answers.contains(expected))
        if dock == "roundtrip" { XCTAssertFalse(cleared.answers.contains("798")) }
        if diagnostics == "refusal" { XCTAssertFalse(cleared.answers.contains("623")) }
        app.buttons["Disconnect"].tap()
        XCTAssertTrue(reconnect.waitForExistence(timeout: 5))
        XCTAssertFalse(surface.exists || enabled.exists)
        if dockReturn {
            XCTAssertEqual(seen.count, 3)
            let last = try XCTUnwrap(pinnedDesktopLabel)
            app.buttons["Control report"].tap()
            let labels = try archivePhoneReport(app)
            XCTAssertEqual(labels.first, last)
            XCTAssertTrue(labels.allSatisfy { seen.contains($0) })
            XCTAssertTrue(app.staticTexts["controlReport"].label.contains("trigger=none actions=3 handled=3 "))
            app.buttons["Done"].tap()
        }
        if ordinary && dock == nil {
            let label = try XCTUnwrap(startLabel)
            XCTAssertTrue(app.buttons["Control report"].waitForExistence(timeout: 4))
            app.buttons["Control report"].tap()
            let labels = try archivePhoneReport(app)
            if refusal {
                let fresh = try XCTUnwrap(pinnedDesktopLabel)
                XCTAssertTrue(labels == [label, fresh])
                let report = app.staticTexts["controlReport"].label
                XCTAssertTrue(report.contains("trigger=6 actions=6 handled=5") && report.contains("commands=6-6"))
            } else {
                XCTAssertTrue(labels == [label])
            }
            let expected = miss ? "actions=6 handled=5 ignored=1" : "actions=5 handled=5"
            let detail = app.staticTexts["controlReport"]
            XCTAssertTrue(detail.label.contains("peer stopped trigger=none " + expected))
            if miss { XCTAssertTrue(detail.label.contains("ignoredOutside#1")) }
            if desktopAim {
                XCTAssertTrue(detail.label.contains("trackpad aim"))
                XCTAssertTrue(detail.label.contains("trackpad tap"))
                XCTAssertTrue(detail.label.contains("direct tap"))
            }
            app.buttons["Done"].tap()
            XCTAssertTrue(detail.waitForNonExistence(timeout: 4))
            // Keep the incident available for independent comparison with
            // the Mac. Only a later, matching clear operation may erase it.
            XCTAssertTrue(app.buttons["Control report"].exists)
            checkCleanReconnect()
            if env["CHECK_INTERRUPTED_REPORT"] == "1" {
                print("Report retained. Restart only the idle Mac host.")
                XCTAssertTrue(app.buttons["Back"].waitForExistence(timeout: 60))
                XCTAssertFalse(surface.exists || live.exists || enabled.exists)
            } else {
                app.buttons["Disconnect"].tap()
                XCTAssertTrue(reconnect.waitForExistence(timeout: 6))
            }
            XCTAssertTrue(app.buttons["Control report"].exists)
            print("Archived phone report and verified a fresh reconnect with the report preserved.")
            return
        }
        if miss {
            let report = app.buttons["Control report"]
            XCTAssertTrue(report.waitForExistence(timeout: 5))
            report.tap()
            let detail = app.staticTexts["controlReport"]
            XCTAssertTrue(detail.waitForExistence(timeout: 5))
            XCTAssertTrue(detail.label.contains("actions=6 handled=5 ignored=1"))
            XCTAssertTrue(detail.label.contains("ignoredOutside#1"))
            print("Phone verified five delivered clicks and one ignored tap.")
            app.buttons["Done"].tap()
        }
        if diagnostics != nil {
            let report = app.buttons["Control report"]
            XCTAssertTrue(report.waitForExistence(timeout: 5))
            report.tap()
            let detail = app.staticTexts["controlReport"]
            XCTAssertTrue(detail.waitForExistence(timeout: 4))
            let summary = detail.label
            XCTAssertTrue(summary.contains("peer disabled trigger=none actions=5 handled=5"))
            XCTAssertTrue(summary.contains("stopped disconnected"))
            XCTAssertTrue(summary.contains("direct tap ended"))
            if diagnostics == "refusal" {
                XCTAssertTrue(summary.contains("trigger=6 actions=6 handled=5"))
                XCTAssertTrue(summary.contains("trackpad aim"))
                XCTAssertTrue(summary.contains("trackpad tap"))
            }
            if env["CHECK_FIT"] == "1" { XCTAssertTrue(summary.contains("pinch")) }
            // Only independent Debug labels, never a grant or device identifier.
            for line in summary.split(separator: "\n") where line.hasPrefix("v1 ") {
                let fields = line.split(separator: " ")
                if fields.count > 2, let tag = UInt64(fields[1], radix: 16) {
                    print("Diagnostic correlation " + String(tag, radix: 16))
                }
            }
            print("Phone retrieved control outcomes after Stop and disconnect.")
            app.buttons["Clear report"].tap()
            XCTAssertTrue(report.waitForNonExistence(timeout: 4))
        }
    }

    private func waitForKeypad(_ app: XCUIApplication) throws -> CalculatorPixels {
        let deadline = ContinuousClock.now.advanced(by: .seconds(12))
        repeat {
            guard app.state == .runningForeground, app.staticTexts["liveView"].exists else { break }
            let frame = try pixels(app, requireGrid: true)
            if frame.keypad && frame.grid != nil { return frame }
            Thread.sleep(forTimeInterval: 0.4)
        } while ContinuousClock.now < deadline
        XCTFail("No visible Calculator keypad in live screenshots")
        throw CocoaError(.fileReadUnknown)
    }

    private func pixels(_ app: XCUIApplication, requireGrid: Bool = false) throws -> CalculatorPixels {
        // On the physical rig element screenshots can be black even when
        // XCTest records video. Only sample the dedicated foreground phone
        // while the verified test session owns the visible app.
        guard app.state == .runningForeground, !app.alerts.firstMatch.exists,
              app.windows.firstMatch.exists, app.frame.contains(app.windows.firstMatch.frame),
              app.staticTexts["authenticated"].exists || app.staticTexts["liveView"].exists ||
                app.buttons["windowOnly"].exists
        else { throw CocoaError(.userCancelled) }
        let screenshot = XCUIScreen.main.screenshot()
        let image = try XCTUnwrap(UIImage(data: screenshot.pngRepresentation)?.cgImage)
        guard app.state == .runningForeground, !app.alerts.firstMatch.exists else {
            throw CocoaError(.userCancelled)
        }
        let frame = try CalculatorPixels(image, fullScreen: true)
        guard requireGrid, frame.grid == nil else { return frame }
        // Re-read only this frame. Never infer a missing grid from a prior one.
        let second = try CalculatorPixels(image, highContrast: true, fullScreen: true)
        if second.grid != nil && second.answers == frame.answers { return second }
        if frame.keypad, let crop = image.cropping(to: CGRect(x: 0, y: 0, width: image.width, height: image.height)
            .insetBy(dx: CGFloat(image.width) * 0.35, dy: CGFloat(image.height) * 0.35)) {
            let evidence = XCTAttachment(image: UIImage(cgImage: crop))
            evidence.name = "Unresolved keypad"
            add(evidence)
        }
        return frame
    }
}

// Only for an isolated, disposable TextEdit document. Mac-side observation and the
// session grant remain independent of this physical iPhone UI test.
final class ScratchTests: XCTestCase {
    func testKeyboardCorrection() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SCRATCH_ONLY"] == "1")
        try correction(display: false)
    }

    // Select this test by name only after the operator has cleared the
    // entire desktop and explicitly authorized the full display.
    func testClearedDisplayKeyboard() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["CLEARED_DISPLAY_EDITOR"] == "1" && env["SCRATCH_ONLY"] == nil)
        let editing = env["CHECK_EDIT_KEYS"] == "1"
        let selection = env["CHECK_SELECTION"] == "1"
        if env["INTERRUPT_SPAN"] == "1" && env["SELECT_SPAN"] != "1" { return XCTFail("Use the span fixture") }
        if env["SELECT_SPAN"] == "1" && !selection { return XCTFail("Span needs selection") }
        if selection && !editing { return XCTFail("Selection needs desktop editing") }
        if editing && env["ORDINARY_DESKTOP"] != "1" { return XCTFail("Use the ordinary desktop") }
        try correction(display: true, commands: editing, selection: selection)
    }

    // The operator changes focus only between verified disposable windows.
    // The phone never sends this draft, even after a new grant.
    func testClearedDisplayFocusLoss() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CLEARED_DISPLAY_FOCUS"] == "1")
        try interruptDraft(background: false)
    }

    func testBackgroundWithDraft() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BACKGROUND_DRAFT"] == "1")
        try interruptDraft(background: true)
    }

    func testDesktopBackgroundWithDraft() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["ORDINARY_DESKTOP"] == "1" && env["CLEARED_DISPLAY_DRAFT"] == "1")
        try interruptDraft(background: true, desktop: true)
    }

    private func interruptDraft(background: Bool, desktop: Bool = false) throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        launchForMeasurement(app)
        let restricted = background && !desktop
        let reconnect = app.buttons[restricted ? "textEditOnly" : "Reconnect"]
        let target = restricted ? "TextEdit" : "Main display"
        let off = app.staticTexts["viewOff"]
        let live = app.staticTexts["liveView"]
        let surface = app.otherElements["streamSurface"]
        let control = app.staticTexts["Control on"]
        let keyboard = app.buttons["Keyboard"]
        let field = app.textFields["remoteDraft"]
        var grants = [String]()
        func check() {
            XCTAssertEqual(app.state, .runningForeground)
            XCTAssertFalse(app.alerts.firstMatch.exists)
        }
        func checkNoInput() {
            guard desktop else { return }
            check()
            XCTAssertTrue(app.staticTexts["desktopControl"].exists && surface.exists && live.label == "Live · " + target)
            XCTAssertTrue(control.value as? String == "Acknowledged 0" &&
                          live.value as? String == "Sent 0 · " + (grants.last ?? ""))
        }
        XCTAssertTrue(reconnect.waitForExistence(timeout: 10))
        check()
        reconnect.tap()
        for attempt in 1...2 {
            XCTAssertTrue(off.waitForExistence(timeout: 35))
            check()
            XCTAssertFalse(live.exists || surface.exists || control.exists || field.exists || keyboard.exists)
            XCTAssertTrue(app.staticTexts["authenticated"].exists)
            print("Focus trial \(attempt) off. Share \(target).")
            XCTAssertTrue(live.waitForExistence(timeout: 60))
            check()
            XCTAssertEqual(live.label, "Live · " + target)
            XCTAssertTrue(surface.exists)
            XCTAssertFalse(control.exists || keyboard.exists)
            print("Focus trial \(attempt) view only. Waiting for a new grant.")
            XCTAssertTrue(control.waitForExistence(timeout: 60))
            check()
            if desktop {
                let value = try XCTUnwrap(live.value as? String)
                let label = String(value.dropFirst("Sent 0 · ".count))
                XCTAssertTrue(!label.isEmpty && !grants.contains(label))
                grants.append(label)
                checkNoInput()
            }
            app.openControls()
            checkNoInput()
            keyboard.tap()
            XCTAssertTrue(field.waitForExistence(timeout: 4))
            let value = field.value as? String ?? ""
            XCTAssertTrue(value.isEmpty || value == "Plain text")
            XCTAssertTrue(app.buttons["sendDraft"].exists && !app.buttons["sendDraft"].isEnabled)
            checkNoInput()
            if attempt == 1 {
                field.tap()
                XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 4))
                check()
                XCTAssertTrue(field.isHittable && app.textFields.count == 1)
                field.typeText("unsent")
                XCTAssertEqual(field.value as? String, "unsent")
                XCTAssertTrue(live.exists && control.exists)
                if background {
                    check()
                    checkNoInput()
                    print("Draft staged. Backgrounding the phone app.")
                    XCUIDevice.shared.press(.home)
                    XCTAssertTrue(app.wait(for: .runningBackground, timeout: 4)
                                  || app.state == .runningBackgroundSuspended)
                    app.activate()
                    XCTAssertTrue(reconnect.waitForExistence(timeout: 8))
                    check()
                    XCTAssertFalse(live.exists || surface.exists || control.exists || field.exists || keyboard.exists)
                    XCTAssertFalse(app.staticTexts["authenticated"].exists)
                    if desktop {
                        XCTAssertFalse(app.staticTexts["desktopControl"].exists)
                        XCTAssertTrue(app.buttons["Control report"].exists)
                        print("Suspended session ended. Check blank Mac and sharing off.")
                        Thread.sleep(forTimeInterval: 9)
                        check()
                        XCTAssertTrue(reconnect.isHittable)
                    }
                    reconnect.tap()
                } else {
                    print("Draft staged. Change focus now.")
                }
            }
        }
        print("Fresh grant has an empty draft. Stop sharing.")
        XCTAssertTrue(off.waitForExistence(timeout: 35))
        XCTAssertFalse(live.exists || surface.exists || control.exists || keyboard.exists || field.exists)
        check()
        app.buttons["Disconnect"].tap()
        XCTAssertTrue(reconnect.waitForExistence(timeout: 5))
        if desktop {
            check()
            XCTAssertTrue(app.buttons["Control report"].waitForExistence(timeout: 4))
            app.buttons["Control report"].tap()
            let archived = try archivePhoneReport(app)
            XCTAssertTrue(archived == grants)
            let report = app.staticTexts["controlReport"].label
            XCTAssertTrue(report.contains("lifecycle suspended trigger=none actions=0 handled=0 keyboard=0"))
            XCTAssertTrue(report.contains("peer stopped trigger=none actions=0 handled=0 keyboard=0"))
            app.buttons["Done"].tap()
            XCTAssertTrue(app.buttons["Control report"].waitForExistence(timeout: 4))
        }
    }

    func testScratchEditorCommands() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SCRATCH_KEYS"] == "1")
        try correction(display: false, commands: true)
    }

    func testScratchSelection() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SCRATCH_SELECTION"] == "1")
        try correction(display: false, selection: true)
    }

    private func correction(display: Bool, commands: Bool = false, selection: Bool = false) throws {
        let target = display ? "Main display" : "TextEdit"
        let number = try XCTUnwrap(Int(ProcessInfo.processInfo.environment["BOAT"] ?? ""))
        try XCTSkipUnless((100...999).contains(number))
        continueAfterFailure = false
        let app = XCUIApplication()
        launchForMeasurement(app)
        if display && selection { XCUIDevice.shared.orientation = .landscapeLeft }
        let reconnect = app.buttons[display ? "Reconnect" : "textEditOnly"]
        XCTAssertTrue(reconnect.waitForExistence(timeout: 10))
        func foreground() {
            XCTAssertEqual(app.state, .runningForeground)
            XCTAssertFalse(app.alerts.firstMatch.exists)
        }
        foreground()
        reconnect.tap()
        let off = app.staticTexts["viewOff"]
        XCTAssertTrue(off.waitForExistence(timeout: 10))
        print("Scratch connected. Requested target", target)
        let live = app.staticTexts["liveView"]
        let control = app.staticTexts["Control on"]
        let surface = app.otherElements["streamSurface"]
        XCTAssertTrue(live.waitForExistence(timeout: 60))
        XCTAssertTrue(live.label == "Live · " + target && surface.exists)
        XCTAssertFalse(control.exists || app.buttons["Keyboard"].exists)
        var backing: CGImagePropertyOrientation?
        if display && selection {
            XCTAssertTrue(app.frame == surface.frame && app.frame.width > app.frame.height)
            backing = try confirmWindow(app, rect: editorRect(app.frame), desktop: true)
        }
        print("Scratch view only. Waiting for the session grant.")
        XCTAssertTrue(control.waitForExistence(timeout: 60))
        var grant: String?
        if display && commands {
            let start = try XCTUnwrap(live.value as? String)
            XCTAssertTrue(start.hasPrefix("Sent 0 · "))
            grant = try XCTUnwrap(start.components(separatedBy: " · ").last)
            XCTAssertFalse(grant == "")
        }
        try exerciseEditor(app, number: number, display: display, commands: commands, selection: selection,
                           desktop: grant != nil, desktopGrant: grant, editorBacking: backing)
        XCTAssertTrue(off.waitForExistence(timeout: 40))
        XCTAssertFalse(control.exists || live.exists || surface.exists || app.buttons["Keyboard"].exists)
        foreground()
        app.buttons["Disconnect"].tap()
        XCTAssertTrue(reconnect.waitForExistence(timeout: 5))
        if let grant {
            foreground()
            XCTAssertTrue(app.buttons["Control report"].waitForExistence(timeout: 4))
            app.buttons["Control report"].tap()
            let grants = try archivePhoneReport(app)
            let detail = app.staticTexts["controlReport"].label
            app.buttons["Done"].tap()
            XCTAssertTrue(grants == [grant])
            if selection && ProcessInfo.processInfo.environment["INTERRUPT_SPAN"] == "1" {
                XCTAssertTrue(detail.hasPrefix("v1 " + grant + " peer stopped trigger=none"))
                XCTAssertTrue(detail.contains(" keyboard=0 ") && detail.contains(" eventsDropped=0"))
                let phases = detail.split(separator: "\n").compactMap { line -> String? in
                    guard let event = line.split(separator: " ").dropFirst().first,
                          let hash = event.firstIndex(of: "#") else { return nil }
                    return String(event[..<hash])
                }
                XCTAssertEqual(phases, ["begin", "move", "drop", "begin", "move", "drop", "begin", "move"])
            } else if selection && ProcessInfo.processInfo.environment["SELECT_SPAN"] == "1" {
                XCTAssertTrue(detail.contains("peer stopped trigger=none") && detail.contains(" keyboard=3 "))
                XCTAssertTrue(detail.contains("begin#1") && detail.contains(" move#") && detail.contains(" drop#"))
            } else if selection {
                XCTAssertTrue(detail.contains("peer stopped trigger=none actions=7 handled=7 keyboard=6 "))
                XCTAssertTrue(detail.contains("Double-click#4"))
            } else {
                XCTAssertTrue(detail.contains("peer stopped trigger=none actions=13 handled=13 keyboard=13 "))
            }
        }
    }
}

private extension XCTestCase {
    // The operator separately verifies the exact windows and stacking order.
    // Check the exposed region of the local article or the yellow guide/arrival.
    // The strip at x330 changes from dark editor to page on selection.
    func exposedPatch(_ app: XCUIApplication, editor: Bool, checkCover: Bool = false, departure: Bool = false,
                      rotation: CGImagePropertyOrientation,
                      check: () -> Void) throws -> CGPoint {
        let context = CIContext()
        for _ in 0..<2 {
            check()
            let shot = try XCTUnwrap(UIImage(data: XCUIScreen.main.screenshot().pngRepresentation)?.cgImage)
            let image = CIImage(cgImage: shot).oriented(rotation)
            let scale = 1080 / image.extent.height
            let desktop = image.transformed(by: .init(scaleX: scale, y: scale))
            func rgb(_ x: CGFloat, _ y: CGFloat) -> [Int] {
                var pixel = [UInt8](repeating: 0, count: 4)
                let p = CGRect(x: floor(desktop.extent.midX) + x - 960, y: 1080 - y, width: 1, height: 1)
                context.render(desktop, toBitmap: &pixel, rowBytes: 4, bounds: p,
                               format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
                return pixel.prefix(3).map(Int.init)
            }
            for y: CGFloat in [580, 620, 660] {
                if editor {
                    XCTAssertTrue(rgb(265, y).allSatisfy { (10...90).contains($0) })
                }
                if checkCover {
                    XCTAssertTrue(rgb(330, y).allSatisfy { (10...90).contains($0) })
                }
                for x: CGFloat in [editor ? 330 : 1150, 1200] {
                    let patch = rgb(x, y)
                    let expected = departure ? [250, 248, 238] : [252, 227, 172]
                    XCTAssertTrue(zip(patch, expected).allSatisfy { abs($0 - $1) < 28 })
                }
            }
            check()
        }
        let fit = app.frame.height / 1080
        return CGPoint(x: app.frame.midX + ((editor ? 265 : 1200) - 960) * fit, y: 620 * fit)
    }

    // Calibrated ordinary desktop fixture. The operator verifies these
    // bounds independently before the phone checks all three visible edges.
    func editorRect(_ screen: CGRect) -> CGRect {
        let fit = min(screen.width / 1920, screen.height / 1080)
        return CGRect(x: screen.midX + (242 - 960) * fit, y: screen.midY + (106 - 540) * fit,
                      width: 610 * fit, height: 860 * fit)
    }

    func exerciseEditor(_ app: XCUIApplication, number: Int, display: Bool = true, commands: Bool = false,
                        selection: Bool = false, integrated: Bool = false, totalOnly: Bool = false,
                        desktop: Bool = false, desktopGrant: String? = nil,
                        editorBacking: CGImagePropertyOrientation? = nil) throws {
        let target = display ? "Main display" : "TextEdit"
        let control = app.staticTexts["Control on"], live = app.staticTexts["liveView"]
        let surface = app.otherElements["streamSurface"]
        func foreground() {
            XCTAssertEqual(app.state, .runningForeground)
            XCTAssertFalse(app.alerts.firstMatch.exists)
        }
        func check() {
            foreground()
            XCTAssertTrue(live.exists && live.label == "Live · " + target && control.exists && surface.exists)
            if desktop { XCTAssertTrue(app.staticTexts["desktopControl"].exists) }
            if let desktopGrant { XCTAssertTrue((live.value as? String)?.hasSuffix(" · " + desktopGrant) == true) }
        }
        func receipt(_ index: Int) {
            #if DEBUG
            let match = NSPredicate(format: "value == %@", "Acknowledged \(index)")
            let wait = XCTNSPredicateExpectation(predicate: match, object: control)
            XCTAssertEqual(XCTWaiter.wait(for: [wait], timeout: 4), .completed)
            if let desktopGrant {
                XCTAssertTrue(live.value as? String == "Sent \(index) · " + desktopGrant)
            }
            print("Scratch receipt \(index)")
            #endif
            check()
        }
        func send(_ text: String, deleting: Bool, index: Int = 1) {
            check()
            app.openControls()
            if desktop { XCTAssertTrue(app.staticTexts["desktopControl"].exists) }
            if integrated || (totalOnly && !desktop) { XCTAssertTrue(app.buttons["Switch to Calculator"].isHittable) }
            app.buttons["Keyboard"].tap()
            let field = app.textFields["remoteDraft"]
            XCTAssertTrue(field.waitForExistence(timeout: 3))
            if deleting {
                check()
                app.buttons["Delete"].tap()
                receipt(2)
            }
            check()
            app.sendDraft(text, field: field, check: check)
            let sequence = deleting ? 3 : index
            if let desktopGrant {
                let sent = NSPredicate(format: "value == %@", "Sent \(sequence) · " + desktopGrant)
                let dispatch = XCTNSPredicateExpectation(predicate: sent, object: live)
                if XCTWaiter.wait(for: [dispatch], timeout: 3) != .completed {
                    print("Draft dispatch missing. Editor open: \(field.exists), button visible: \(app.buttons["sendDraft"].exists).")
                    return XCTFail("No verified dispatch after one Send tap")
                }
            }
            receipt(sequence)
            XCTAssertFalse(field.exists)
        }
        func command(_ title: String, index: Int) {
            check()
            XCTAssertFalse(app.textFields["remoteDraft"].exists)
            app.openControls()
            app.buttons["Keys"].tap()
            if title == "Redo" || (title == "Undo" && desktopGrant != nil) {
                let edit = app.buttons["Edit on Mac"]
                XCTAssertTrue(edit.waitForExistence(timeout: 3))
                check()
                edit.tap()
            }
            if ["Left", "Right", "Up", "Down"].contains(title) {
                let arrows = app.buttons["Arrows"]
                XCTAssertTrue(arrows.waitForExistence(timeout: 3))
                foreground()
                XCTAssertTrue(arrows.isHittable)
                arrows.tap()
            }
            let item = app.buttons[title]
            XCTAssertTrue(item.waitForExistence(timeout: 3))
            foreground()
            XCTAssertTrue(item.isHittable)
            item.tap()
            XCTAssertTrue(item.waitForNonExistence(timeout: 3))
            receipt(index)
        }
        if totalOnly {
            if desktop { command("Return", index: 1) }
            send("total " + String(number), deleting: false, index: desktop ? 2 : 1)
            print("Check Mac TextEdit independently.")
            return
        }
        if selection {
            @discardableResult
            func readLine(_ text: String, enlarge: Bool = true) throws -> CGPoint {
                try verifyText(text, app: app, surface: surface, enlarge: enlarge, editorBacking: editorBacking,
                               check: check)
            }
            if desktop && ProcessInfo.processInfo.environment["SELECT_SPAN"] == "1" {
                let screen = app.frame, rect = editorRect(screen)
                let line = try readLine("red blue coast gold")
                // 32-point Menlo in the prepared file. Sweep between
                // interior character boundaries, never from the margin.
                let pitch = 19.265625 * rect.width / 610
                XCTAssertTrue(abs(line.x - rect.minX - 9.5 * pitch) < 6)
                XCTAssertTrue(line.y > rect.minY + 0.1 * rect.height && line.y < rect.minY + 0.2 * rect.height)
                @discardableResult func recordLine(_ phase: String) throws -> CGImage {
                    check()
                    XCTAssertEqual(screen, surface.frame)
                    let image = try XCTUnwrap(UIImage(data: XCUIScreen.main.screenshot().pngRepresentation)?.cgImage)
                    let upright = CIImage(cgImage: image).oriented(try XCTUnwrap(editorBacking))
                    let band = CGRect(x: rect.minX, y: line.y - 12, width: 21 * pitch, height: 24)
                    XCTAssertTrue(rect.contains(band))
                    let roi = CGRect(x: band.minX, y: screen.height - band.maxY, width: band.width, height: band.height)
                    let pixels = roi.applying(.init(scaleX: upright.extent.width / screen.width,
                                                    y: upright.extent.height / screen.height))
                    let crop = try XCTUnwrap(CIContext().createCGImage(upright, from: pixels))
                    let sample = XCTAttachment(image: UIImage(cgImage: crop))
                    sample.name = "Selection " + phase
                    sample.lifetime = .keepAlways
                    add(sample)
                    return crop
                }
                try recordLine("before")
                let origin = app.coordinate(withNormalizedOffset: .zero)
                func sweep(_ from: Int, _ to: Int, speed: CGFloat) {
                    func target(_ index: Int) -> XCUICoordinate {
                        let x = line.x + (CGFloat(index) - 9.5) * pitch
                        XCTAssertTrue(rect.insetBy(dx: 15, dy: 15).contains(CGPoint(x: x, y: line.y)))
                        return origin.withOffset(CGVector(dx: x, dy: line.y))
                    }
                    check()
                    XCTAssertEqual(screen, surface.frame)
                    target(from).press(forDuration: 0.6, thenDragTo: target(to),
                        withVelocity: XCUIGestureVelocity(rawValue: speed), thenHoldForDuration: 0.05)
                }
                print("Span gesture starting. Observe selection on the Mac.")
                sweep(4, 14, speed: 7)
                let count = try XCTUnwrap((live.value as? String)?.split(separator: " ").dropFirst().first.flatMap { Int($0) })
                XCTAssertGreaterThanOrEqual(count, 3)
                receipt(count)
                try recordLine("after")
                print("Span gesture complete. Check the two highlighted words on the Mac.")
                Thread.sleep(forTimeInterval: 10)
                if ProcessInfo.processInfo.environment["INTERRUPT_SPAN"] == "1" {
                    // Keep both starts outside the preceding selection. An
                    // existing-selection drag exercises a different path.
                    func verify(_ expected: Range<Int>) throws {
                        for _ in 0..<2 {
                            let crop = try recordLine("range " + String(expected.lowerBound))
                            XCTAssertTrue(ReadingPixels.highlights(expected, in: crop))
                        }
                        check()
                    }
                    try verify(4..<14)
                    print("Reverse sweep starting.")
                    sweep(17, 9, speed: 7)
                    let next = try XCTUnwrap((live.value as? String)?.split(separator: " ").dropFirst().first.flatMap { Int($0) })
                    XCTAssertGreaterThanOrEqual(next, count + 3)
                    receipt(next)
                    print("Reverse sweep complete. Verify the new selection on the Mac.")
                    Thread.sleep(forTimeInterval: 10)
                    try verify(9..<17)
                    print("Third sweep starting. Stop sharing during movement.")
                    sweep(3, 17, speed: 3)
                    XCTAssertTrue(app.staticTexts["viewOff"].waitForExistence(timeout: 2))
                    return
                }
                let replacement = "bay " + String(number)
                let revised = "red " + replacement + " gold"
                send(replacement, deleting: false, index: count + 1)
                try readLine(revised)
                print("Scratch verified only the two middle words changed.")
                command("Undo", index: count + 2)
                try readLine("red blue coast gold")
                print("Scratch verified the original line after Undo.")
                command("Redo", index: count + 3)
                try readLine(revised)
                print("Check Mac final line after Redo. Stop sharing.")
                return
            }
            let first = "port " + String(number)
            if !desktop { command("Escape", index: 1) }
            send(first, deleting: false, index: desktop ? 1 : 2)
            try readLine(first, enlarge: desktop)
            command("Return", index: desktop ? 2 : 3)
            if !desktop { command("Tab", index: 4) }
            send("harbor", deleting: false, index: desktop ? 3 : 5)
            try readLine("harbor", enlarge: desktop)
            print("Scratch second line verified. Check the Mac.")

            let device = XCUIDevice.shared
            let original = device.orientation
            XCTAssertTrue(original == .landscapeLeft || original == .landscapeRight)
            func rotate(_ orientation: UIDeviceOrientation) {
                check()
                device.orientation = orientation
                let portrait = orientation == .portrait
                let settled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                    let size = app.frame.size
                    return device.orientation == orientation && (size.height > size.width) == portrait
                }, object: app)
                XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 5), .completed)
                check()
            }
            addTeardownBlock {
                if app.state == .runningForeground, !app.alerts.firstMatch.exists,
                   device.orientation != original {
                    device.orientation = original
                    XCTAssertEqual(device.orientation, original)
                }
            }
            func click(_ mode: String, word: String) throws {
                check()
                app.openControls()
                app.buttons["Click"].tap()
                let button = app.buttons[mode]
                XCTAssertTrue(button.waitForExistence(timeout: 3))
                foreground()
                XCTAssertTrue(button.isHittable)
                button.tap()
                // The drawer closes and the status badge displays the pending mode.
                let other = mode == "Double-click" ? "Right-click" : "Double-click"
                XCTAssertTrue(app.buttons[other].waitForNonExistence(timeout: 4))
                XCTAssertFalse(app.buttons["Click"].exists)
                XCTAssertTrue(app.staticTexts[mode].waitForExistence(timeout: 3))
                check()
                let frame = surface.frame
                let orientation = device.orientation
                let point = try readLine(word)
                check()
                XCTAssertEqual(device.orientation, orientation)
                XCTAssertEqual(surface.frame, frame)
                if desktop { XCTAssertTrue(editorRect(frame).insetBy(dx: 5, dy: 5).contains(point)) }
                XCTAssertTrue(frame.insetBy(dx: 5, dy: 5).contains(point))
                XCTAssertFalse(app.buttons[other].exists || app.buttons["Click"].exists)
                XCTAssertTrue(app.staticTexts[mode].exists)
                app.coordinate(withNormalizedOffset: CGVector(dx: point.x / app.frame.width,
                                                             dy: point.y / app.frame.height)).tap()
            }
            if desktop {
                let rect = editorRect(app.frame)
                func lines(_ top: String, _ bottom: String) throws {
                    let a = try readLine(top)
                    let b = try readLine(bottom)
                    XCTAssertTrue(a.y < b.y && rect.contains(a) && rect.contains(b))
                    print("Both editor lines verified. Check Mac.")
                }
                try click("Double-click", word: "harbor")
                receipt(4)
                XCTAssertFalse(app.staticTexts["Double-click"].exists)
                print("Check Mac word selection.")
                Thread.sleep(forTimeInterval: 10)
                send("anchor", deleting: false, index: 5)
                try lines(first, "anchor")
                command("Undo", index: 6)
                try lines(first, "harbor")
                command("Redo", index: 7)
                try lines(first, "anchor")
                print("Check both final lines on the Mac. Stop sharing.")
                return
            }
            rotate(.portrait)
            try click("Double-click", word: "harbor")
            receipt(6)
            XCTAssertFalse(app.staticTexts["Double-click"].exists)
            app.openControls()
            XCTAssertTrue(app.buttons["Click"].isHittable)
            app.buttons["Done"].tap()
            send("anchor", deleting: false, index: 7)
            try verifyText("anchor", app: app, surface: surface, check: check)
            print("Scratch double-click replacement verified.")
            rotate(original)
            try click("Right-click", word: "anchor")
            XCTAssertTrue(control.waitForNonExistence(timeout: 5))
            foreground()
            XCTAssertFalse(app.buttons["Keys"].exists || app.buttons["Keyboard"].exists)
            print("Scratch control ended after right-click. Verify Mac menu and Stop.")
        } else {
            let name = desktop && commands ? "Café" : "boat"
            let draft = "\(name) \(number) is red"
            let corrected = "\(name) \(number) is ready."
            send(draft, deleting: false)
            try verifyText(draft, app: app, surface: surface, enlarge: integrated || desktop, check: check)
            print("Scratch first text verified.")
            if desktop { Thread.sleep(forTimeInterval: 7) }
            send("ady.", deleting: true)
            try verifyText(corrected, app: app, surface: surface, enlarge: integrated || desktop, check: check)
            if desktop && !commands { return }
            if commands || integrated {
                print("Scratch corrected text verified. Check the Mac.")
                command("Select All", index: 4)
                let replacement = "pier " + String(number)
                send(replacement, deleting: false, index: 5)
                try verifyText(replacement, app: app, surface: surface, enlarge: integrated || desktop, check: check)
                print("Scratch replacement verified. Check the Mac.")
                command("Undo", index: 6)
                try verifyText(corrected, app: app, surface: surface, enlarge: integrated || desktop, check: check)
                print("Scratch undo verified. Check the Mac.")
                if desktop {
                    command("Redo", index: 7)
                    try verifyText(replacement, app: app, surface: surface, enlarge: true, check: check)
                    print("Scratch redo verified. Check the Mac.")
                    command("Right", index: 8)
                    command("Return", index: 9)
                    command("Tab", index: 10)
                    send("boat 46", deleting: false, index: 11)
                    command("Left", index: 12)
                    send("2", deleting: false, index: 13)
                    try verifyText(replacement, app: app, surface: surface, enlarge: true, check: check)
                    try verifyText("boat 426", app: app, surface: surface, enlarge: true, check: check)
                    print("Verify both lines and the tab on the Mac. Stop sharing.")
                    return
                }
                if integrated {
                    try moveOnDisplay(app, text: corrected, check: check)
                    return
                }
                // Establish the insertion point independently of Undo's selection.
                command("Select All", index: 7)
                send("boat 46", deleting: false, index: 8)
                command("Left", index: 9)
                command("Left", index: 10)
                send("2", deleting: false, index: 11)
                try verifyText("boat 246", app: app, surface: surface, check: check)
                print("Scratch left insertion verified.")
                command("Right", index: 12)
                send("3", deleting: false, index: 13)
                try verifyText("boat 2436", app: app, surface: surface, check: check)
                print("Scratch post-command text verified. Stop sharing on the Mac.")
            } else {
                print("Scratch corrected text verified. Stop sharing on the Mac.")
            }
        }
    }

    // Keep the same article crop and scale before and after a switch.
    func readArticle(_ upright: CIImage, context: CIContext, screen: CGRect, frame: CGRect,
                     shortStrokes: Bool) throws -> ([String: [CGPoint]], Bool, CGImage) {
        let request = VNRecognizeTextRequest()
        request.usesLanguageCorrection = false
        request.minimumTextHeight = 0.006
        // The landscape article occupies the middle of the live
        // surface. Enlarge its small link text before recognition.
        let margin = shortStrokes ? 0.235 : 0.30
        let crop = frame.intersection(screen.insetBy(dx: screen.width * margin, dy: 0))
        let sx = upright.extent.width / screen.width, sy = upright.extent.height / screen.height
        let rect = CGRect(x: crop.minX * sx, y: (screen.height - crop.maxY) * sy,
                          width: crop.width * sx, height: crop.height * sy)
        // The desktop recording and the live screenshot can have
        // different backing scales. Read at four pixels per point.
        let scale: CGFloat = shortStrokes ? 4 / sx : 2
        let patch = upright.cropped(to: rect).transformed(by: .init(scaleX: scale, y: scale))
        let pixels = try XCTUnwrap(context.createCGImage(patch, from: patch.extent))
        try VNImageRequestHandler(cgImage: pixels, orientation: .up).perform([request])
        let results = request.results ?? []
        var matches = [String: [CGPoint]]()
        for match in results {
            guard let label = match.topCandidates(1).first?.string,
                  ["The morning ferry", "Boarding pier", "Cross the bay", "Juniper Harbor"].contains(label)
            else { continue }
            let point = CGPoint(x: crop.minX + match.boundingBox.midX * crop.width,
                                y: crop.minY + (1 - match.boundingBox.midY) * crop.height)
            XCTAssertTrue(frame.contains(point))
            matches[label, default: []].append(point)
        }

        return (matches, results.contains { $0.topCandidates(1).first?.string == "Cross the bay." }, pixels)
    }

    @discardableResult
    func verifyText(_ expected: String, app: XCUIApplication, surface: XCUIElement,
                    enlarge: Bool = false, onMatch: ((CGImagePropertyOrientation) -> Void)? = nil,
                    editorBacking: CGImagePropertyOrientation? = nil,
                    check: () -> Void) throws -> CGPoint {
        let context = enlarge ? CIContext() : nil
        var prior: CGPoint?
        var lastCrop: CGImage?
        for _ in 0..<6 {
            check()
            XCTAssertFalse(app.textFields["remoteDraft"].exists || app.keyboards.firstMatch.exists)
            let screen = app.frame
            var region = surface.frame
            if editorBacking != nil {
                XCTAssertTrue(enlarge && screen == region && screen.width > screen.height)
                let rect = editorRect(screen), scale = rect.width / 610
                region = CGRect(x: rect.minX, y: rect.minY + 60 * scale, width: 440 * scale, height: 235 * scale)
                XCTAssertTrue(rect.contains(region))
            }
            XCTAssertTrue(screen.contains(region) && region.height > 60)
            let image = try XCTUnwrap(UIImage(data: XCUIScreen.main.screenshot().pngRepresentation)?.cgImage)
            check()
            let wide = image.width > image.height
            let orientations: [CGImagePropertyOrientation] = wide == (screen.width > screen.height)
                ? [.up, .down] : [.left, .right]
            var found: CGPoint?
            for orientation in orientations where editorBacking == nil || editorBacking == orientation {
                let request = VNRecognizeTextRequest()
                request.usesLanguageCorrection = false
                request.minimumTextHeight = 0.008
                let roi = CGRect(x: region.minX / screen.width, y: 1 - region.maxY / screen.height,
                                 width: region.width / screen.width, height: region.height / screen.height)
                if let context {
                    // A switched window keeps its desktop coordinates. Crop
                    // the live surface before enlarging the small editor text.
                    let upright = CIImage(cgImage: image).oriented(orientation)
                    let rect = roi.applying(.init(scaleX: upright.extent.width, y: upright.extent.height))
                    let crop = upright.cropped(to: rect)
                    if editorBacking != nil { lastCrop = context.createCGImage(crop, from: crop.extent) }
                    // Undo highlights the restored line. If enlargement loses
                    // it, read the same screenshot at native resolution.
                    for scale: CGFloat in [2, 1] {
                        let patch = crop.transformed(by: .init(scaleX: scale, y: scale))
                        let pixels = try XCTUnwrap(context.createCGImage(patch, from: patch.extent))
                        try VNImageRequestHandler(cgImage: pixels).perform([request])
                        if request.results?.contains(where: { $0.topCandidates(1).first?.string == expected }) == true {
                            if scale == 1 { print("Scratch matched at native resolution.") }
                            break
                        }
                    }
                } else {
                    request.regionOfInterest = roi
                    try VNImageRequestHandler(cgImage: image, orientation: orientation).perform([request])
                }
                let hits = request.results?.filter { $0.topCandidates(1).first?.string == expected } ?? []
                XCTAssertLessThanOrEqual(hits.count, 1)
                if hits.count == 1, let box = hits.first?.boundingBox {
                    let area = enlarge ? region : screen
                    found = CGPoint(x: area.minX + area.width * box.midX, y: area.minY + area.height * (1 - box.midY))
                    onMatch?(orientation)
                    break
                }
            }
            if let prior, let found, hypot(prior.x - found.x, prior.y - found.y) < 3 { return found }
            prior = found
            Thread.sleep(forTimeInterval: 0.3)
        }
        if let lastCrop {
            let evidence = XCTAttachment(image: UIImage(cgImage: lastCrop))
            evidence.name = "Synthetic editor lines"
            evidence.lifetime = .keepAlways
            add(evidence)
        }
        XCTFail("Could not verify matching text on two fresh frames")
        throw CocoaError(.fileReadUnknown)
    }
}

// Opt in only with the bundled trial open in its own browser window. The
// operator checks the visible page independently before ending each stage.
final class ReadingTests: XCTestCase {
    // Sample only the centered address strip, using the orientation that
    // matched the article. Keep the pixels in memory and never read the URL.
    private func addressStrip(y: Int, orientation: CGImagePropertyOrientation, context: CIContext) -> [UInt8] {
        guard let image = UIImage(data: XCUIScreen.main.screenshot().pngRepresentation)?.cgImage else { return [] }
        let source = CIImage(cgImage: image).oriented(orientation)
        let scale = source.extent.height / 1080
        let rect = CGRect(x: source.extent.midX - 160 * scale, y: source.extent.maxY - CGFloat(y + 15) * scale,
                          width: 320 * scale, height: 30 * scale).integral
        let width = Int(rect.width)
        var bytes = [UInt8](repeating: 0, count: width * Int(rect.height))
        context.render(source, toBitmap: &bytes, rowBytes: width, bounds: rect, format: .L8,
                       colorSpace: CGColorSpaceCreateDeviceGray())
        return bytes
    }

    // The operator verifies the isolated Safari window and address field on
    // the Mac before the grant, then independently checks focus after the tap.
    func testLocalAddressField() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["ORDINARY_DESKTOP"] == "1" && env["CHECK_ADDRESS"] == "1")
        try localToolbar(history: false)
    }

    func testLocalHistory() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["ORDINARY_DESKTOP"] == "1" && env["CHECK_HISTORY"] == "1")
        try localToolbar(history: true)
    }

    func testLocalForm() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["ORDINARY_DESKTOP"] == "1" && env["CHECK_FORM"] == "1")
        let edition = try XCTUnwrap(Int(env["FORM_EDITION"] ?? ""))
        XCTAssertTrue((2000...8999).contains(edition))
        try localToolbar(history: false, ticket: "Edition \(edition)", fieldRefusal: env["CHECK_FIELD_REFUSAL"] == "1")
    }

    private func localToolbar(history: Bool, ticket: String? = nil, fieldRefusal: Bool = false) throws {
        let env = ProcessInfo.processInfo.environment
        let y = ticket == nil ? try XCTUnwrap(Int(env["ADDRESS_Y"] ?? "")) : 69
        let route = env["LOCAL_ROUTE"]
        if history || ticket != nil {
            guard y == 69, route == nil, env["CHECK_ADDRESS"] == nil else {
                return XCTFail("Use only the isolated pier fixture")
            }
        }
        if let route {
            guard route.utf8.count == 8, route.utf8.allSatisfy({ (48...57).contains($0) }) else {
                return XCTFail("Expected an eight-digit local fixture")
            }
        }
        guard (48...86).contains(y) else { return XCTFail("Recheck the centered Safari toolbar") }
        let app = XCUIApplication()
        launchForMeasurement(app)
        let live = app.staticTexts["liveView"], surface = app.otherElements["streamSurface"]
        let control = app.staticTexts["Control on"], off = app.staticTexts["viewOff"]
        let reconnect = app.buttons["Reconnect"]
        func foreground() {
            XCTAssertEqual(app.state, .runningForeground)
            XCTAssertFalse(app.alerts.firstMatch.exists)
        }
        XCTAssertTrue(reconnect.waitForExistence(timeout: 10))
        foreground()
        if app.frame.width < app.frame.height { XCUIDevice.shared.orientation = .landscapeLeft }
        foreground()
        reconnect.tap()
        XCTAssertTrue(off.waitForExistence(timeout: 10))
        if fieldRefusal {
            let start = app.buttons["Start Viewing"]
            XCTAssertTrue(start.waitForExistence(timeout: 5) && start.isHittable)
            foreground()
            start.tap()
        }
        XCTAssertTrue(live.waitForExistence(timeout: 60))
        let screen = app.frame
        let orientation = XCUIDevice.shared.orientation
        func check() {
            foreground()
            XCTAssertEqual(app.frame, screen)
            XCTAssertEqual(orientation, XCUIDevice.shared.orientation)
            XCTAssertEqual(live.label, "Live · Main display")
            XCTAssertEqual(surface.frame, screen)
        }
        check()
        XCTAssertFalse(control.exists)
        XCTAssertGreaterThan(screen.width / screen.height, 16.0 / 9.0)
        let title = history || ticket != nil ? "Bluebird Pier" : "The morning ferry"
        let initial = try verifyText(title, app: app, surface: surface, check: check)
        if let ticket {
            try verifyText(ticket, app: app, surface: surface, enlarge: true, check: check)
            print("Form verified in view only. Check the empty local form before granting.")
        } else {
            print("Local article confirmed. Verify the Safari field on the Mac before desktop approval.")
        }
        if fieldRefusal {
            check()
            app.openControls()
            let start = app.buttons["Start Desktop Control"]
            XCTAssertTrue(start.isHittable && !control.exists)
            foreground()
            start.tap()
        }
        XCTAssertTrue(control.waitForExistence(timeout: 75))
        check()
        XCTAssertTrue(app.staticTexts["desktopControl"].exists)
        let before = try XCTUnwrap(live.value as? String)
        XCTAssertTrue(before.hasPrefix("Sent 0 · "))
        let grant = try XCTUnwrap(before.components(separatedBy: " · ").last)
        app.checkControls(keyboard: true)
        var backing: CGImagePropertyOrientation?
        let fresh = try verifyText(title, app: app, surface: surface, onMatch: { backing = $0 }, check: check)
        XCTAssertLessThan(hypot(initial.x - fresh.x, initial.y - fresh.y), 3)
        let upright = try XCTUnwrap(backing)
        if history || ticket != nil {
            if let ticket {
                try exerciseTicket(app, edition: ticket, backing: upright, grant: grant,
                                   fieldRefusal: fieldRefusal, check: check)
                if !fieldRefusal { print("Form verified. Stop sharing.") }
            } else {
                try historyRoundTrip(app, backing: upright, grant: grant, check: check)
                print("History verified. Stop sharing.")
            }
            XCTAssertTrue(off.waitForExistence(timeout: fieldRefusal ? 8 : 45))
            foreground()
            XCTAssertFalse(control.exists || live.exists || surface.exists)
            if fieldRefusal {
                XCTAssertTrue(app.staticTexts["authenticated"].exists)
                XCTAssertFalse(app.buttons["Start Viewing"].exists)
                XCTAssertEqual(app.staticTexts["sharingEndedReason"].label, "The Mac couldn’t verify the click target.")
                XCTAssertTrue(app.staticTexts["Disconnect, choose Prepare One Use on the Mac, then reconnect."].exists)
            }
            app.buttons["Disconnect"].tap()
            XCTAssertTrue(reconnect.waitForExistence(timeout: 5))
            foreground()
            app.buttons["Control report"].tap()
            let grants = try archivePhoneReport(app)
            XCTAssertTrue(grants == [grant])
            let count = ticket == nil ? 5 : 2
            let end = fieldRefusal ? "peer target trigger=6 actions=6 handled=4 fields=1" :
                "peer stopped trigger=none actions=\(count) handled=\(count)"
            let report = app.staticTexts["controlReport"].label
            XCTAssertTrue(report.contains(end + " keyboard=0 "))
            if fieldRefusal { XCTAssertTrue(report.contains("skippedField#3") && report.contains("Double-click#6")) }
            app.buttons["Done"].tap()
            if fieldRefusal {
                foreground()
                reconnect.tap()
                XCTAssertTrue(off.waitForExistence(timeout: 10))
                XCTAssertFalse(app.buttons["Start Viewing"].waitForExistence(timeout: 2))
                foreground()
                XCTAssertFalse(app.staticTexts["sharingEndedReason"].exists)
                XCTAssertFalse(control.exists || live.exists || surface.exists)
                app.buttons["Disconnect"].tap()
                XCTAssertTrue(reconnect.waitForExistence(timeout: 5))
            }
            return
        }
        let context = CIContext()
        let baseline = addressStrip(y: y, orientation: upright, context: context)
        XCTAssertFalse(baseline.isEmpty)
        check()
        XCTAssertTrue(live.value as? String == before && control.exists)
        // At fit in landscape the centered 1920 x 1080 display fills the height.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: CGFloat(y) / 1080)).tap()
        let ack = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Acknowledged 1"),
                                            object: control)
        let received = XCTWaiter.wait(for: [ack], timeout: 4) == .completed
        // A receipt alone cannot prove the browser reacted. Require a
        // sustained change in returned video plus independent Mac focus.
        // The phone draws a local tap marker for 450 ms.
        if received { Thread.sleep(forTimeInterval: 0.6) }
        var changed = 0
        for _ in 0..<6 {
            guard received, app.state == .runningForeground, !app.alerts.firstMatch.exists,
                  control.exists, app.frame == screen, XCUIDevice.shared.orientation == orientation else { break }
            let strip = addressStrip(y: y, orientation: upright, context: context)
            guard strip.count == baseline.count else { break }
            let difference = zip(strip, baseline).filter { abs(Int($0) - Int($1)) > 24 }.count
            changed = difference > baseline.count / 12 ? changed + 1 : 0
            if changed == 2 { break }
            Thread.sleep(forTimeInterval: 0.25)
        }
        let continued = control.exists && app.staticTexts["desktopControl"].exists &&
            live.value as? String == before.replacingOccurrences(of: "Sent 0", with: "Sent 1")
        var finalGrant = grant
        if let route, received && continued && changed == 2 {
            print("Address tap confirmed. Check Mac field before correction.")
            Thread.sleep(forTimeInterval: 12)
            func current(_ count: Int) {
                check()
                XCTAssertTrue(control.exists && app.staticTexts["desktopControl"].exists)
                XCTAssertTrue(live.value as? String == "Sent \(count) · " + finalGrant)
            }
            func handled(_ count: Int) {
                let delivered = NSPredicate(format: "value == %@", "Acknowledged \(count)")
                let wait = XCTNSPredicateExpectation(predicate: delivered, object: control)
                XCTAssertEqual(XCTWaiter.wait(for: [wait], timeout: 4), .completed)
                current(count)
                print("Address receipt \(count)")
            }
            func key(_ title: String, after count: Int) {
                current(count)
                app.openControls()
                app.buttons["Keys"].tap()
                let button = app.buttons[title]
                XCTAssertTrue(button.waitForExistence(timeout: 3) && button.isHittable)
                current(count)
                button.tap()
                handled(count + 1)
            }
            func draft(_ text: String, after count: Int, correcting: Bool = false) {
                current(count)
                app.openControls()
                app.buttons["Keyboard"].tap()
                let field = app.textFields["remoteDraft"]
                XCTAssertTrue(field.waitForExistence(timeout: 3))
                var index = count
                if correcting {
                    current(index)
                    app.buttons["Delete"].tap()
                    index += 1
                    handled(index)
                }
                current(index)
                app.sendDraft(text, field: field) { current(index) }
                handled(index + 1)
            }
            key("Select All", after: 1)
            draft("file:///private/tmp/mr" + route + "/port.htmx", after: 2)
            print("Address typo sent. Inspect the local target.")
            Thread.sleep(forTimeInterval: 10)
            draft("l", after: 3, correcting: true)
            print("Address corrected. Disable Control and check the exact file URL before granting again.")
            let loss = app.staticTexts["controlLoss"]
            XCTAssertTrue(loss.waitForExistence(timeout: 45))
            check()
            XCTAssertTrue(!control.exists && loss.label == "Control was turned off on the Mac.")
            print("Address disabled. Recheck the field on the Mac. Stop on any mismatch.")
            XCTAssertTrue(control.waitForExistence(timeout: 60))
            let next = try XCTUnwrap(live.value as? String)
            finalGrant = try XCTUnwrap(next.components(separatedBy: " · ").last)
            XCTAssertTrue(!finalGrant.isEmpty && finalGrant != grant && !loss.exists)
            current(0)
            print("Address regranted. Final independent destination check before Return.")
            Thread.sleep(forTimeInterval: 12)
            key("Return", after: 0)
            try verifyText("Bluebird Pier", app: app, surface: surface) { current(1) }
            print("Address destination verified. Stop sharing.")
        } else {
            print("Address tap complete. Control retained: \(continued). Toolbar changed: \(changed == 2). Check Mac focus and Stop.")
        }
        // Defer the verdict until the incident is safe. If the operator misses
        // Stop, prefer the normal Disconnect UI over emergency termination.
        let stopped = off.waitForExistence(timeout: 45)
        foreground()
        if stopped {
            app.buttons["Disconnect"].tap()
        } else if live.exists && app.buttons["Controls"].isHittable {
            app.openControls()
            foreground()
            app.buttons["Disconnect"].tap()
        }
        XCTAssertTrue(reconnect.waitForExistence(timeout: 5) || app.buttons["Back"].exists)
        foreground()
        XCTAssertFalse(control.exists || live.exists || surface.exists)
        XCTAssertTrue(app.buttons["Control report"].waitForExistence(timeout: 4))
        app.buttons["Control report"].tap()
        let grants = try archivePhoneReport(app)
        let detail = app.staticTexts["controlReport"].label
        app.buttons["Done"].tap()
        if route == nil {
            XCTAssertTrue(grants == [grant])
            XCTAssertTrue(detail.contains("peer stopped trigger=none actions=1 handled=1 keyboard=0 "))
        } else {
            XCTAssertTrue(grants == [finalGrant] && finalGrant != grant)
            XCTAssertTrue(detail.contains("peer stopped trigger=none actions=1 handled=1 keyboard=1 "))
        }
        XCTAssertTrue(stopped && received && continued && changed == 2)
    }

    // Only the page body. The operator checks the edition, checkbox
    // transition and resulting ticket on the Mac independently.
    private func exerciseTicket(_ app: XCUIApplication, edition: String, backing: CGImagePropertyOrientation,
                                grant: String, fieldRefusal: Bool, check: () -> Void) throws {
        let live = app.staticTexts["liveView"], control = app.staticTexts["Control on"]
        let surface = app.otherElements["streamSurface"], screen = app.frame
        let context = CIContext()
        func current(_ n: Int) {
            check()
            XCTAssertTrue(!grant.isEmpty && app.staticTexts["desktopControl"].exists)
            XCTAssertEqual(live.value as? String, "Sent \(n) · " + grant)
            XCTAssertEqual(control.value as? String, "Acknowledged \(n)")
        }
        func receipt(_ n: Int) {
            let expected = NSPredicate(format: "value == %@", "Acknowledged \(n)")
            let wait = XCTNSPredicateExpectation(predicate: expected, object: control)
            XCTAssertEqual(XCTWaiter.wait(for: [wait], timeout: 4), .completed)
            current(n)
            print("Form action \(n) acknowledged. Check Mac.")
        }
        func read(_ label: String, _ n: Int) throws -> CGPoint {
            try verifyText(label, app: app, surface: surface, enlarge: true) { current(n) }
        }
        func tap(_ x: CGFloat, _ y: CGFloat, after n: Int, expectReceipt: Bool = true) throws {
            let point = try read(edition, n)
            let scale = screen.height / 1080
            XCTAssertEqual(point.x, screen.midX - 444 * scale, accuracy: 5)
            XCTAssertEqual(point.y, 340 * scale, accuracy: 4)
            current(n)
            if !expectReceipt {
                XCTAssertTrue(app.staticTexts["Double-click"].exists && !app.buttons["Click"].exists)
            }
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: screen.midX + (x - 960) * scale, dy: y * scale)).tap()
            if expectReceipt { receipt(n + 1) }
        }
        func square(_ n: Int, checked: Bool) throws {
            for _ in 0..<2 {
                current(n)
                let shot = try XCTUnwrap(UIImage(data: XCUIScreen.main.screenshot().pngRepresentation)?.cgImage)
                let image = CIImage(cgImage: shot).oriented(backing)
                let scale = 1080 / image.extent.height
                let page = image.transformed(by: .init(scaleX: scale, y: scale))
                let rect = CGRect(x: floor(page.extent.midX) - 526, y: 524, width: 24, height: 24)
                var bytes = [UInt8](repeating: 0, count: 24 * 24)
                context.render(page, toBitmap: &bytes, rowBytes: 24, bounds: rect,
                               format: .L8, colorSpace: CGColorSpaceCreateDeviceGray())
                let dark = bytes.filter { $0 < 180 }.count
                print("Form checkbox dark pixels", dark)
                if checked { XCTAssertGreaterThan(dark, 200) } else { XCTAssertLessThan(dark, 40) }
            }
        }
        try square(0, checked: false)
        try tap(446, 544, after: 0)
        Thread.sleep(forTimeInterval: 8)
        try square(1, checked: true)
        try tap(525, 610, after: 1)
        _ = try read("/ North / Bicycle", 2)
        current(2)
        if fieldRefusal {
            print("Ticket verified. Check the Mac before the single Boat field tap.")
            Thread.sleep(forTimeInterval: 8)
            try tap(625, 402, after: 2)
            let skipped = app.staticTexts["skippedField"]
            XCTAssertTrue(skipped.waitForExistence(timeout: 3))
            XCTAssertEqual(skipped.label, "Field skipped. Tap another item.")
            current(3)
            app.checkControls(keyboard: false)
            try square(3, checked: true)
            XCTAssertTrue(skipped.exists)
            print("Field skipped. Check the unchanged field, focus and ticket on the Mac.")
            Thread.sleep(forTimeInterval: 8)
            XCTAssertTrue(skipped.exists)
            try tap(446, 544, after: 3)
            XCTAssertFalse(skipped.exists)
            Thread.sleep(forTimeInterval: 8)
            try square(4, checked: false)
            try tap(525, 610, after: 4)
            _ = try read("/ North / Walk", 5)
            current(5)
            print("Recovered ticket verified. Check Mac before the refused modified click.")
            Thread.sleep(forTimeInterval: 8)
            app.openControls()
            XCTAssertTrue(app.buttons["Keyboard"].exists && !app.buttons["Keyboard"].isEnabled)
            app.buttons["Click"].tap()
            let double = app.buttons["Double-click"]
            XCTAssertTrue(double.waitForExistence(timeout: 3) && double.isHittable)
            current(5)
            double.tap()
            XCTAssertTrue(app.staticTexts["Double-click"].waitForExistence(timeout: 3))
            XCTAssertFalse(app.buttons["Click"].exists)
            try tap(625, 402, after: 5, expectReceipt: false)
        }
    }

    // The operator verifies one local tab with exactly one known Back step.
    // Never issue a second Back unless the intervening Forward was verified.
    private func historyRoundTrip(_ app: XCUIApplication, backing: CGImagePropertyOrientation,
                                  grant: String, check: () -> Void) throws {
        let surface = app.otherElements["streamSurface"], live = app.staticTexts["liveView"]
        let control = app.staticTexts["Control on"], screen = app.frame
        let scale = screen.height / 1080
        let context = CIContext()
        func current(_ count: Int) {
            check()
            XCTAssertTrue(control.exists && app.staticTexts["desktopControl"].exists)
            XCTAssertTrue(live.value as? String == "Sent \(count) · " + grant)
        }
        func edition(after index: Int, differentFrom previous: String? = nil) throws -> String {
            for _ in 0..<5 {
                current(index)
                let pixels = try XCTUnwrap(UIImage(data: XCUIScreen.main.screenshot().pngRepresentation)?.cgImage)
                let upright = CIImage(cgImage: pixels).oriented(backing)
                let fit = upright.extent.height / 1080
                let rect = CGRect(x: upright.extent.midX - 550 * fit, y: upright.extent.height - 330 * fit,
                                  width: 250 * fit, height: 60 * fit)
                let crop = upright.cropped(to: rect).transformed(by: .init(scaleX: 2, y: 2))
                let image = try XCTUnwrap(context.createCGImage(crop, from: crop.extent))
                let request = VNRecognizeTextRequest()
                request.usesLanguageCorrection = false
                try VNImageRequestHandler(cgImage: image).perform([request])
                let lines = request.results?.compactMap { $0.topCandidates(1).first?.string } ?? []
                if lines.count == 1, let label = lines.first, label != previous,
                   label.range(of: "^Edition [2-8][0-9]{3}$", options: .regularExpression) != nil {
                    try verifyText(label, app: app, surface: surface, enlarge: true) { current(index) }
                    print("History verified", label)
                    return label
                }
                Thread.sleep(forTimeInterval: 0.3)
            }
            XCTFail("No confirmed edition")
            throw CocoaError(.fileReadUnknown)
        }
        func tap(_ x: CGFloat, sequence: Int, heading: String) throws {
            current(sequence - 1)
            let point = CGVector(dx: (screen.midX + (x - 960) * scale) / screen.width, dy: 69 / 1080)
            app.coordinate(withNormalizedOffset: point).tap()
            let match = NSPredicate(format: "value == %@", "Acknowledged \(sequence)")
            let ack = XCTNSPredicateExpectation(predicate: match, object: control)
            XCTAssertEqual(XCTWaiter.wait(for: [ack], timeout: 4), .completed)
            try verifyText(heading, app: app, surface: surface) { current(sequence) }
            print("History step", sequence, "verified", heading)
            Thread.sleep(forTimeInterval: 7)
        }
        let local = "Bluebird Pier", start = "The morning ferry"
        _ = try edition(after: 0)
        try tap(585, sequence: 1, heading: start)
        try tap(622, sequence: 2, heading: local)
        let before = try edition(after: 2)
        try tap(1214, sequence: 3, heading: local)
        _ = try edition(after: 3, differentFrom: before)
        try tap(585, sequence: 4, heading: start)
        try tap(622, sequence: 5, heading: local)
    }

    func testScrollAndLink() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["READING_ONLY"] == "1")
        try scrollAndLink(display: false)
    }

    func testClearedDisplayScrollAndLink() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["CLEARED_DISPLAY_READING"] == "1" && env["READING_ONLY"] == nil)
        try scrollAndLink(display: true)
    }

}

private extension XCTestCase {
    func scrollAndLink(display: Bool, connected: XCUIApplication? = nil,
                       dockRotation: CGImagePropertyOrientation? = nil, pinned: String? = nil,
                       preceding: Int = 0, scrollFirst: Bool = false) throws {
        continueAfterFailure = false
        let app = connected ?? XCUIApplication()
        if connected == nil { launchForMeasurement(app) }
        let reconnect = app.buttons[display ? "Reconnect" : "readingOnly"]
        let target = display ? "Main display" : "Reading trial"
        let control = app.staticTexts["Control on"]
        let live = app.staticTexts["liveView"]
        let surface = app.otherElements["streamSurface"]
        let ordinary = ProcessInfo.processInfo.environment["ORDINARY_DESKTOP"] == "1"
        let roundTrip = ordinary && display && connected == nil
        let lengths = ProcessInfo.processInfo.environment["CHECK_LENGTHS"] == "1"
        guard !lengths || roundTrip else { return XCTFail("Use the isolated article on the ordinary desktop") }
        let drawer = ProcessInfo.processInfo.environment["CHECK_DRAWER"] == "1"
        guard !drawer || roundTrip && !lengths else { return XCTFail("Use the standalone desktop article") }
        let shortStrokes = roundTrip || dockRotation != nil
        var grant = pinned
        func foreground() {
            XCTAssertEqual(app.state, .runningForeground)
            XCTAssertFalse(app.alerts.firstMatch.exists)
        }
        let off = app.staticTexts["viewOff"]
        if connected == nil {
            XCTAssertTrue(reconnect.waitForExistence(timeout: 8))
            foreground()
            if roundTrip && app.frame.width < app.frame.height {
                XCUIDevice.shared.orientation = .landscapeLeft
                foreground()
            }
            reconnect.tap()
            XCTAssertTrue(off.waitForExistence(timeout: 10))
            print("Reading connected. Requested target", target)
            XCTAssertTrue(live.waitForExistence(timeout: 45))
            XCTAssertFalse(control.exists)
        }
        XCTAssertTrue(live.label == "Live · " + target && surface.exists)
        let frame = surface.frame
        let screen = app.frame
        let orientation = XCUIDevice.shared.orientation
        XCTAssertTrue(screen.contains(frame) && frame.height > 120)
        if roundTrip { XCTAssertTrue(frame == screen && screen.width / screen.height > 16.0 / 9.0) }
        func check(granted: Bool) {
            foreground()
            XCTAssertTrue(live.exists && live.label == "Live · " + target)
            XCTAssertEqual(control.exists, granted)
            if let grant {
                XCTAssertTrue(app.staticTexts["desktopControl"].exists &&
                              (live.value as? String)?.hasSuffix(" · " + grant) == true)
            }
            XCTAssertEqual(surface.frame, frame)
            XCTAssertEqual(XCUIDevice.shared.orientation, orientation)
            XCTAssertFalse(app.textFields["remoteDraft"].exists || app.keyboards.firstMatch.exists)
        }

        let first = "The morning ferry"
        let pier = "Boarding pier"
        let link = "Cross the bay"
        let last = "Juniper Harbor"
        let context = CIContext()
        var rotation = dockRotation
        func read(granted: Bool = true, recheck: (pier: CGPoint, link: CGPoint)? = nil) throws -> [String: CGPoint] {
            check(granted: granted)
            let image = try XCTUnwrap(UIImage(data: XCUIScreen.main.screenshot().pngRepresentation)?.cgImage)
            check(granted: granted)
            let aligned = (screen.width > screen.height) == (image.width > image.height)
            let rotations: [CGImagePropertyOrientation] = rotation.map { [$0] } ?? (aligned ? [.up, .down] : [.right, .left])
            for direction in rotations {
                let upright = CIImage(cgImage: image).oriented(direction)
                let (matches, dot, pixels) = try readArticle(upright, context: context, screen: screen, frame: frame,
                                                            shortStrokes: shortStrokes)
                XCTAssertTrue(matches.values.allSatisfy { $0.count == 1 })
                var points = matches.compactMapValues(\.first)
                if dockRotation != nil, points[pier] != nil {
                    print("Reading pier", points[link] != nil ? "exact" : dot ? "punctuation" : "no link")
                }
                if let prior = recheck {
                    let target = try ReadingPixels.freshLink(piers: matches[pier] ?? [],
                        links: matches[link] ?? [], prior: prior) {
                        try ReadingPixels.link(in: upright, context: context, screen: screen.size,
                                               surface: frame, near: prior.link)
                    }
                    print("Reading fresh page", points[link] == nil ? "close" : "wide", target != nil)
                    if !display && target == nil {
                        let evidence = XCTAttachment(image: UIImage(cgImage: pixels))
                        evidence.name = "Restricted article recheck"
                        evidence.lifetime = .keepAlways
                        self.add(evidence)
                    }
                    points[link] = try XCTUnwrap(target)
                }
                if roundTrip && rotation == nil {
                    guard let heading = points[first], ReadingPixels.departure(heading, on: screen) else { continue }
                }
                if rotation != nil || points[first] != nil {
                    rotation = direction
                    return points
                }
            }
            return [:]
        }
        func at(_ point: CGPoint) -> XCUICoordinate {
            XCTAssertTrue(frame.insetBy(dx: 5, dy: 5).contains(point))
            return app.coordinate(withNormalizedOffset: CGVector(dx: point.x / screen.width, dy: point.y / screen.height))
        }

        let initial = try read(granted: connected != nil)
        XCTAssertTrue(initial.count == 1 && initial[first] != nil)
        if connected == nil { print("Reading departure verified. Waiting for session grant.") }
        XCTAssertTrue(control.waitForExistence(timeout: 60))
        if ordinary { XCTAssertTrue(display && app.staticTexts["desktopControl"].exists) }
        if roundTrip {
            let start = try XCTUnwrap(live.value as? String)
            XCTAssertTrue(start.hasPrefix("Sent 0 · "))
            grant = try XCTUnwrap(start.components(separatedBy: " · ").last)
            XCTAssertFalse(grant == "")
        }
        if !scrollFirst {
            app.checkControls(next: connected == nil || dockRotation != nil ? nil : "TextEdit", keyboard: ordinary)
        }
        var page = try read()
        let departure = try XCTUnwrap(page[first])
        XCTAssertEqual(departure.y, try XCTUnwrap(initial[first]).y, accuracy: 3)
        if drawer {
            let label = try XCTUnwrap(grant)
            func localOnly() {
                check(granted: true)
                XCTAssertTrue(live.value as? String == "Sent 0 · " + label)
                XCTAssertEqual(control.value as? String, "Acknowledged 0")
            }
            // Start between the two buttons, never on Disconnect or Done.
            localOnly()
            app.openControls(swipe: true)
            let left = app.buttons["Disconnect"].frame
            let right = app.buttons["Done"].frame
            XCTAssertTrue(frame.contains(left) && frame.contains(right) && left.width > 0 && right.width > 0)
            XCTAssertEqual(left.midY, right.midY, accuracy: 3)
            XCTAssertGreaterThan(right.minX - left.maxX, 80)
            let grip = CGPoint(x: (left.maxX + right.minX) / 2, y: left.midY)
            localOnly()
            at(grip).press(forDuration: 0.05, thenDragTo: at(CGPoint(x: grip.x, y: grip.y + 65)))
            XCTAssertTrue(app.buttons["Done"].waitForNonExistence(timeout: 3))
            XCTAssertTrue(app.buttons["Controls"].isHittable)
            localOnly()
            surface.pinch(withScale: 1.12, velocity: 1)
            let enlarged = try XCTUnwrap(read()[first])
            XCTAssertLessThan(enlarged.y, departure.y - 4)
            localOnly()
            // Locate a real black margin before the local one-finger pan.
            let shot = try XCTUnwrap(UIImage(data: XCUIScreen.main.screenshot().pngRepresentation)?.cgImage)
            let image = CIImage(cgImage: shot).oriented(try XCTUnwrap(rotation))
            let strip = image.transformed(by: CGAffineTransform(scaleX: screen.width / image.extent.width,
                                                               y: screen.height / image.extent.height))
            var samples = [UInt8](repeating: 0, count: 100 * 4)
            context.render(strip, toBitmap: &samples, rowBytes: samples.count,
                           bounds: CGRect(x: 0, y: floor(frame.midY), width: 100, height: 1),
                           format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
            let edge = try XCTUnwrap((0..<100).first { x in samples[(4*x)...(4*x+2)].contains { $0 > 15 } })
            XCTAssertTrue((30...70).contains(edge), "Recheck zoomed letterbox")
            // Keep the entire stroke below the landscape camera cutout.
            let margin = CGPoint(x: CGFloat(edge) * 0.65, y: frame.height * 0.70)
            localOnly()
            at(margin).press(forDuration: 0.05, thenDragTo: at(CGPoint(x: margin.x, y: margin.y + 55)))
            let shifted = try XCTUnwrap(read()[first])
            XCTAssertGreaterThan(shifted.y, enlarged.y + 6)
            XCTAssertEqual(shifted.x, enlarged.x, accuracy: 3)
            localOnly()
            print("Reading drawer and margin pan verified. Check zero scroll on Mac.")
            Thread.sleep(forTimeInterval: 6)
            localOnly()
            app.openControls()
            app.buttons["Fit"].tap()
            let reset = try XCTUnwrap(read()[first])
            XCTAssertLessThan(hypot(reset.x - departure.x, reset.y - departure.y), 3)
            localOnly()
        }
        let bottom = CGPoint(x: frame.midX, y: frame.minY + frame.height * 0.81)
        let top = CGPoint(x: frame.midX, y: frame.minY + frame.height * 0.43)
        XCTAssertLessThan(departure.y, bottom.y)
        // Preserve the phone report before failing a visual assertion.
        // Unexpected targets and alerts still use emergency teardown.
        var ends = [1, 2]
        func finishReading(count: Int) throws {
            let stopped = off.waitForExistence(timeout: 35)
            foreground()
            if !stopped && grant != nil && live.exists && app.buttons["Controls"].isHittable {
                app.openControls()
                foreground()
            } else {
                XCTAssertTrue(stopped)
                XCTAssertFalse(live.exists || surface.exists || control.exists)
            }
            app.buttons["Disconnect"].tap()
            XCTAssertTrue(reconnect.waitForExistence(timeout: 5))
            if let grant {
                foreground()
                XCTAssertTrue(app.buttons["Control report"].waitForExistence(timeout: 4))
                app.buttons["Control report"].tap()
                let grants = try archivePhoneReport(app)
                let detail = app.staticTexts["controlReport"].label
                app.buttons["Done"].tap()
                XCTAssertTrue(grants == [grant])
                XCTAssertTrue(detail.contains("peer stopped trigger=none actions=\(count) handled=\(count) keyboard=0 "))
                if drawer {
                    let lines = detail.split(separator: "\n")
                    XCTAssertEqual(lines.filter { $0.hasSuffix(" drawerOpen") }.count, 3)
                    XCTAssertEqual(lines.filter { $0.hasSuffix(" drawerClosed") }.count, 3)
                    let gestures = lines.filter { $0.contains("commands=") }
                    XCTAssertEqual(gestures.count, count + 2)
                    XCTAssertTrue(gestures[0].contains("direct pinch") && gestures[0].hasSuffix("commands=none"))
                    XCTAssertTrue(gestures[1].contains("direct pan") && gestures[1].contains("zoom margin ") &&
                                  gestures[1].hasSuffix("commands=none"))
                    for (index, line) in gestures.dropFirst(2).enumerated() {
                        let kind = index == count - 1 ? "tap" : "scroll"
                        XCTAssertTrue(line.contains("direct \(kind) ended fingers=1") &&
                                      line.hasSuffix("commands=\(index + 1)-\(index + 1)"))
                    }
                }
                if lengths {
                    let gestures = detail.split(separator: "\n").filter { $0.contains("commands=") }
                    XCTAssertEqual(gestures.count, 4)
                    XCTAssertEqual(ends.count, 4)
                    XCTAssertEqual(ends.last, count)
                    var start = 1
                    for (line, end) in zip(gestures, ends) {
                        XCTAssertTrue(line.contains("direct scroll ended fingers=1 overlay=false wide ") &&
                                      line.contains(" fit image ") && line.hasSuffix("commands=\(start)-\(end)"))
                        start = end + 1
                    }
                }
            }
            XCTAssertTrue(stopped)
        }

        var scrollCount = preceding
        for step in 1...(roundTrip ? 16 : 14) {
            let command = step + preceding
            check(granted: true)
            if let grant { XCTAssertTrue(live.value as? String == "Sent \(scrollCount) · " + grant) }
            let prior = control.value as? String
            // Keep the heading visible for a short swipe and its reversal
            // before continuing to the link. Never retry a missing receipt.
            let reverse = roundTrip && step == 2
            let short = CGPoint(x: bottom.x, y: bottom.y - (step == 1 || reverse ? 48 : 108))
            let end = shortStrokes ? short : top
            at(reverse ? end : bottom).press(forDuration: 0.05, thenDragTo: at(reverse ? bottom : end))
            #if DEBUG
            if shortStrokes {
                let ack = NSPredicate(format: "value == %@", "Acknowledged \(command)")
                let received = XCTNSPredicateExpectation(predicate: ack, object: control)
                XCTAssertEqual(XCTWaiter.wait(for: [received], timeout: 3), .completed)
            }
            #endif
            Thread.sleep(forTimeInterval: 0.35)
            check(granted: true)
            scrollCount = command
            if let grant { XCTAssertTrue(live.value as? String == "Sent \(command) · " + grant) }
            #if DEBUG
            let receipt = try XCTUnwrap(control.value as? String)
            XCTAssertTrue(receipt.hasPrefix("Acknowledged ") && receipt != prior)
            if shortStrokes { XCTAssertEqual(receipt, "Acknowledged \(command)") }
            print("Reading scroll " + receipt)
            #endif
            page = try read()
            if step == 1 {
                // An input receipt can precede the first updated video frame.
                // Observe the same stroke again without sending more input.
                let threshold = departure.y - (roundTrip ? 6 : 2)
                if shortStrokes {
                    for _ in 0..<3 {
                        guard let current = page[first], current.y >= threshold else { break }
                        page = try read()
                    }
                    #if DEBUG
                    XCTAssertEqual(control.value as? String, receipt)
                    #endif
                }
                if roundTrip && !(page[first].map { $0.y < threshold } ?? false) {
                    print("Reading displacement missing. Check the Mac and Stop.")
                    try finishReading(count: step)
                    return XCTFail("First swipe did not move the heading")
                }
                let shifted = try XCTUnwrap(page[first])
                XCTAssertLessThan(shifted.y, threshold)
                if lengths {
                    XCTAssertEqual(shifted.x, departure.x, accuracy: 3)
                    print("Reading short displacement in display points", (departure.y - shifted.y) * 1080 / frame.height)
                }
                print("Reading first scroll moved the heading.")
                if scrollFirst { app.checkControls(keyboard: ordinary) }
                if roundTrip { Thread.sleep(forTimeInterval: 6) }
            } else if reverse {
                for _ in 0..<3 {
                    if let current = page[first], abs(current.y - departure.y) <= 3 { break }
                    page = try read()
                }
                guard let heading = page[first], abs(heading.y - departure.y) <= 3 else {
                    print("Reading return missing. Check the Mac and Stop.")
                    try finishReading(count: step)
                    return XCTFail("Reverse swipe did not restore the heading")
                }
                print("Reading returned to departure. Check the Mac.")
                if lengths {
                    XCTAssertEqual(heading.x, departure.x, accuracy: 3)
                    print("Reading short residual in display points", (departure.y - heading.y) * 1080 / frame.height)
                }
                Thread.sleep(forTimeInterval: 6)
                if lengths {
                    // Cross the 120-point in-flight threshold. One gesture
                    // may send a movement and a final remainder on lift.
                    let marker = "Scroll to the boarding pier."
                    let current = { check(granted: true) }
                    let origin = try verifyText(marker, app: app, surface: surface, enlarge: true, check: current)
                    let upper = CGPoint(x: bottom.x, y: bottom.y - 174)
                    for returning in [false, true] {
                        current()
                        XCTAssertTrue(live.value as? String == "Sent \(scrollCount) · " + (grant ?? ""))
                        at(returning ? upper : bottom).press(forDuration: 0.05, thenDragTo: at(returning ? bottom : upper))
                        let sent = try XCTUnwrap(live.value as? String)
                        let total = try XCTUnwrap(Int(sent.split(separator: " ").dropFirst().first ?? ""))
                        XCTAssertTrue((scrollCount + 1...scrollCount + 2).contains(total))
                        let ack = NSPredicate(format: "value == %@", "Acknowledged \(total)")
                        let wait = XCTNSPredicateExpectation(predicate: ack, object: control)
                        XCTAssertEqual(XCTWaiter.wait(for: [wait], timeout: 4), .completed)
                        let moved = try verifyText(marker, app: app, surface: surface, enlarge: true, check: current)
                        XCTAssertEqual(moved.x, origin.x, accuracy: 3)
                        if returning { XCTAssertEqual(moved.y, origin.y, accuracy: 3) }
                        else { XCTAssertLessThan(moved.y, origin.y - 40) }
                        print("Reading long displacement in display points", (origin.y - moved.y) * 1080 / frame.height)
                        XCTAssertTrue(live.value as? String == sent)
                        print("Reading long swipe", returning ? "restored" : "advanced", total, "acknowledged")
                        ends.append(total)
                        scrollCount = total
                        Thread.sleep(forTimeInterval: 7)
                    }
                    print("Reading lengths verified. Stop sharing.")
                    return try finishReading(count: scrollCount)
                }
            }
            XCTAssertNil(page[last])
            if roundTrip && step <= 2 { continue }
            if page[pier] != nil, let target = page[link], target.y < frame.maxY - 20 { break }
        }
        let boarding = try XCTUnwrap(page[pier])
        let destination = try XCTUnwrap(page[link])
        XCTAssertLessThan(boarding.y, destination.y)
        print("Reading boarding and link verified. Check the Mac.")
        Thread.sleep(forTimeInterval: 6)
        XCTAssertLessThan(destination.y, frame.maxY - 20)
        let fresh = try read(recheck: (boarding, destination))
        let point = try XCTUnwrap(fresh[link])
        XCTAssertEqual(point.x, destination.x, accuracy: 2)
        XCTAssertEqual(point.y, destination.y, accuracy: 2)
        let freshBoarding = try XCTUnwrap(fresh[pier])
        XCTAssertEqual(freshBoarding.x, boarding.x, accuracy: 2)
        XCTAssertEqual(freshBoarding.y, boarding.y, accuracy: 2)
        XCTAssertNil(fresh[last])
        check(granted: true)
        if let grant { XCTAssertTrue(live.value as? String == "Sent \(scrollCount) · " + grant) }
        let before = control.value as? String
        at(point).tap()
        var matches = 0
        for _ in 0..<6 {
            let result = try read()
            matches = result[last] != nil && result[pier] == nil && result[link] == nil ? matches + 1 : 0
            if matches == 2 { break }
        }
        if roundTrip && matches != 2 {
            print("Reading arrival missing. Check the Mac and Stop.")
            try finishReading(count: scrollCount + 1)
            return XCTFail("Link did not show the destination twice")
        }
        XCTAssertEqual(matches, 2)
        #if DEBUG
        let after = try XCTUnwrap(control.value as? String)
        XCTAssertTrue(after.hasPrefix("Acknowledged ") && after != before)
        if let grant {
            XCTAssertTrue(after == "Acknowledged \(scrollCount + 1)" &&
                          live.value as? String == "Sent \(scrollCount + 1) · " + grant)
        }
        #endif
        if connected != nil { return }
        print("Reading arrival verified twice. Stop sharing on the Mac.")
        try finishReading(count: scrollCount + 1)
    }
}

private extension XCTestCase {
    // Operator supplies independently measured geometry. Confirm the
    // toolbar, margins and text on the phone before touching the title.
    func moveOnDisplay(_ app: XCUIApplication, text: String, check: () -> Void) throws {
        let env = ProcessInfo.processInfo.environment
        let x = try XCTUnwrap(Int(env["EDITOR_X"] ?? ""))
        let y = try XCTUnwrap(Int(env["EDITOR_Y"] ?? ""))
        let surface = app.otherElements["streamSurface"]
        let frame = surface.frame
        let fit = min(frame.width / 1920, frame.height / 1080)
        let rect = CGRect(x: frame.midX + (CGFloat(x) - 960) * fit, y: frame.midY + (CGFloat(y) - 540) * fit,
                          width: 610 * fit, height: 860 * fit)
        XCTAssertTrue(frame.contains(rect))
        check()
        try confirmWindow(app, rect: rect)
        let before = try verifyText(text, app: app, surface: surface, enlarge: true, check: check)
        XCTAssertTrue(rect.contains(before))
        func point(_ fraction: CGFloat) -> XCUICoordinate {
            let start = app.coordinate(withNormalizedOffset: .zero)
            return start.withOffset(CGVector(dx: rect.minX + fraction * rect.width, dy: rect.minY + 16 * fit))
        }
        let delta: CGFloat = x < 410 ? 0.20 : -0.20
        check()
        XCTAssertEqual(frame, surface.frame)
        print("Window moving after Undo. Check Mac displacement.")
        point(0.64).press(forDuration: 0.6, thenDragTo: point(0.64 + delta), withVelocity: .slow,
                         thenHoldForDuration: 0.05)
        let control = app.staticTexts["Control on"]
        let renewed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND value == %@",
                                                                       "Acknowledged 0"), object: control)
        XCTAssertEqual(XCTWaiter.wait(for: [renewed], timeout: 12), .completed)
        check()
        XCTAssertEqual(frame, surface.frame)
        let after = try verifyText(text, app: app, surface: surface, enlarge: true, check: check)
        XCTAssertEqual(after.x - before.x, delta * rect.width, accuracy: 3)
        XCTAssertEqual(after.y, before.y, accuracy: 3)
        try confirmWindow(app, rect: rect.offsetBy(dx: after.x - before.x, dy: after.y - before.y))
    }


    // The blank, dark TextEdit fixture has a bright formatting toolbar at
    // the top and a uniform empty document. Determine backing orientation
    // from those pixels and require black margins beside the fitted window.
    func locate(_ app: XCUIApplication, frame: CGRect) throws -> CGRect {
        let width = 610.0, height = 860.0
        let fit = min(frame.width / width, frame.height / height)
        let rect = CGRect(x: frame.midX - width * fit / 2, y: frame.midY - height * fit / 2,
                          width: width * fit, height: height * fit)
        XCTAssertTrue(frame.width > rect.width + 40 && rect.height > 165)
        try confirmWindow(app, rect: rect)
        return rect
    }

    @discardableResult
    func confirmWindow(_ app: XCUIApplication, rect: CGRect, desktop: Bool = false) throws -> CGImagePropertyOrientation {
        let screen = app.frame
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        let image = try XCTUnwrap(UIImage(data: XCUIScreen.main.screenshot().pngRepresentation)?.cgImage)
        let upright: [CGImagePropertyOrientation] = image.width < image.height ? [.right, .left] : [.up, .down]
        let context = CIContext()
        var matches = [CGImagePropertyOrientation]()
        for orientation in upright {
            let source = CIImage(cgImage: image).oriented(orientation)
            let sx = source.extent.width / screen.width, sy = source.extent.height / screen.height
            func sample(_ region: CGRect) -> (average: Int, bright: Int) {
                let patch = CGRect(x: region.minX * sx, y: (screen.height - region.maxY) * sy,
                                   width: region.width * sx, height: region.height * sy).integral
                let count = Int(patch.width * patch.height)
                var bytes = [UInt8](repeating: 0, count: count)
                context.render(source, toBitmap: &bytes, rowBytes: Int(patch.width), bounds: patch,
                               format: .L8, colorSpace: CGColorSpaceCreateDeviceGray())
                return (bytes.reduce(0) { $0 + Int($1) } / count, bytes.filter { $0 > 105 }.count)
            }
            let toolbar = sample(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height * 0.12))
            // The desktop picture can include the pointer at window center.
            let band = desktop ? rect.minY + rect.height * 0.68 : rect.midY
            let blank = sample(CGRect(x: rect.minX + 5, y: band, width: rect.width - 10, height: 25))
            let left = sample(CGRect(x: rect.minX - 12, y: band, width: 8, height: 25))
            let right = sample(CGRect(x: rect.maxX + 4, y: band, width: 8, height: 25))
            if desktop {
                // The cleared desktop has wallpaper, unlike a filtered window.
                // Check both sides and the lower edge against the empty body.
                let inside = sample(CGRect(x: rect.midX, y: rect.maxY - 12, width: 25, height: 8))
                let below = sample(CGRect(x: rect.midX, y: rect.maxY + 4, width: 25, height: 8))
                if toolbar.bright > 15 && toolbar.average > blank.average && blank.bright == 0 &&
                    blank.average > 10 && abs(inside.average - blank.average) < 8 &&
                    [left, right, below].allSatisfy({ abs($0.average - blank.average) >= 8 }) { matches.append(orientation) }
                continue
            }
            if toolbar.bright > 15 && toolbar.average > blank.average && blank.bright == 0 &&
                blank.average > 10 && left.average < 5 && right.average < 5 { matches.append(orientation) }
        }
        XCTAssertEqual(matches.count, 1)
        return try XCTUnwrap(matches.first)
    }
}

final class WindowDragTests: XCTestCase {
    // Inspect only the final grant. An older completed move is expected
    // before an interrupted return and cannot prove that it started.
    private func interrupted(_ report: String, label: String, cause: String) -> Bool {
        let sections = report.components(separatedBy: "\nv1 ")
        guard let current = sections.first, current.hasPrefix("v1 " + label + " " + cause + " trigger=none "),
              sections.dropFirst().allSatisfy({ !$0.hasPrefix(label + " ") }) else { return false }
        let actions = current.split(separator: "\n").dropFirst().compactMap { line in
            line.split(separator: " ").dropFirst().first
        }
        guard let begin = actions.firstIndex(of: "begin#1") else { return false }
        return actions.dropFirst(begin + 1).contains { $0.hasPrefix("move#") } &&
            !actions.contains { $0.hasPrefix("drop#") || $0.hasPrefix("end#") }
    }

    func testInterruptedReportNeedsActiveMovementOnThisGrant() {
        let head = "v1 ab peer stopped trigger=none actions=2"
        let begin = "\n<1s begin#1", move = "\n<1s move#2-3"
        let prior = "\nv1 cd transition switching trigger=none" + begin + move
        func matches(_ text: String) -> Bool { interrupted(text, label: "ab", cause: "peer stopped") }
        XCTAssertTrue(matches(head + begin + move + prior + "\n<1s drop#4"))
        XCTAssertFalse(matches(head + begin + prior))
        XCTAssertFalse(matches(head + move))
        XCTAssertFalse(matches(head + begin + move + "\n<1s drop#4"))
        XCTAssertFalse(matches(head + begin + move + "\n<1s end#4"))
        XCTAssertFalse(matches("v1 cd peer stopped trigger=none actions=2" + begin + move))
    }

    func testDesktopWindowGeometry() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["DESKTOP_GEOMETRY"] == "1")
        continueAfterFailure = false
        let x = try XCTUnwrap(Int(env["EDITOR_X"] ?? "")), y = try XCTUnwrap(Int(env["EDITOR_Y"] ?? ""))
        let ordinary = env["ORDINARY_DESKTOP"] == "1"
        let interrupt = env["INTERRUPT_DRAG"]
        let body = interrupt == "editor"
        let disconnect = env["DISCONNECT_DRAG"] == "1"
        XCTAssertTrue((160...500).contains(x) && (50...100).contains(y) || ordinary && x == 242 && y == 106)
        XCTAssertTrue(interrupt == nil || interrupt == "title" || ordinary && body)
        XCTAssertFalse(disconnect && !body)
        let app = XCUIApplication()
        launchForMeasurement(app)
        // Never perform another drag on failure. Close only our own
        // foreground runner session, leaving any system prompt untouched.
        addTeardownBlock {
            if app.state == .runningForeground, !app.alerts.firstMatch.exists,
               app.staticTexts["liveView"].exists || app.staticTexts["authenticated"].exists {
                app.terminate()
            }
        }
        let reconnect = app.buttons["Reconnect"], live = app.staticTexts["liveView"]
        let control = app.staticTexts["Control on"], surface = app.otherElements["streamSurface"]
        let off = app.staticTexts["viewOff"]
        XCTAssertTrue(reconnect.waitForExistence(timeout: 10))
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        reconnect.tap()
        XCTAssertTrue(off.waitForExistence(timeout: 10))
        XCTAssertTrue(live.waitForExistence(timeout: 60))
        let frame = surface.frame
        XCTAssertEqual(frame, app.frame)
        XCTAssertGreaterThan(frame.width, frame.height)
        let fit = min(frame.width / 1920, frame.height / 1080)
        var rect = CGRect(x: frame.midX + (CGFloat(x) - 960) * fit, y: frame.midY + (CGFloat(y) - 540) * fit,
                          width: 610 * fit, height: 860 * fit)
        func check(_ granted: Bool) throws {
            XCTAssertEqual(app.state, .runningForeground)
            XCTAssertFalse(app.alerts.firstMatch.exists)
            XCTAssertEqual(live.label, "Live · Main display")
            XCTAssertEqual(control.exists, granted)
            XCTAssertEqual(app.staticTexts["desktopControl"].exists, granted)
            XCTAssertEqual(surface.frame, frame)
            XCTAssertTrue(frame.contains(rect))
            try confirmWindow(app, rect: rect, desktop: true)
        }
        try check(false)
        print("Desktop editor verified.", interrupt ?? "roundtrip", disconnect ? "Disconnect" : "Stop",
              "Waiting for desktop grant.")
        XCTAssertTrue(control.waitForExistence(timeout: 75))
        var grants = [String]()
        func freshGrant() throws {
            guard ordinary else { return }
            let stamp = try XCTUnwrap(live.value as? String)
            let label = String(stamp.dropFirst("Sent 0 · ".count))
            XCTAssertTrue(stamp.hasPrefix("Sent 0 · ") && !label.isEmpty && !grants.contains(label))
            grants.append(label)
        }
        try freshGrant()
        func position(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
        }
        func change(resize: Bool, dx: CGFloat, dy: CGFloat) throws {
            try check(true)
            let old = try XCTUnwrap(live.value as? String)
            if let label = grants.last { XCTAssertTrue(old == "Sent 0 · " + label) }
            let start = resize ? position(rect.maxX - 14 * fit, rect.maxY - 14 * fit)
                               : position(rect.minX + 0.64 * rect.width, rect.minY + 16 * fit)
            let end = start.withOffset(CGVector(dx: dx * fit, dy: dy * fit))
            start.press(forDuration: 0.6, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.05)
            let fresh = NSPredicate(format: "value BEGINSWITH %@ AND value != %@", "Sent 0 · ", old)
            let ready = XCTNSPredicateExpectation(predicate: fresh, object: live)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 12), .completed)
            if resize { rect.size = CGSize(width: rect.width + dx * fit, height: rect.height + dy * fit) }
            else { rect = rect.offsetBy(dx: dx * fit, dy: dy * fit) }
            try check(true)
            try freshGrant()
            print("Desktop window verified", resize ? "resize" : "move", Int(dx), Int(dy))
            Thread.sleep(forTimeInterval: 8)
        }
        if interrupt != nil {
            // A pending title move commits on lift. A drag in the empty
            // editor holds a native mouse button and needs a real release.
            if !body {
                XCTAssertTrue(x >= 260 || ordinary && x == 242)
                try change(resize: false, dx: -100, dy: 0)
            }
            try check(true)
            if let label = grants.last { XCTAssertTrue(live.value as? String == "Sent 0 · " + label) }
            let start = body ? position(rect.minX + rect.width * 0.30, rect.midY)
                             : position(rect.minX + 0.64 * rect.width, rect.minY + 16 * fit)
            let end = start.withOffset(CGVector(dx: (body ? 200 : 100) * fit, dy: 0))
            print("Desktop drag starting.", disconnect ? "Disconnect during movement." : "Stop during movement.")
            start.press(forDuration: 0.6, thenDragTo: end, withVelocity: XCUIGestureVelocity(rawValue: 3),
                        thenHoldForDuration: 0.05)
            XCTAssertTrue((disconnect ? app.buttons["Back"] : off).waitForExistence(timeout: 2))
        } else {
            try change(resize: true, dx: -72, dy: -72)
            try change(resize: true, dx: 72, dy: 72)
            try change(resize: false, dx: 100, dy: 0)
            try change(resize: false, dx: -100, dy: 0)
            print("Desktop geometry restored. Stop sharing.")
            XCTAssertTrue(off.waitForExistence(timeout: 40))
        }
        XCTAssertFalse(control.exists || surface.exists || live.exists || app.staticTexts["desktopControl"].exists)
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        app.buttons[disconnect ? "Back" : "Disconnect"].tap()
        XCTAssertTrue(reconnect.waitForExistence(timeout: 5))
        if ordinary {
            XCTAssertTrue(app.buttons["Control report"].waitForExistence(timeout: 4))
            app.buttons["Control report"].tap()
            let labels = try archivePhoneReport(app)
            let report = app.staticTexts["controlReport"].label
            let cause = disconnect ? "lifecycle disconnected" : "peer stopped"
            let final = try XCTUnwrap(grants.last)
            XCTAssertTrue(labels.first == final)
            XCTAssertTrue(report.hasPrefix("v1 " + final + " " + cause + " trigger=none "))
            if interrupt != nil { XCTAssertTrue(interrupted(report, label: final, cause: cause)) }
            app.buttons["Done"].tap()
            XCTAssertTrue(reconnect.waitForExistence(timeout: 4) && reconnect.isHittable)
            reconnect.tap()
            XCTAssertTrue(off.waitForExistence(timeout: 10))
            XCTAssertFalse(live.exists || control.exists || surface.exists || app.staticTexts["desktopControl"].exists)
            XCTAssertTrue(app.state == .runningForeground && !app.alerts.firstMatch.exists)
            app.buttons["Disconnect"].tap()
            XCTAssertTrue(reconnect.waitForExistence(timeout: 5))
        }
    }

    func testMoveScratchWindow() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SCRATCH_DRAG"] == "1")
        continueAfterFailure = false
        let app = XCUIApplication()
        launchForMeasurement(app)
        let reconnect = app.buttons["textEditOnly"]
        let control = app.staticTexts["Control on"]
        let live = app.staticTexts["liveView"]
        let surface = app.otherElements["streamSurface"]
        func foreground() {
            XCTAssertEqual(app.state, .runningForeground)
            XCTAssertFalse(app.alerts.firstMatch.exists)
        }
        XCTAssertTrue(reconnect.waitForExistence(timeout: 8))
        foreground()
        reconnect.tap()
        let off = app.staticTexts["viewOff"]
        XCTAssertTrue(off.waitForExistence(timeout: 10))
        print("Window connected. Share TextEdit only.")
        XCTAssertTrue(live.waitForExistence(timeout: 45))
        XCTAssertTrue(surface.exists && live.label.contains("TextEdit"))
        let orientation = XCUIDevice.shared.orientation
        func verify(_ granted: Bool) {
            foreground()
            XCTAssertTrue(live.exists && live.label.contains("TextEdit") && surface.exists)
            XCTAssertEqual(XCUIDevice.shared.orientation, orientation)
            XCTAssertEqual(granted, control.exists)
        }
        verify(false)
        let initial = surface.frame
        _ = try locate(app, frame: initial)
        print("Window verified. Waiting for session grant.")
        XCTAssertTrue(control.waitForExistence(timeout: 60))
        verify(true)
        let frame = surface.frame
        XCTAssertEqual(frame, initial)
        let rect = try locate(app, frame: frame)
        let interrupt = ProcessInfo.processInfo.environment["INTERRUPT_DRAG"]
        let body = interrupt == "editor"
        func coordinate(_ x: CGFloat) -> XCUICoordinate {
            let y = body ? rect.midY : rect.minY + rect.height * 16 / 860
            let location = CGPoint(x: rect.minX + x * rect.width, y: y)
            XCTAssertTrue(rect.contains(location))
            return app.coordinate(withNormalizedOffset: CGVector(dx: location.x / app.frame.width,
                                                                  dy: location.y / app.frame.height))
        }
        let begin = coordinate(body ? 0.30 : 0.62), end = coordinate(body ? 0.70 : 0.90)
        verify(true)
        XCTAssertEqual(surface.frame, frame)
        if let interrupt {
            XCTAssertTrue(body || interrupt == "title")
            print("Window drag starting. Stop on the Mac during movement.")
            begin.press(forDuration: 0.60, thenDragTo: end,
                        withVelocity: XCUIGestureVelocity(rawValue: 4), thenHoldForDuration: 0.05)
            XCTAssertTrue(off.waitForExistence(timeout: 2))
            XCTAssertFalse(live.exists || surface.exists || control.exists)
            foreground()
            app.buttons["Disconnect"].tap()
            XCTAssertTrue(reconnect.waitForExistence(timeout: 5))
            return
        }
        begin.press(forDuration: 0.60, thenDragTo: coordinate(0.82), withVelocity: .slow, thenHoldForDuration: 0.05)
        // An unclosed drag would time out and revoke the grant after one second.
        Thread.sleep(forTimeInterval: 1.5)
        verify(true)
        #if DEBUG
        let count = try XCTUnwrap((control.value as? String)?.split(separator: " ").last.flatMap { Int($0) })
        XCTAssertGreaterThanOrEqual(count, 3)
        print("Window drag receipts", count)
        #endif
        XCTAssertEqual(try locate(app, frame: surface.frame), rect)
        print("Window gesture finished. Verify Mac displacement and stop.")
        XCTAssertTrue(off.waitForExistence(timeout: 35))
        XCTAssertFalse(live.exists || surface.exists || control.exists)
        foreground()
        app.buttons["Disconnect"].tap()
        XCTAssertTrue(reconnect.waitForExistence(timeout: 5))
    }
}

private extension ViewingTests {
    // Physical 1080p rig only. Compare a fresh bottom strip with tiny local
    // samples of the installed app icons. Never tap a fixed Dock position.
    func dockCenters(_ app: XCUIApplication, controlled: Bool, editor: Bool = false) throws -> [CGPoint] {
        let screen = app.frame
        func check() throws {
            guard app.state == .runningForeground, !app.alerts.firstMatch.exists,
                  app.staticTexts["liveView"].label == "Live · Main display",
                  app.staticTexts["Control on"].exists == controlled,
                  app.staticTexts["desktopControl"].exists == controlled,
                  app.frame == screen, screen.width > screen.height else { throw CocoaError(.userCancelled) }
        }
        try check()
        let image = try XCTUnwrap(UIImage(data: XCUIScreen.main.screenshot().pngRepresentation)?.cgImage)
        let context = CIContext()
        let raw = CIImage(cgImage: image)
        let names = ["SAFARI", "CALCULATOR"] + (editor ? ["TEXTEDIT"] : [])
        let templates = try names.map { name -> [UInt8] in
            let data = try XCTUnwrap(Data(base64Encoded: ProcessInfo.processInfo.environment["DOCK_" + name] ?? ""))
            guard data.count == 400 else { throw CocoaError(.fileReadCorruptFile) }
            return Array(data)
        }
        let rotations: [CGImagePropertyOrientation] = image.width > image.height ? [.up, .down] : [.right, .left]
        for rotation in rotations {
            let source = raw.oriented(rotation)
            let scale = 1080 / source.extent.height
            let width = Int((source.extent.width * scale).rounded())
            guard (2300...2350).contains(width) else { throw CocoaError(.fileReadCorruptFile) }
            let strip = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            var rgba = [UInt8](repeating: 0, count: width * 100 * 4)
            context.render(strip, toBitmap: &rgba, rowBytes: width * 4,
                           bounds: CGRect(x: 0, y: 0, width: width, height: 100),
                           format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
            var result = [CGPoint]()
            for icon in templates {
                let samples = stride(from: 0, to: 400, by: 4).filter { icon[$0 + 3] > 242 }
                guard samples.count >= 36 else { throw CocoaError(.fileReadCorruptFile) }
                var scores = [(Int, Int, Int)]()
                // Only the 64-point bottom Dock on this rig. Smaller
                // patches can match a fragment of an adjacent icon.
                for side in stride(from: 60, through: 68, by: 4) {
                    let offsets = samples.map { i -> Int in
                        let dy = ((2 * (i / 40) + 1) * side / 20 - side / 2)
                        let dx = ((2 * (i / 4 % 10) + 1) * side / 20 - side / 2)
                        return (dy * width + dx) * 4
                    }
                    for y in stride(from: 50, through: 60, by: 2) {
                        for x in stride(from: width / 2 - 895, through: width / 2 + 895, by: 1) {
                            var error = 0
                            for k in samples.indices {
                                let j = (y * width + x) * 4 + offsets[k], i = samples[k]
                                for c in 0..<3 { error += abs(Int(rgba[j+c]) - Int(icon[i+c])) }
                                if error > 48 * samples.count * 3 { break }
                            }
                            let score = error / (samples.count * 3)
                            if score < 48 { scores.append((score, x, y)) }
                        }
                    }
                }
                guard let best = scores.min(by: { $0.0 < $1.0 }) else { break }
                let other = scores.filter { abs($0.1 - best.1) > 18 }.map { $0.0 }.min() ?? 48
                print("Dock visual error", best.0, "alternative", other)
                guard best.0 <= 23, best.0 + 7 <= other else { break }
                result.append(CGPoint(x: CGFloat(best.1) / CGFloat(width) * screen.width,
                                      y: (1 - (100 - CGFloat(best.2)) / 1080) * screen.height))
            }
            guard result.count == names.count, result.indices.allSatisfy({ i in
                result.prefix(i).allSatisfy { abs($0.x - result[i].x) > 14 && abs($0.y - result[i].y) < 3 }
            }) else { continue }
            if editor {
                // The verified trial editor is immediately left of Calculator.
                let spacing = (result[1].x - result[2].x) * 1080 / screen.height
                guard (58...70).contains(spacing) else { continue }
            }
            try check()
            if let dockRotation { XCTAssertEqual(dockRotation, rotation) }
            dockRotation = rotation
            return result
        }
        throw CocoaError(.fileReadCorruptFile)
    }
}

// Calibrated dark list view on the cleared display. The operator checks the
// disposable directory, file identities and selection independently on macOS.
final class FileListTests: XCTestCase {
    func testDisposableList() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["ORDINARY_DESKTOP"] == "1" && env["CHECK_FILE_LIST"] == "1")
        let multiple = env["CHECK_LIST_SELECT_ALL"] == "1"
        let app = XCUIApplication()
        launchForMeasurement(app)
        let connect = app.buttons["Reconnect"], off = app.staticTexts["viewOff"]
        let live = app.staticTexts["liveView"], control = app.staticTexts["Control on"]
        XCTAssertTrue(connect.waitForExistence(timeout: 10))
        XCUIDevice.shared.orientation = .landscapeLeft
        let screen = app.frame
        XCTAssertTrue(screen.width == 896 && screen.height == 414 && !app.alerts.firstMatch.exists)
        connect.tap()
        XCTAssertTrue(off.waitForExistence(timeout: 10))
        XCTAssertTrue(live.waitForExistence(timeout: 70))
        let fit = screen.height / 1080
        var grant: String?, orientation: CGImagePropertyOrientation?
        func check(_ n: Int) {
            XCTAssertTrue(app.state == .runningForeground && !app.alerts.firstMatch.exists)
            XCTAssertTrue(screen == app.frame && app.otherElements["streamSurface"].frame == screen)
            XCTAssertTrue(live.label == "Live · Main display" && XCUIDevice.shared.orientation == .landscapeLeft)
            XCTAssertEqual(control.exists, grant != nil)
            XCTAssertEqual(app.staticTexts["desktopControl"].exists, grant != nil)
            if let grant {
                XCTAssertTrue(live.value as? String == "Sent \(n) · " + grant)
                XCTAssertTrue(control.value as? String == "Acknowledged \(n)")
            }
        }
        let context = CIContext()
        // Two independent frames with exact names in order, a disclosure
        // affordance and a matching selected row. No fallback to a nearby row.
        func verify(_ count: Int, expanded: Bool, selected: Int, all: Bool = false) throws {
            let names = ["Cedar.txt", "Juniper"] + (expanded ? ["Pier.txt"] : []) + ["Maple.txt"]
            for _ in 0..<2 {
                check(count)
                let shot = try XCTUnwrap(UIImage(data: XCUIScreen.main.screenshot().pngRepresentation)?.cgImage)
                check(count)
                let directions: [CGImagePropertyOrientation] = shot.width > shot.height ? [.up, .down] : [.left, .right]
                var matched = false
                for direction in directions where orientation == nil || orientation == direction {
                    let image = CIImage(cgImage: shot).oriented(direction)
                    let scale = 1080 / image.extent.height
                    let source = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                    let left = (source.extent.midX - 960).rounded()
                    let region = CGRect(x: left + 544, y: 744, width: 127, height: 90)
                    let patch = source.cropped(to: region).transformed(by: .init(scaleX: 3, y: 3))
                    let pixels = try XCTUnwrap(context.createCGImage(patch, from: patch.extent))
                    let request = VNRecognizeTextRequest()
                    request.usesLanguageCorrection = false
                    try VNImageRequestHandler(cgImage: pixels).perform([request])
                    let hits = (request.results ?? []).sorted { $0.boundingBox.midY > $1.boundingBox.midY }
                    guard hits.compactMap({ $0.topCandidates(1).first?.string }) == names else { continue }
                    for (i, hit) in hits.enumerated() {
                        let y = 336 - hit.boundingBox.midY * region.height
                        XCTAssertEqual(y, CGFloat(258 + 22 * i), accuracy: 4)
                    }
                    func sample(_ x: Int, _ y: Int, _ width: Int) -> [UInt8] {
                        let crop = CGRect(x: left + CGFloat(x), y: CGFloat(1080 - y - 5), width: CGFloat(width), height: 10)
                        var values = [UInt8](repeating: 0, count: width * 10)
                        context.render(source, toBitmap: &values, rowBytes: width, bounds: crop,
                                       format: .L8, colorSpace: CGColorSpaceCreateDeviceGray())
                        return values
                    }
                    let indicator = sample(515, 280, 9)
                    XCTAssertGreaterThan(indicator.filter { $0 > 95 }.count, 3)
                    for i in names.indices {
                        let band = sample(740, 258 + i * 22, 80)
                        let luma = band.reduce(0) { $0 + Int($1) } / band.count
                        if all || selected == i { XCTAssertGreaterThan(luma, 70) }
                        else { XCTAssertLessThan(luma, 65) }
                    }
                    orientation = direction
                    matched = true
                    break
                }
                XCTAssertTrue(matched, "Verify the Finder list names and positions")
            }
        }
        try verify(0, expanded: false, selected: -1)
        print("List verified in view only. Check untouched folder before granting.")
        XCTAssertTrue(control.waitForExistence(timeout: 60))
        let value = try XCTUnwrap(live.value as? String)
        grant = String(value.dropFirst("Sent 0 · ".count))
        XCTAssertTrue(value.hasPrefix("Sent 0 · ") && grant != "")
        // Single tap in the empty part of the Name column, or on the
        // disclosure triangle. No file opens or file operations.
        func tap(_ n: Int, _ x: CGFloat, _ y: CGFloat, expanded: Bool, selected: Int, all: Bool = false) throws {
            try verify(n, expanded: expanded, selected: selected, all: all)
            check(n)
            let point = CGVector(dx: 0.5 + (x - 960) * fit / screen.width, dy: y / 1080)
            app.coordinate(withNormalizedOffset: point).tap()
            let ack = NSPredicate(format: "value == %@", "Acknowledged \(n + 1)")
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ack, object: control)],
                                          timeout: 4), .completed)
            check(n + 1)
            print("List action \(n + 1) acknowledged. Verify Mac selection and expansion.")
            Thread.sleep(forTimeInterval: 8)
        }
        try tap(0, 740, 258, expanded: false, selected: -1)
        try tap(1, 520, 280, expanded: false, selected: 0)
        try tap(2, 520, 280, expanded: true, selected: 0)
        try tap(3, 740, 302, expanded: false, selected: 0)
        try verify(4, expanded: false, selected: 2)
        if multiple {
            check(4)
            app.openControls()
            app.buttons["Keys"].tap()
            let select = app.buttons["Select All"]
            XCTAssertTrue(select.waitForExistence(timeout: 3) && select.isHittable)
            check(4)
            select.tap()
            XCTAssertTrue(select.waitForNonExistence(timeout: 3))
            let ack = NSPredicate(format: "value == %@", "Acknowledged 5")
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ack, object: control)],
                                          timeout: 4), .completed)
            check(5)
            print("List Select All acknowledged. Verify all three rows and closed folder.")
            Thread.sleep(forTimeInterval: 10)
            try tap(5, 740, 258, expanded: false, selected: -1, all: true)
            try verify(6, expanded: false, selected: 0)
        }
        print("List selection complete. Stop sharing.")
        XCTAssertTrue(off.waitForExistence(timeout: 35))
        XCTAssertFalse(control.exists || live.exists || app.otherElements["streamSurface"].exists)
        app.buttons["Disconnect"].tap()
        XCTAssertTrue(connect.waitForExistence(timeout: 6))
        app.buttons["Control report"].tap()
        let labels = try archivePhoneReport(app)
        XCTAssertTrue(labels == [try XCTUnwrap(grant)])
        let expected = multiple ? "actions=6 handled=6 keyboard=1" : "actions=4 handled=4 keyboard=0"
        XCTAssertTrue(app.staticTexts["controlReport"].label.contains("peer stopped trigger=none " + expected + " "))
        app.buttons["Done"].tap()
    }
}
