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
        let result = try CalculatorPixels(image)
        print("Sample \(image.width)x\(image.height) lit=\(result.litPercent) tokens=\(result.observations) keypad=\(result.keypad) answers=\(result.answers.count)")
        return result
    }
}
