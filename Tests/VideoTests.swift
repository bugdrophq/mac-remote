import AppKit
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

    func testOffSpaceActivationRejectsChangedMissingOrAmbiguousWindow() {
        let bounds = CGRect(x: 25, y: 40, width: 400, height: 500)
        func window(_ id: Int, visible: Bool = false, frame: CGRect? = nil) -> [String: Any] {
            ["kCGWindowOwnerPID": pid_t(9), "kCGWindowNumber": CGWindowID(id), "kCGWindowLayer": 0,
             "kCGWindowIsOnscreen": visible, "kCGWindowBounds": (frame ?? bounds).dictionaryRepresentation]
        }
        func valid(_ entries: [[String: Any]]) -> Bool {
            DesktopInput.uniqueOffscreenWindow(entries, owner: 9, id: 17, bounds: bounds)
        }
        XCTAssertTrue(valid([window(17), window(3, frame: CGRect(x: 0, y: 0, width: 1920, height: 30))]))
        XCTAssertFalse(valid([]))
        XCTAssertFalse(valid([window(12)]))
        XCTAssertFalse(valid([window(17, visible: true)]))
        XCTAssertFalse(valid([window(17), window(18)]))
        XCTAssertFalse(valid([window(17, frame: bounds.offsetBy(dx: 1, dy: 0))]))
        let panel = CGRect(x: 0, y: 580, width: 64, height: 64)
        func dock(_ entries: [[String: Any]]) -> CGWindowID? {
            DesktopInput.dockWindow(in: entries, owner: 9, frame: bounds)
        }
        XCTAssertEqual(dock([window(17)]), 17)
        XCTAssertEqual(dock([window(17, visible: true)]), 17)
        XCTAssertNil(dock([window(0)]))
        XCTAssertNil(dock([window(17), window(18, visible: true)]))
        XCTAssertNil(dock([window(17), window(18, frame: panel)]))
        XCTAssertNil(dock([window(17, visible: true), window(18, frame: panel)]))
        XCTAssertNil(dock([window(17, frame: bounds.offsetBy(dx: 1, dy: 0))]))
        XCTAssertNil(DesktopInput.dockWindow(in: [window(17)], owner: 10, frame: bounds))
        func reconciled(_ extra: [[String: Any]]) -> Bool {
            DesktopInput.uniqueOffscreenWindow([window(17)] + extra, owner: 9, id: 17,
                                               bounds: bounds, accessories: [.init(id: 18, frame: panel)])
        }
        XCTAssertFalse(valid([window(17), window(18, frame: panel)]))
        XCTAssertTrue(reconciled([window(18, frame: panel)]))
        XCTAssertFalse(reconciled([]))
        XCTAssertFalse(reconciled([window(19, frame: panel)]))
        XCTAssertFalse(reconciled([window(18, visible: true, frame: panel)]))
        XCTAssertFalse(reconciled([window(18, frame: panel), window(19, frame: panel)]))
        XCTAssertFalse(reconciled([window(18, frame: panel.offsetBy(dx: 1, dy: 0))]))
        let second = CGRect(x: 20, y: 120, width: 300, height: 100)
        func retained(_ entries: [[String: Any]]) -> Bool {
            DesktopInput.uniqueOffscreenWindow([window(17), window(18, frame: panel)] + entries,
                owner: 9, id: 17, bounds: bounds,
                accessories: [.init(id: 19, frame: second), .init(id: 18, frame: panel)])
        }
        func visibleDocument(_ extra: [String: Any]) -> Bool {
            DesktopInput.uniqueOffscreenWindow([window(17, visible: true), extra], owner: 9, id: 17,
                bounds: bounds, accessories: [.init(id: 19, frame: second)], allowVisibleDocument: true)
        }
        // AX can still list the intended non-article window while its
        // geometry, identity or hidden siblings have changed.
        func listed(_ items: [[String: Any]]) -> Bool {
            DesktopInput.uniqueOffscreenWindow(items, owner: 9, id: 17, bounds: bounds,
                                               allowVisibleDocument: true)
        }
        XCTAssertTrue(listed([window(17, visible: true)]))
        XCTAssertFalse(listed([window(17, visible: true), window(22)]))
        XCTAssertFalse(listed([window(22, visible: true)]))
        XCTAssertFalse(listed([window(17, visible: true, frame: bounds.offsetBy(dx: 1, dy: 0))]))
        XCTAssertTrue(visibleDocument(window(19, frame: second)))
        XCTAssertFalse(visibleDocument(window(19, visible: true, frame: second)))
        XCTAssertFalse(visibleDocument(window(20, frame: second)))
        XCTAssertTrue(retained([window(19, frame: second)]))
        XCTAssertFalse(retained([]))
        XCTAssertFalse(retained([window(19, frame: second), window(20)]))
        XCTAssertFalse(retained([window(19, visible: true, frame: second)]))
        XCTAssertFalse(retained([window(20, frame: second)]))
        XCTAssertFalse(retained([window(19, frame: second.offsetBy(dx: 1, dy: 0))]))
    }

    func testDockCandidateNeedsOneVisibleWindowAndStableHiddenInventory() throws {
        let frame = CGRect(x: 60, y: 40, width: 800, height: 700)
        let panel = CGRect(x: 120, y: 180, width: 500, height: 500)
        func row(_ id: Int, _ rect: CGRect, shown: Bool = false) -> [String: Any] {
            ["kCGWindowOwnerPID": pid_t(9), "kCGWindowNumber": CGWindowID(id), "kCGWindowLayer": 0,
             "kCGWindowIsOnscreen": shown, "kCGWindowBounds": rect.dictionaryRepresentation]
        }
        let visible = row(17, frame, shown: true), hidden = row(18, panel)
        let inventory = [visible, hidden]
        XCTAssertNil(DesktopInput.dockWindow(in: inventory, owner: 9, frame: frame))
        func candidate(_ rows: [[String: Any]]) -> DesktopInput.VisibleDockCandidate? {
            DesktopInput.VisibleDockCandidate(in: rows, owner: 9, frame: frame)
        }
        let first = try XCTUnwrap(candidate(inventory))
        XCTAssertEqual(first.window, 17)
        XCTAssertEqual(first, candidate([hidden, visible]))
        XCTAssertNil(candidate([]))
        XCTAssertNil(candidate([visible]))
        XCTAssertNil(candidate([row(17, frame), hidden]))
        // Off-Space or minimized documents cannot stand in for the visible one.
        XCTAssertNil(candidate([row(17, frame), row(18, panel, shown: true)]))
        XCTAssertNil(candidate([row(17, frame), row(18, frame, shown: true)]))
        XCTAssertNotEqual(first, candidate([visible, hidden, row(19, panel)]))
        XCTAssertNil(candidate([visible, row(18, frame)]))
        XCTAssertNil(candidate([visible, row(18, panel, shown: true), hidden]))
        XCTAssertNil(candidate([visible, row(19, panel, shown: true), hidden]))
        XCTAssertNil(candidate([visible, row(17, panel)]))
        XCTAssertNil(candidate([visible, row(0, panel)]))
        XCTAssertNil(candidate(inventory + [["kCGWindowOwnerPID": pid_t(9), "kCGWindowLayer": 0]]))
        XCTAssertNotEqual(first, candidate([row(42, frame, shown: true), hidden]))
        XCTAssertNotEqual(first, candidate([visible, row(19, panel)]))
        XCTAssertNotEqual(first, candidate([visible, row(18, panel.offsetBy(dx: 1, dy: 0))]))
    }

    func testDockReturnNeedsTheSameDocumentAndEveryHiddenSurface() throws {
        let frame = CGRect(x: 100, y: 50, width: 900, height: 750)
        func row(_ id: Int, shown: Bool = false, width: CGFloat = 130) -> [String: Any] {
            let rect = id == 17 ? frame : CGRect(x: 5, y: 12, width: width, height: 70)
            return ["kCGWindowOwnerPID": pid_t(9), "kCGWindowNumber": CGWindowID(id), "kCGWindowLayer": 0,
                    "kCGWindowIsOnscreen": shown, "kCGWindowBounds": rect.dictionaryRepresentation]
        }
        let siblings = [row(18), row(19), row(20)]
        let origin = try XCTUnwrap(DesktopInput.VisibleDockCandidate(
            in: [row(17, shown: true)] + siblings, owner: 9, frame: frame))
        func returned(_ rows: [[String: Any]]) -> Bool {
            DesktopInput.VisibleDockCandidate(in: rows, owner: 9, frame: frame) == origin
        }
        let document = row(17, shown: true)
        let focus = DesktopInput.Foreground(name: "Test", owner: 9, window: 17, frame: frame,
                                            element: AXUIElementCreateApplication(getpid()))
        let url = URL(fileURLWithPath: "/Test.app")
        let blocked = try XCTUnwrap(focus.dockOrigin(app: .current, url: url, rows: [document] + siblings) { false })
        XCTAssertEqual(blocked.returnURL, url)
        XCTAssertTrue(blocked.accessories.isEmpty)
        let verified = try XCTUnwrap(focus.dockOrigin(app: .current, url: url, rows: [document] + siblings) { true })
        XCTAssertEqual(verified.accessories, origin.hidden)
        let missing = verified.dockOrigin(app: .current, url: url, rows: []) { true }
        XCTAssertEqual(missing?.returnURL, url)
        XCTAssertEqual(missing?.accessories, [])
        XCTAssertNil(focus.dockOrigin(app: .current, url: url, rows: [document]) { true })
        XCTAssertTrue(returned([document] + siblings.reversed()))
        XCTAssertFalse(returned([document, row(18), row(19), row(20, width: 131)]))
        XCTAssertFalse(returned([document, row(18), row(19), row(20, shown: true)]))
        XCTAssertFalse(returned([document, row(18), row(19), row(21)]))
        let away = [row(17)] + siblings
        XCTAssertFalse(returned(away))
        XCTAssertNil(DesktopInput.dockWindow(in: away, owner: 9, frame: frame))
        func accepts(_ rows: [[String: Any]]) -> Bool {
            DesktopInput.uniqueOffscreenWindow(rows, owner: 9, id: origin.window, bounds: frame,
                                               accessories: origin.hidden)
        }
        XCTAssertTrue(accepts(away.reversed()))
        XCTAssertFalse(accepts([row(17, shown: true)] + siblings))
        XCTAssertFalse(accepts([row(17), row(18), row(19)]))
        XCTAssertFalse(accepts([row(17), row(18), row(19), row(20, shown: true)]))
        XCTAssertFalse(accepts([row(17), row(18), row(19), row(20, width: 131)]))
        XCTAssertFalse(accepts([row(17), row(18), row(19), row(21)]))
        XCTAssertFalse(accepts(away + [row(18)]))
        XCTAssertFalse(accepts(away + [["kCGWindowOwnerPID": pid_t(9)]]))
    }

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
