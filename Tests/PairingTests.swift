import XCTest
@testable import RemotePair

final class PairingTests: XCTestCase {
    func testFreshInvitationExpiresAndCanOnlyBeClaimedOnce() throws {
        let start = Date()
        var invitation = Invitation(address: "192.168.1.20", now: start)
        let decoded = try XCTUnwrap(Invitation.parse(invitation.payload, now: start))
        XCTAssertEqual(decoded, invitation)
        XCTAssertNil(Invitation.parse(invitation.payload, now: start.addingTimeInterval(90)))
        XCTAssertNotEqual(invitation.secret, Invitation(address: invitation.address, now: start).secret)
        XCTAssertFalse(invitation.canApprove(now: start))
        XCTAssertTrue(invitation.claim(now: start))
        XCTAssertTrue(invitation.canApprove(now: start))
        XCTAssertFalse(invitation.canApprove(now: start.addingTimeInterval(90)))
        XCTAssertFalse(invitation.claim(now: start))
    }

    func testRejectForeignAndMalformedCodes() {
        XCTAssertNil(Invitation.parse("https://example.org"))
        XCTAssertNil(Invitation.parse("mr1|localhost|0|bad"))
        XCTAssertNil(Invitation.parse(Invitation(address: "127.0.0.1").payload))
        XCTAssertNil(Invitation.parse(Invitation(address: "8.8.8.8").payload))
    }
}
