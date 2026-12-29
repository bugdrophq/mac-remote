import CoreImage
import XCTest
@testable import RemotePair

final class CodeTests: XCTestCase {
    func testInvitationRendersAsDecodableCode() throws {
        let invite = Invitation(address: "192.168.10.123")
        let source = try XCTUnwrap(PairingCode.render(invite.payload))
        let canvas = try XCTUnwrap(CGContext(data: nil, width: 526, height: 526, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        canvas.setFillColor(gray: 1, alpha: 1)
        canvas.fill(CGRect(x: 0, y: 0, width: 526, height: 526))
        canvas.interpolationQuality = .none
        canvas.draw(source, in: CGRect(x: 48, y: 48, width: 430, height: 430))
        let image = CIImage(cgImage: try XCTUnwrap(canvas.makeImage()))
        let detector = try XCTUnwrap(CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: nil))
        let qr = try XCTUnwrap(detector.features(in: image).first as? CIQRCodeFeature)
        XCTAssertTrue(qr.messageString == invite.payload)
    }
}
