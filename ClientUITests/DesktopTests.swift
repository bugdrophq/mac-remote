import XCTest

// Physical rig only. These tests operate the same connection and report UI as the owner.
// Never launch the client over an in-memory report or grant access from the runner.
final class DesktopTests: XCTestCase {
    private lazy var app = XCUIApplication()
    private let env = ProcessInfo.processInfo.environment

    private func checkForeground() {
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    private func checkIdle(allowInterrupted: Bool = false) {
        checkForeground()
        XCTAssertFalse(app.staticTexts["liveView"].exists || app.staticTexts["waitingView"].exists)
        XCTAssertFalse(app.staticTexts["Control on"].exists || app.otherElements["streamSurface"].exists)
        if app.staticTexts["authenticated"].exists {
            XCTAssertTrue(app.staticTexts["viewOff"].exists && app.buttons["Disconnect"].isHittable)
        } else if allowInterrupted && app.buttons["Back"].exists {
            XCTAssertTrue(app.buttons["Back"].isHittable && app.buttons["Forget Mac"].exists)
        } else {
            XCTAssertTrue(app.buttons["Reconnect"].isHittable)
        }
    }

    private func reconnect() {
        checkIdle()
        XCTAssertTrue(app.buttons["Reconnect"].isHittable)
        app.buttons["Reconnect"].tap()
        XCTAssertTrue(app.staticTexts["authenticated"].waitForExistence(timeout: 12))
        XCTAssertTrue(app.staticTexts["viewOff"].waitForExistence(timeout: 4))
        checkIdle()
        print("Authenticated from the phone UI. No sharing or control.")
    }

    private func disconnect() {
        checkIdle()
        XCTAssertTrue(app.buttons["Disconnect"].isHittable)
        app.buttons["Disconnect"].tap()
        XCTAssertTrue(app.buttons["Reconnect"].waitForExistence(timeout: 5))
        checkIdle()
        print("Phone paired and disconnected.")
    }

    // The first operation on a returned phone must not activate or relaunch it.
    func testExistingSession() throws {
        let operation = env["DESK_SESSION"] ?? ""
        try XCTSkipUnless(["inspect", "archive", "clear", "disconnect", "reconnect", "back"].contains(operation))
        continueAfterFailure = false
        checkForeground()
        let detail = app.staticTexts["controlReport"]
        let report = app.buttons["Control report"]
        let interrupted = ["inspect", "archive", "clear", "back"].contains(operation)
        if operation == "back" {
            checkIdle(allowInterrupted: true)
            XCTAssertFalse(detail.exists || report.exists)
            XCTAssertTrue(app.buttons["Back"].isHittable)
            app.buttons["Back"].tap()
            XCTAssertTrue(app.buttons["Reconnect"].waitForExistence(timeout: 5))
            checkIdle()
            return
        }
        if operation == "archive", env["DESK_SCROLL"] == "1" {
            // Rehearse returning to an open report partway through reading it.
            let scroll = app.scrollViews.containing(.staticText, identifier: "controlReport").firstMatch
            XCTAssertTrue(detail.exists && scroll.isHittable)
            let before = detail.frame.minY
            scroll.swipeUp()
            checkForeground()
            XCTAssertLessThan(detail.frame.minY, before - 5)
            print("Report scrolled before retrieval.")
        }
        if !detail.exists {
            checkIdle(allowInterrupted: interrupted)
            if !report.exists {
                XCTAssertFalse(operation == "archive" || operation == "clear")
                print("No report available.")
                if operation == "disconnect" { disconnect() }
                if operation == "reconnect" { reconnect() }
                return
            }
            XCTAssertTrue(report.isHittable)
            report.tap()
        }
        let headers = try archivePhoneReport(app)
        if operation == "clear" {
            // Require a previously retrieved, matching report before erasing it.
            let expected = try XCTUnwrap(env["DESK_REPORT"])
            XCTAssertFalse(expected.isEmpty)
            XCTAssertTrue(headers.joined(separator: ",") == expected)
            XCTAssertTrue(app.buttons["Clear report"].isHittable)
            app.buttons["Clear report"].tap()
            XCTAssertTrue(detail.waitForNonExistence(timeout: 4))
            XCTAssertFalse(report.exists)
            print("Confirmed report cleared.")
        } else {
            XCTAssertTrue(app.buttons["Done"].isHittable)
            app.buttons["Done"].tap()
            XCTAssertTrue(detail.waitForNonExistence(timeout: 4))
            XCTAssertTrue(report.exists)
            XCTAssertTrue(operation == "inspect" || operation == "archive", "Review the preserved report before reset.")
        }
        checkIdle(allowInterrupted: interrupted)
    }

    // Only use with the preceding client's evidence already accounted for.
    func testStagePairedPhone() throws {
        try XCTSkipUnless(env["DESK_STAGE"] == "1")
        continueAfterFailure = false
        XCTAssertEqual(app.state, .notRunning)
        app.launch()
        XCTAssertTrue(app.buttons["Reconnect"].waitForExistence(timeout: 10))
        reconnect()
    }
}

extension XCTestCase {
    // Read the complete accessibility label even when the sheet is scrolled.
    // Keep the report in the private test result, never in console output.
    @discardableResult
    func archivePhoneReport(_ app: XCUIApplication) throws -> [String] {
        let detail = app.staticTexts["controlReport"]
        XCTAssertTrue(detail.waitForExistence(timeout: 4))
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        let summary = detail.label
        let headers = summary.split(separator: "\n").filter { $0.hasPrefix("v1 ") }
        XCTAssertFalse(headers.isEmpty)
        let attachment = XCTAttachment(string: summary)
        attachment.name = "Phone control report"
        attachment.lifetime = .keepAlways
        add(attachment)
        print("Archived phone report with \(headers.count) grant summaries.")
        return try headers.map { header in
            let label = try XCTUnwrap(header.split(separator: " ").dropFirst().first)
            XCTAssertNotNil(UInt64(label, radix: 16))
            return String(label)
        }
    }
}
