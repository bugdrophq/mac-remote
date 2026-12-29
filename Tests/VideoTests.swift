import XCTest
import VideoToolbox
@testable import RemotePair

final class VideoTests: XCTestCase {
    static func frame() async throws -> Data {
        var image: CVPixelBuffer?
        let status = CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &image)
        XCTAssertEqual(status, kCVReturnSuccess)
        let buffer = try XCTUnwrap(image)
        CVPixelBufferLockBaseAddress(buffer, [])
        memset(CVPixelBufferGetBaseAddress(buffer), 220,
               CVPixelBufferGetBytesPerRow(buffer) * CVPixelBufferGetHeight(buffer))
        CVPixelBufferUnlockBaseAddress(buffer, [])
        let encoder = try VideoEncoder(width: 320, height: 180)
        let result: Data? = await withCheckedContinuation { continuation in
            encoder.encode(buffer, time: .zero) { bytes in continuation.resume(returning: bytes) }
        }
        withExtendedLifetime(encoder) {}
        return try XCTUnwrap(result)
    }

    func testFrameRoundTrip() async throws {
        let bytes = try await Self.frame()
        let sample = try H264.unpack(bytes)
        let format = try XCTUnwrap(sample.formatDescription)
        XCTAssertEqual(CMVideoFormatDescriptionGetDimensions(format).width, 320)
        var decoder: VTDecompressionSession?
        let status = VTDecompressionSessionCreate(allocator: nil, formatDescription: format,
            decoderSpecification: nil, imageBufferAttributes: nil, outputCallback: nil,
            decompressionSessionOut: &decoder)
        XCTAssertEqual(status, noErr)
        let session = try XCTUnwrap(decoder)
        defer { VTDecompressionSessionInvalidate(session) }
        let done = expectation(description: "decoded frame")
        let decode = VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [],
            infoFlagsOut: nil) { result, _, image, _, _ in
            XCTAssertEqual(result, noErr)
            XCTAssertEqual(image.map(CVPixelBufferGetHeight), 180)
            done.fulfill()
        }
        XCTAssertEqual(decode, noErr)
        await fulfillment(of: [done], timeout: 3)
    }

    #if DEBUG
    func testLocalCalculatorSetupRequiresOneVisibleWindowForOwner() {
        let window: [String: Any] = [kCGWindowOwnerPID as String: pid_t(17),
            kCGWindowBounds as String: CGRect(x: 0, y: 0, width: 230, height: 408).dictionaryRepresentation,
            kCGWindowLayer as String: 0, kCGWindowIsOnscreen as String: true]
        var hidden = window
        hidden[kCGWindowIsOnscreen as String] = false
        XCTAssertTrue(DesktopInput.singleCalculatorWindow([hidden, window], owner: 17))
        XCTAssertFalse(DesktopInput.singleCalculatorWindow([window], owner: 18))
        XCTAssertFalse(DesktopInput.singleCalculatorWindow([hidden], owner: 17))
        XCTAssertFalse(DesktopInput.singleCalculatorWindow([window, window], owner: 17))
        XCTAssertFalse(DesktopInput.singleCalculatorWindow([], owner: 17))
    }
    #endif

    func testCalculatorContentWindowOnly() {
        let main = CGSize(width: 230, height: 408)
        let helper = CGSize(width: 66, height: 20)
        let bundle = "com.apple.calculator"
        XCTAssertTrue(DisplayStream.calculatorCandidate(bundle: bundle, size: main, layer: 0, visible: true))
        XCTAssertFalse(DisplayStream.calculatorCandidate(bundle: bundle, size: helper, layer: 0, visible: true))
        XCTAssertTrue(DisplayStream.calculatorCandidate(bundle: bundle, size: CGSize(width: 180, height: 240),
                                                       layer: 0, visible: true))
        for size in [CGSize(width: 179, height: 240), CGSize(width: 180, height: 239)] {
            XCTAssertFalse(DisplayStream.calculatorCandidate(bundle: bundle, size: size, layer: 0, visible: true))
        }
        XCTAssertFalse(DisplayStream.calculatorCandidate(bundle: "other", size: main, layer: 0, visible: true))
        XCTAssertFalse(DisplayStream.calculatorCandidate(bundle: bundle, size: main, layer: 1, visible: true))
        XCTAssertFalse(DisplayStream.calculatorCandidate(bundle: bundle, size: main, layer: 0, visible: false))
    }

    func testRejectMalformedFrames() {
        for bytes in [Data(), Data([0, 0]), Data([255, 255, 1]), Data(repeating: 0, count: H264.maximumBytes + 1)] {
            XCTAssertThrowsError(try H264.unpack(bytes))
        }
    }
}
