import XCTest
import Vision

// Only use against the host's single-window Calculator capture. The numbers
// are independent expected answers, never text inserted into the phone app.
final class ViewingTests: XCTestCase {
    func testWindowOnlyReconnect() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CHECK_SAVED"] == "1")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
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
        app.launch()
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
        app.launch()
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
        app.launch()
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
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["OWNER_CALCULATOR"] == "1")
        continueAfterFailure = false
        let a = try XCTUnwrap(Int(env["FACTOR"] ?? ""))
        let b = try XCTUnwrap(Int(env["MULTIPLIER"] ?? ""))
        let digits = [a, b / 10, b % 10]
        XCTAssertTrue(digits.allSatisfy { (7...9).contains($0) })
        let expected = String(a * b)
        let app = XCUIApplication()
        app.launch()
        let reconnect = app.buttons["windowOnly"]
        XCTAssertTrue(reconnect.waitForExistence(timeout: 10))
        XCTAssertEqual(app.state, .runningForeground)
        reconnect.tap()
        XCTAssertTrue(app.staticTexts["viewOff"].waitForExistence(timeout: 10))
        let live = app.staticTexts["liveView"]
        let surface = app.otherElements["streamSurface"]
        XCTAssertTrue(live.waitForExistence(timeout: 90))
        XCTAssertTrue(live.label.contains("Calculator"))
        let enabled = app.staticTexts["Control on"]
        XCTAssertFalse(enabled.exists)
        XCTAssertTrue(surface.exists)
        let initialSurface = surface.frame
        let orientation = XCUIDevice.shared.orientation
        let viewOnly = try waitForKeypad(app)
        XCTAssertTrue(viewOnly.answers.isEmpty)
        let baseline = try XCTUnwrap(viewOnly.grid)
        XCTAssertFalse(enabled.exists)
        print("View-only keypad verified. Waiting for the session grant.")
        XCTAssertTrue(enabled.waitForExistence(timeout: 120))
        XCTAssertEqual(surface.frame, initialSurface)
        XCTAssertEqual(XCUIDevice.shared.orientation, orientation)
        let initial = try waitForKeypad(app)
        XCTAssertTrue(initial.answers.isEmpty)
        XCTAssertNotNil(initial.grid)
        let zoomed = env["ZOOM_PAN"] == "1"
        var reference = baseline
        func verifySession() {
            XCTAssertTrue(enabled.exists && live.exists && live.label.contains("Calculator"))
            XCTAssertEqual(app.state, .runningForeground)
            XCTAssertFalse(app.alerts.firstMatch.exists)
            XCTAssertEqual(surface.frame, initialSurface)
            XCTAssertEqual(XCUIDevice.shared.orientation, orientation)
        }
        if zoomed {
            verifySession()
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
            reference = moved
            print("Enlarged keypad and upward pan verified.")
        }
        // Basic Calculator has four columns. Multiplication is next to 9.
        let keys = [(a - 7, 0), (3, 0), (digits[1] - 7, 0), (digits[2] - 7, 0), (3, 3)]
        for (index, (column, row)) in keys.enumerated() {
            if zoomed && index == 1 {
                verifySession()
                surface.pinch(withScale: 0.5, velocity: -1)
                reference = baseline
            }
            let grid = try XCTUnwrap(pixels(app).grid)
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
            XCTAssertEqual(enabled.value as? String, "Acknowledged \(index)")
            #endif
            app.coordinate(withNormalizedOffset: CGVector(dx: location.x, dy: location.y)).tap()
            #if DEBUG
            let acknowledged = NSPredicate(format: "value == %@", "Acknowledged \(index + 1)")
            let receipt = XCTNSPredicateExpectation(predicate: acknowledged, object: enabled)
            XCTAssertEqual(XCTWaiter.wait(for: [receipt], timeout: 3), .completed)
            print("Host acknowledged tap \(index + 1)")
            #endif
        }
        print("Check Mac Calculator independently.")
        let deadline = ContinuousClock.now.advanced(by: .seconds(15))
        var matches = 0
        repeat {
            XCTAssertTrue(enabled.exists && live.exists)
            let frame = try pixels(app)
            matches = frame.keypad && frame.answers == [expected] ? matches + 1 : 0
            if matches == 2 { break }
            Thread.sleep(forTimeInterval: 0.35)
        } while ContinuousClock.now < deadline
        XCTAssertEqual(matches, 2)
        print("Phone verified the answer twice. Stop sharing on the Mac.")
        XCTAssertTrue(app.staticTexts["viewOff"].waitForExistence(timeout: 45))
        XCTAssertFalse(surface.exists || live.exists || enabled.exists)
        let cleared = try pixels(app)
        XCTAssertFalse(cleared.keypad)
        XCTAssertFalse(cleared.answers.contains(expected))
        app.buttons["Disconnect"].tap()
        XCTAssertTrue(reconnect.waitForExistence(timeout: 5))
        XCTAssertFalse(surface.exists || enabled.exists)
    }

    private func waitForKeypad(_ app: XCUIApplication) throws -> CalculatorPixels {
        let deadline = ContinuousClock.now.advanced(by: .seconds(12))
        repeat {
            guard app.state == .runningForeground, app.staticTexts["liveView"].exists else { break }
            let frame = try pixels(app)
            if frame.keypad { return frame }
            Thread.sleep(forTimeInterval: 0.4)
        } while ContinuousClock.now < deadline
        XCTFail("No visible Calculator keypad in live screenshots")
        throw CocoaError(.fileReadUnknown)
    }

    private func pixels(_ app: XCUIApplication) throws -> CalculatorPixels {
        // On the physical rig element screenshots can be black even when
        // XCTest records video. Only sample the dedicated foreground phone
        // while the verified window-only session owns the visible app.
        guard app.state == .runningForeground, !app.alerts.firstMatch.exists,
              app.windows.firstMatch.exists, app.frame.contains(app.windows.firstMatch.frame),
              app.staticTexts["authenticated"].exists || app.buttons["windowOnly"].exists
        else { throw CocoaError(.userCancelled) }
        let screenshot = XCUIScreen.main.screenshot()
        let image = try XCTUnwrap(UIImage(data: screenshot.pngRepresentation)?.cgImage)
        guard app.state == .runningForeground, !app.alerts.firstMatch.exists else {
            throw CocoaError(.userCancelled)
        }
        return try CalculatorPixels(image)
    }
}

// Only for an isolated, blank TextEdit document. Mac-side observation and the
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
        try correction(display: true)
    }

    private func correction(display: Bool) throws {
        let target = display ? "Main display" : "TextEdit"
        let number = try XCTUnwrap(Int(ProcessInfo.processInfo.environment["BOAT"] ?? ""))
        try XCTSkipUnless((100...999).contains(number))
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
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
        print("Scratch view only. Waiting for the session grant.")
        XCTAssertTrue(control.waitForExistence(timeout: 60))
        func check() {
            foreground()
            XCTAssertTrue(live.exists && live.label == "Live · " + target && control.exists && surface.exists)
        }
        func receipt(_ index: Int) {
            #if DEBUG
            let match = NSPredicate(format: "value == %@", "Acknowledged \(index)")
            let wait = XCTNSPredicateExpectation(predicate: match, object: control)
            XCTAssertEqual(XCTWaiter.wait(for: [wait], timeout: 4), .completed)
            print("Scratch receipt \(index)")
            #endif
            check()
        }
        func send(_ text: String, deleting: Bool) {
            check()
            app.buttons["Keyboard"].tap()
            let field = app.textFields["remoteDraft"]
            XCTAssertTrue(field.waitForExistence(timeout: 3))
            if deleting {
                check()
                app.buttons["Delete"].tap()
                receipt(2)
            }
            check()
            field.tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
            check()
            XCTAssertTrue(field.isHittable && app.textFields.count == 1)
            field.typeText(text)
            check()
            XCTAssertTrue(field.value as? String == text)
            app.buttons["Send"].tap()
            receipt(deleting ? 3 : 1)
            XCTAssertFalse(field.exists)
        }
        let draft = "boat \(number) is red"
        let corrected = "boat \(number) is ready."
        send(draft, deleting: false)
        try verifyText(draft, app: app, surface: surface, check: check)
        print("Scratch first text verified.")
        send("ady.", deleting: true)
        try verifyText(corrected, app: app, surface: surface, check: check)
        print("Scratch corrected text verified. Stop sharing on the Mac.")
        XCTAssertTrue(off.waitForExistence(timeout: 40))
        XCTAssertFalse(control.exists || live.exists || surface.exists || app.buttons["Keyboard"].exists)
        foreground()
        app.buttons["Disconnect"].tap()
        XCTAssertTrue(reconnect.waitForExistence(timeout: 5))
    }

    private func verifyText(_ expected: String, app: XCUIApplication, surface: XCUIElement,
                            check: () -> Void) throws {
        var matches = 0
        for _ in 0..<6 {
            check()
            XCTAssertFalse(app.textFields["remoteDraft"].exists || app.keyboards.firstMatch.exists)
            let screen = app.frame
            let region = surface.frame
            XCTAssertTrue(screen.contains(region) && region.height > 60)
            let image = try XCTUnwrap(UIImage(data: XCUIScreen.main.screenshot().pngRepresentation)?.cgImage)
            check()
            let wide = image.width > image.height
            let orientations: [CGImagePropertyOrientation] = wide == (screen.width > screen.height)
                ? [.up, .down] : [.left, .right]
            var found = false
            for orientation in orientations {
                let request = VNRecognizeTextRequest()
                request.usesLanguageCorrection = false
                request.minimumTextHeight = 0.008
                request.regionOfInterest = CGRect(x: region.minX / screen.width, y: 1 - region.maxY / screen.height,
                                                  width: region.width / screen.width, height: region.height / screen.height)
                try VNImageRequestHandler(cgImage: image, orientation: orientation).perform([request])
                if request.results?.contains(where: { $0.topCandidates(1).first?.string == expected }) == true {
                    found = true
                    break
                }
            }
            matches = found ? matches + 1 : 0
            if matches == 2 { return }
            Thread.sleep(forTimeInterval: 0.3)
        }
        XCTFail("Could not verify two matching scratch lines in the returned video")
    }
}

// Opt in only with the bundled trial open in its own browser window. The
// operator checks the visible page independently before ending each stage.
final class ReadingTests: XCTestCase {
    func testScrollAndLink() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["READING_ONLY"] == "1")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let reconnect = app.buttons["readingOnly"]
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
        print("Reading connected. Share the local trial only.")
        XCTAssertTrue(live.waitForExistence(timeout: 45))
        XCTAssertTrue(live.label.contains("Reading trial") && surface.exists)
        XCTAssertFalse(control.exists)
        let frame = surface.frame
        let screen = app.frame
        let orientation = XCUIDevice.shared.orientation
        XCTAssertTrue(screen.contains(frame) && frame.height > 120)
        func check(granted: Bool) {
            foreground()
            XCTAssertTrue(live.exists && live.label.contains("Reading trial"))
            XCTAssertEqual(control.exists, granted)
            XCTAssertEqual(surface.frame, frame)
            XCTAssertEqual(XCUIDevice.shared.orientation, orientation)
            XCTAssertFalse(app.buttons["Keyboard"].exists)
        }

        let first = "The morning ferry"
        let pier = "Boarding pier"
        let link = "Cross the bay"
        let last = "Juniper Harbor"
        let context = CIContext()
        var rotation: CGImagePropertyOrientation?
        func read(granted: Bool = true, recheck: CGPoint? = nil) throws -> [String: CGPoint] {
            check(granted: granted)
            let image = try XCTUnwrap(UIImage(data: XCUIScreen.main.screenshot().pngRepresentation)?.cgImage)
            check(granted: granted)
            let aligned = (screen.width > screen.height) == (image.width > image.height)
            let rotations: [CGImagePropertyOrientation] = rotation.map { [$0] } ?? (aligned ? [.up, .down] : [.right, .left])
            for direction in rotations {
                let request = VNRecognizeTextRequest()
                request.usesLanguageCorrection = false
                request.minimumTextHeight = 0.006
                // The landscape article occupies the middle of the live
                // surface. Enlarge its small link text before recognition.
                let crop = frame.intersection(CGRect(x: screen.width * 0.3, y: 0,
                                                      width: screen.width * 0.4, height: screen.height))
                let upright = CIImage(cgImage: image).oriented(direction)
                let sx = upright.extent.width / screen.width, sy = upright.extent.height / screen.height
                let rect = CGRect(x: crop.minX * sx, y: (screen.height - crop.maxY) * sy,
                                  width: crop.width * sx, height: crop.height * sy)
                let patch = upright.cropped(to: rect).transformed(by: .init(scaleX: 2, y: 2))
                let pixels = try XCTUnwrap(context.createCGImage(patch, from: patch.extent))
                try VNImageRequestHandler(cgImage: pixels, orientation: .up).perform([request])
                var points = [String: CGPoint]()
                for match in request.results ?? [] {
                    guard let label = match.topCandidates(1).first?.string, [first, pier, link, last].contains(label)
                    else { continue }
                    let point = CGPoint(x: crop.minX + match.boundingBox.midX * crop.width,
                                        y: crop.minY + (1 - match.boundingBox.midY) * crop.height)
                    XCTAssertTrue(frame.contains(point) && points[label] == nil)
                    points[label] = point
                }
                if let prior = recheck {
                    // A second, close reading on the NEW screenshot is
                    // mandatory. Never tap a cached or inferred position.
                    let close = try ReadingPixels.link(in: upright, context: context, screen: screen.size,
                                                       surface: frame, near: prior)
                    print("Reading fresh page", points[pier] != nil, points[link] != nil, close != nil)
                    if points[link] == nil || points[pier] == nil || close == nil {
                        let evidence = XCTAttachment(image: UIImage(cgImage: pixels))
                        evidence.name = "Restricted article recheck"
                        evidence.lifetime = .keepAlways
                        self.add(evidence)
                    }
                    if let wide = points[link], let close {
                        XCTAssertEqual(wide.x, close.x, accuracy: 2)
                        XCTAssertEqual(wide.y, close.y, accuracy: 2)
                    }
                    points[link] = try XCTUnwrap(close)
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

        let initial = try read(granted: false)
        XCTAssertTrue(initial.count == 1 && initial[first] != nil)
        print("Reading departure verified. Waiting for session grant.")
        XCTAssertTrue(control.waitForExistence(timeout: 60))
        var page = try read()
        let departure = try XCTUnwrap(page[first])
        XCTAssertEqual(departure.y, try XCTUnwrap(initial[first]).y, accuracy: 3)
        let bottom = CGPoint(x: frame.midX, y: frame.minY + frame.height * 0.81)
        let top = CGPoint(x: frame.midX, y: frame.minY + frame.height * 0.43)
        XCTAssertLessThan(departure.y, bottom.y)
        for step in 1...14 {
            check(granted: true)
            let prior = control.value as? String
            at(bottom).press(forDuration: 0.05, thenDragTo: at(top))
            Thread.sleep(forTimeInterval: 0.35)
            check(granted: true)
            #if DEBUG
            let receipt = try XCTUnwrap(control.value as? String)
            XCTAssertTrue(receipt.hasPrefix("Acknowledged ") && receipt != prior)
            print("Reading scroll " + receipt)
            #endif
            page = try read()
            if step == 1 {
                let shifted = try XCTUnwrap(page[first])
                XCTAssertLessThan(shifted.y, departure.y - 2)
                print("Reading first scroll moved the heading.")
            }
            XCTAssertNil(page[last])
            if page[pier] != nil, let target = page[link], target.y < frame.maxY - 20 { break }
        }
        let boarding = try XCTUnwrap(page[pier])
        let destination = try XCTUnwrap(page[link])
        XCTAssertLessThan(boarding.y, destination.y)
        print("Reading boarding and link verified. Check the Mac.")
        Thread.sleep(forTimeInterval: 6)
        XCTAssertLessThan(destination.y, frame.maxY - 20)
        let fresh = try read(recheck: destination)
        let point = try XCTUnwrap(fresh[link])
        XCTAssertEqual(point.x, destination.x, accuracy: 2)
        XCTAssertEqual(point.y, destination.y, accuracy: 2)
        let freshBoarding = try XCTUnwrap(fresh[pier])
        XCTAssertEqual(freshBoarding.x, boarding.x, accuracy: 2)
        XCTAssertEqual(freshBoarding.y, boarding.y, accuracy: 2)
        XCTAssertNil(fresh[last])
        check(granted: true)
        let before = control.value as? String
        at(point).tap()
        var matches = 0
        for _ in 0..<6 {
            let result = try read()
            matches = result[last] != nil && result[pier] == nil && result[link] == nil ? matches + 1 : 0
            if matches == 2 { break }
        }
        XCTAssertEqual(matches, 2)
        #if DEBUG
        let after = try XCTUnwrap(control.value as? String)
        XCTAssertTrue(after.hasPrefix("Acknowledged ") && after != before)
        #endif
        print("Reading arrival verified twice. Stop sharing on the Mac.")
        XCTAssertTrue(off.waitForExistence(timeout: 35))
        XCTAssertFalse(live.exists || surface.exists || control.exists)
        foreground()
        app.buttons["Disconnect"].tap()
        XCTAssertTrue(reconnect.waitForExistence(timeout: 5))
    }
}

final class WindowDragTests: XCTestCase {
    // The blank, dark TextEdit fixture has a bright formatting toolbar at
    // the top and a uniform empty document. Determine backing orientation
    // from those pixels and require black margins beside the fitted window.
    private func locate(_ app: XCUIApplication, frame: CGRect) throws -> CGRect {
        let screen = app.frame
        let width = 610.0, height = 860.0
        let fit = min(frame.width / width, frame.height / height)
        let rect = CGRect(x: frame.midX - width * fit / 2, y: frame.midY - height * fit / 2,
                          width: width * fit, height: height * fit)
        XCTAssertTrue(frame.width > rect.width + 40 && rect.height > 165)
        let image = try XCTUnwrap(UIImage(data: XCUIScreen.main.screenshot().pngRepresentation)?.cgImage)
        let upright: [CGImagePropertyOrientation] = image.width < image.height ? [.right, .left] : [.up, .down]
        let context = CIContext()
        var matches = 0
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
            let blank = sample(CGRect(x: rect.minX + 5, y: rect.midY, width: rect.width - 10, height: 25))
            let left = sample(CGRect(x: rect.minX - 12, y: rect.midY, width: 8, height: 25))
            let right = sample(CGRect(x: rect.maxX + 4, y: rect.midY, width: 8, height: 25))
            if toolbar.bright > 15 && toolbar.average > blank.average && blank.bright == 0 &&
                blank.average > 10 && left.average < 5 && right.average < 5 { matches += 1 }
        }
        XCTAssertEqual(matches, 1)
        return rect
    }

    func testMoveScratchWindow() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SCRATCH_DRAG"] == "1")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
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
