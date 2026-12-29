import XCTest
import CryptoKit

final class ScannerTests: XCTestCase {
    func testOpenCancelAndReopen() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let scan = app.buttons["scan"]
        let cancel = app.buttons["cancelScanner"]
        XCTAssertTrue(scan.waitForExistence(timeout: 8))
        scan.tap()
        XCTAssertTrue(app.staticTexts["cameraReady"].waitForExistence(timeout: 12))
        cancel.tap()
        XCTAssertTrue(scan.waitForExistence(timeout: 4))
        scan.tap()
        XCTAssertTrue(app.staticTexts["cameraReady"].waitForExistence(timeout: 8))
        cancel.tap()
        XCTAssertTrue(scan.waitForExistence(timeout: 4))
    }
}

// Select explicitly during the supervised run. The operator reveals each new
// invitation only after the camera is live, and compares both displays in person.
final class SupervisedPairingTests: XCTestCase {
    func testThreeInvitations() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["SUPERVISED_PAIRING"] == "1")
        guard env["PRIVATE_PAIRING_RUN"] == "1" else {
            return XCTFail("Prepare the private pairing configuration before scanning.")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let scan = app.buttons["scan"]
        for attempt in 1...3 {
            XCTAssertTrue(scan.waitForExistence(timeout: 10))
            XCTAssertEqual(app.state, .runningForeground)
            scan.tap()
            let camera = app.staticTexts["cameraReady"]
            XCTAssertTrue(camera.waitForExistence(timeout: 10))
            print("Scan \(attempt) ready. Reveal a fresh invitation.")
            XCTAssertTrue(camera.waitForNonExistence(timeout: 90))
            let displayed = app.staticTexts["verification"]
            XCTAssertTrue(displayed.waitForExistence(timeout: 15))
            if let recipient = ProcessInfo.processInfo.environment["DISPLAY_OBSERVER"] {
                // The observer's one-run public key protects this UI reading in transit.
                // No raw labels, screenshots or low-entropy hashes in the test output.
                let code = displayed.label
                guard code.utf8.count == 6, code.utf8.allSatisfy({ (48...57).contains($0) }),
                      let bytes = Data(base64Encoded: recipient) else {
                    XCTFail("Cannot read the verification label privately")
                    return
                }
                let observer = try P256.KeyAgreement.PublicKey(x963Representation: bytes)
                let ephemeral = P256.KeyAgreement.PrivateKey()
                let secret = try ephemeral.sharedSecretFromKeyAgreement(with: observer)
                let key = secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data(),
                    sharedInfo: Data("display-\(attempt)".utf8), outputByteCount: 32)
                let sealed = try AES.GCM.seal(Data(code.utf8), using: key)
                let packet = ephemeral.publicKey.x963Representation + (try XCTUnwrap(sealed.combined))
                print("Observation \(attempt) " + packet.base64EncodedString())
            }
            print("Scan \(attempt) reached comparison. Check both displays.")
            if attempt < 3 {
                XCTAssertTrue(scan.waitForExistence(timeout: 80))
                XCTAssertFalse(app.buttons["Reconnect"].exists)
            } else {
                XCTAssertTrue(app.staticTexts["authenticated"].waitForExistence(timeout: 80))
            }
        }
    }
}


// This is a separate operator-selected step because it removes the development pairing.
final class SupervisedRevocationTests: XCTestCase {
    func testRetainedRecordWithoutConnecting() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["OBSERVE_RECORD"] == "1")
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["Reconnect"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Mac paired"].exists)
        XCTAssertFalse(app.staticTexts["authenticated"].exists)
        XCTAssertFalse(app.buttons["scan"].exists)
    }

    func testReconnectThenReject() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SUPERVISED_REVOCATION"] == "1")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let reconnect = app.buttons["Reconnect"]
        XCTAssertTrue(reconnect.waitForExistence(timeout: 10))
        XCTAssertEqual(app.state, .runningForeground)
        reconnect.tap()
        let authenticated = app.staticTexts["authenticated"]
        XCTAssertTrue(authenticated.waitForExistence(timeout: 15))
        print("Reconnected. Verify Mac state and revoke the development pairing.")
        XCTAssertTrue(app.staticTexts["Mac revoked access."].waitForExistence(timeout: 90))
        XCTAssertFalse(authenticated.exists)
    }

    func testRetainedKeyRejected() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SUPERVISED_REJECTION"] == "1")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let reconnect = app.buttons["Reconnect"]
        XCTAssertTrue(reconnect.waitForExistence(timeout: 10))
        XCTAssertEqual(app.state, .runningForeground)
        reconnect.tap()
        XCTAssertTrue(app.staticTexts["Disconnected. Check the network and pairing."].waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["authenticated"].exists)
    }

    // Select only after independently confirming revocation and recording rejection.
    func testForgetRevokedMac() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SUPERVISED_FORGET_REVOKED"] == "1")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["Reconnect"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Mac paired"].exists)
        XCTAssertFalse(app.staticTexts["authenticated"].exists)
        XCTAssertEqual(app.state, .runningForeground)
        app.buttons["Forget Mac"].tap()
        XCTAssertTrue(app.buttons["scan"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Reconnect"].exists)
    }
}
