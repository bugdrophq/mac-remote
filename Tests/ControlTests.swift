import XCTest
@testable import RemotePair

final class RecordingInput: InputSink {
    var available = true
    var actions: [RemoteAction] = []
    var releases = 0
    func perform(_ action: RemoteAction, before deadline: ContinuousClock.Instant) -> Bool {
        guard ContinuousClock.now < deadline else { return false }
        actions.append(action)
        if action.finishesDrag { releaseDrag() }
        return true
    }
    func releaseDrag() { releases += 1 }
}

final class ControlTests: XCTestCase {
    func testWindowRequiresReadableChildrenAndNoSheet() {
        XCTAssertTrue(DesktopInput.permitsWindowChild(role: "AXButton"))
        XCTAssertFalse(DesktopInput.permitsWindowChild(role: "AXSheet"))
        XCTAssertFalse(DesktopInput.permitsWindowChild(role: nil))
        XCTAssertFalse(DesktopInput.permitsWindowChild(role: ""))
    }

    func testWindowDragAnchorsAndRejectsChangedGeometry() throws {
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
            gate.stop()
            XCTAssertEqual(sink.releases, 1)
            XCTAssertEqual(sink.actions, [.begin(.zero)])
            XCTAssertFalse(gate.active)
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
        let end = CGPoint(x: 700, y: 300)
        let (down, _) = try XCTUnwrap(DesktopInput.pointerEvents(at: .zero, dragging: false))
        let (move, up) = try XCTUnwrap(DesktopInput.pointerEvents(at: end, dragging: true))
        var posted: [CGEvent] = []
        XCTAssertTrue(drag.post(.begin(.zero), event: { posted.append(down) },
                                release: { XCTFail("Released at the initial position") }))
        XCTAssertTrue(drag.post(.drop(CGPoint(x: 0.7, y: 0.3)), event: { posted.append(move) },
                                release: { posted.append(up) }))
        XCTAssertEqual(posted.map(\.type), [.leftMouseDown, .leftMouseDragged, .leftMouseUp])
        XCTAssertEqual(posted.map(\.location), [.zero, end, end])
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
