import AVFoundation
import CoreImage
import Vision
import XCTest

// Independent evidence from the physical runner's recording. Does not replace
// the live XCTest. Use only a private export of a Calculator-only run.
final class RecordedViewTests: XCTestCase {
    func testSpanRequiresBothEdgesAndContinuousHighlight() throws {
        let base = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 311, height: 48))
        func band(_ spans: Range<Int>...) throws -> CGImage {
            let line = spans.reduce(base) { image, span in
                let box = CGRect(x: span.lowerBound, y: 10, width: span.count, height: 28)
                return CIImage(color: .blue).cropped(to: box).composited(over: image)
            }
            return try XCTUnwrap(CIContext().createCGImage(line, from: base.extent))
        }
        let first = try band(63..<211), next = try band(137..<256)
        XCTAssertTrue(ReadingPixels.highlights(4..<14, in: first))
        XCTAssertTrue(ReadingPixels.highlights(9..<17, in: next))
        XCTAssertFalse(ReadingPixels.highlights(9..<17, in: first))
        XCTAssertFalse(ReadingPixels.highlights(4..<14, in: try band(63..<66)))
        XCTAssertFalse(ReadingPixels.highlights(4..<14, in: try band(63..<82, 193..<211)))
        XCTAssertFalse(ReadingPixels.highlights(4..<14, in: try band(78..<211)))
    }

    func testDockMovementRequiresNewConsecutiveStableObservations() throws {
        let icons = [120, 344, 320].map { CGPoint(x: $0, y: 395) }
        func shifted(_ x: CGFloat) -> [CGPoint] { icons.map { CGPoint(x: $0.x + x, y: $0.y) } }
        let moved = shifted(19.56)
        func sample(_ frames: [[CGPoint]]) -> [CGPoint]? {
            var remaining = frames[...]
            return ReadingPixels.settledDock(count: 3) {
                guard let frame = remaining.popFirst() else { XCTFail("Extra read"); return [] }
                return frame
            }
        }
        XCTAssertEqual(sample([icons, shifted(1)]), shifted(1))
        XCTAssertEqual(sample([icons, moved, moved, shifted(20)]), shifted(20))
        XCTAssertNil(sample([icons, moved, icons, moved]))
        XCTAssertNil(sample([icons, moved, moved, shifted(22.56)]))
        XCTAssertNil(sample([icons, moved, shifted(17.5), shifted(21.5)]))
        XCTAssertNil(sample([icons, Array(moved.dropLast())]))
        var reads = 0
        XCTAssertThrowsError(try ReadingPixels.settledDock(count: 3) {
            reads += 1
            if reads == 1 { return icons }
            throw CocoaError(.userCancelled)
        })
        XCTAssertEqual(reads, 2)
    }

    func testArrivalNeedsTwoFreshUniqueStationaryHeadings() {
        let point = CGPoint(x: 400, y: 90)
        let arrival = ["Juniper Harbor": [point]]
        XCTAssertTrue(ReadingPixels.stableArrival([arrival, arrival]))
        XCTAssertFalse(ReadingPixels.stableArrival([arrival]))
        XCTAssertFalse(ReadingPixels.stableArrival([arrival, [:]]))
        XCTAssertFalse(ReadingPixels.stableArrival([arrival, ["Juniper Harbor": [point, point]]]))
        XCTAssertFalse(ReadingPixels.stableArrival([arrival, ["Juniper Harbor": [CGPoint(x: 403, y: 90)]]]))
        for other in ["The morning ferry", "Cross the bay", "Boarding pier"] {
            XCTAssertFalse(ReadingPixels.stableArrival([arrival, ["Juniper Harbor": [point], other: [point]]]))
        }
    }

    func testInvertedDepartureCannotSetReadingOrientation() {
        let screen = CGRect(x: 0, y: 0, width: 896, height: 414)
        XCTAssertTrue(ReadingPixels.departure(CGPoint(x: 400, y: 91), on: screen))
        XCTAssertFalse(ReadingPixels.departure(CGPoint(x: 496, y: 323), on: screen))
        XCTAssertFalse(ReadingPixels.departure(CGPoint(x: -1, y: 91), on: screen))
    }

    func testFreshLinkUsesOnlyUniqueStableLabelsFromNewScreenshot() {
        let pier = CGPoint(x: 405, y: 224), link = CGPoint(x: 366, y: 252)
        let fresh = CGPoint(x: 367, y: 251), shifted = CGPoint(x: 366, y: 255)
        func read(_ piers: [CGPoint], _ links: [CGPoint], close: CGPoint? = nil) -> CGPoint? {
            ReadingPixels.freshLink(piers: piers, links: links, prior: (pier, link)) {
                XCTAssertTrue(links.isEmpty)
                return close
            }
        }
        XCTAssertEqual(read([pier], [fresh]), fresh)
        XCTAssertEqual(read([pier], [], close: fresh), fresh)
        XCTAssertNil(read([pier], []))
        XCTAssertNil(read([], [fresh]))
        XCTAssertNil(read([pier, pier], [fresh]))
        XCTAssertNil(read([pier], [fresh, fresh], close: fresh))
        XCTAssertNil(read([pier], [shifted], close: fresh))
        XCTAssertNil(read([pier], [], close: shifted))
        XCTAssertNil(read([CGPoint(x: 408, y: 224)], [fresh]))
    }

    func testFreshArticleLabelRejectsMissingOrMovedLink() throws {
        let surface = CGRect(x: 0, y: 115, width: 896, height: 214)
        let context = CIContext()
        func link(_ image: CIImage, _ y: Double) throws -> CGPoint? {
            try ReadingPixels.link(in: image, context: context, screen: CGSize(width: 896, height: 414),
                                    surface: surface, near: CGPoint(x: 348, y: y))
        }
        let black = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 1792, height: 828))
        XCTAssertNil(try link(black, 303))
        if let files = ProcessInfo.processInfo.environment["DESKTOP_SCROLL_FRAMES"]?.split(separator: ":") {
            for name in files {
                let image = try XCTUnwrap(CIImage(contentsOf: URL(fileURLWithPath: String(name))))
                for y in [299.0, 299.6, 293, 305] {
                    let found = try ReadingPixels.link(in: image, context: context,
                        screen: CGSize(width: 896, height: 414), surface: surface,
                        near: CGPoint(x: 366.25, y: y))
                    XCTAssertEqual(found != nil, abs(y - 300) <= 2)
                }
            }
        }
        if let files = ProcessInfo.processInfo.environment["DESKTOP_LINK_FRAMES"]?.split(separator: ":") {
            for name in files {
                let image = try XCTUnwrap(CIImage(contentsOf: URL(fileURLWithPath: String(name))))
                let screen = CGSize(width: 896, height: 414)
                for offset: CGFloat in [0, -6, 6] {
                    let found = try ReadingPixels.link(in: image, context: context, screen: screen,
                        surface: surface, near: CGPoint(x: 366.5, y: 295.2 + offset))
                    XCTAssertEqual(found != nil, offset == 0)
                }
            }
        }
        if let files = ProcessInfo.processInfo.environment["READING_FRAMES"]?.split(separator: ":") {
            // Two private pairs six seconds apart, then the departure page.
            XCTAssertEqual(files.count, 5)
            for (name, y) in zip(files, [313.0, 313, 303, 303, 0]) {
                let image = try XCTUnwrap(CIImage(contentsOf: URL(fileURLWithPath: String(name))))
                if y > 0 { XCTAssertNotNil(try link(image, y)) }
                XCTAssertNil(try link(image, y > 0 ? y - 6 : 303))
            }
        }
    }

    func testBlackScreenshotNeverQualifiesAsCalculator() throws {
        let bitmap = try XCTUnwrap(CGContext(data: nil, width: 1792, height: 828, bitsPerComponent: 8,
            bytesPerRow: 1792, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        bitmap.clear(CGRect(x: 0, y: 0, width: 1792, height: 828))
        let frame = try CalculatorPixels(XCTUnwrap(bitmap.makeImage()))
        XCTAssertEqual(frame.litPercent, 0)
        XCTAssertFalse(frame.keypad)
        XCTAssertTrue(frame.answers.isEmpty)
        let contrast = try CalculatorPixels(XCTUnwrap(bitmap.makeImage()), highContrast: true)
        XCTAssertFalse(contrast.keypad)
        XCTAssertNil(contrast.grid)
        XCTAssertTrue(contrast.answers.isEmpty)
        XCTAssertNil(try CalculatorPixels.fittedKey(XCTUnwrap(bitmap.makeImage()),
            screen: CGSize(width: 896, height: 414), column: 3))
    }

    func testFittedKeyRejectsShiftAndScaleAfterRotation() throws {
        let grid = CalculatorPixels.Grid(origin: CGPoint(x: 239.0 / 640, y: 141.0 / 320),
                                         dx: 54.0 / 640, dy: 54.0 / 320)
        for screen in [CGSize(width: 896, height: 414), CGSize(width: 414, height: 896)] {
            let scale = min(screen.width / 1920, screen.height / 1080)
            let key = try XCTUnwrap(grid.fittedKey(column: 3, screen: screen))
            XCTAssertEqual(key.x * screen.width, screen.width / 2 + 81 * scale, accuracy: 0.01)
            XCTAssertEqual(key.y * screen.height, screen.height / 2 - 19 * scale, accuracy: 0.01)
            XCTAssertNil(grid.fittedKey(column: 4, screen: screen))
            let moved = CalculatorPixels.Grid(origin: CGPoint(x: 0.4, y: 0.44), dx: grid.dx, dy: grid.dy)
            let enlarged = CalculatorPixels.Grid(origin: grid.origin, dx: grid.dx * 2, dy: grid.dy * 2)
            XCTAssertNil(moved.fittedKey(column: 2, screen: screen))
            XCTAssertNil(enlarged.fittedKey(column: 2, screen: screen))
        }
    }

    func testVisualGridRequiresConsistentKeysInBothRotations() throws {
        let keys = [7: CGPoint(x: 0.455, y: 0.54), 9: CGPoint(x: 0.515, y: 0.54),
                    5: CGPoint(x: 0.485, y: 0.605), 6: CGPoint(x: 0.515, y: 0.605)]
        let grid = try XCTUnwrap(CalculatorPixels.Grid.locate(keys))
        XCTAssertEqual(grid.origin, keys[7])
        let rotated = keys.mapValues { CGPoint(x: 1 - $0.x, y: 1 - $0.y) }
        let recovered = try XCTUnwrap(CalculatorPixels.Grid.locate(rotated))
        XCTAssertEqual(recovered.origin.x, grid.origin.x, accuracy: 0.0001)
        XCTAssertEqual(recovered.origin.y, grid.origin.y, accuracy: 0.0001)
        var ambiguous = keys
        ambiguous[8] = CGPoint(x: 0.6, y: 0.5)
        XCTAssertNil(CalculatorPixels.Grid.locate(ambiguous))
        XCTAssertNil(CalculatorPixels.Grid.locate([7: keys[7]!, 9: keys[9]!]))
    }

    func testKeypadUsesEveryRowAnchorDespiteOCRJitter() throws {
        let points = [7: CGPoint(x: 0.411, y: 0.518), 8: CGPoint(x: 0.47, y: 0.52),
                      9: CGPoint(x: 0.529, y: 0.522), 4: CGPoint(x: 0.409, y: 0.652),
                      6: CGPoint(x: 0.531, y: 0.648)]
        let grid = try XCTUnwrap(CalculatorPixels.Grid.locate(points, fullScreen: true))
        XCTAssertEqual(grid.origin.x, 0.41, accuracy: 0.00001)
        XCTAssertEqual(grid.origin.y, 0.52, accuracy: 0.00001)
        XCTAssertEqual(grid.dx, 0.06, accuracy: 0.00001)
        XCTAssertEqual(grid.dy, 0.13, accuracy: 0.00001)
        var inconsistent = points
        inconsistent[9]?.y += 0.04
        XCTAssertNil(CalculatorPixels.Grid.locate(inconsistent, fullScreen: true))
    }

    func testLandscapeCalibrationUsesFreshFullScreenGrid() throws {
        let keys = [7: CGPoint(x: 0.41, y: 0.52), 8: CGPoint(x: 0.47, y: 0.52),
                    9: CGPoint(x: 0.53, y: 0.52), 6: CGPoint(x: 0.53, y: 0.65)]
        XCTAssertNil(CalculatorPixels.Grid.locate(keys))
        let grid = try XCTUnwrap(CalculatorPixels.Grid.locate(keys, fullScreen: true))
        XCTAssertEqual(grid.dx, 0.06, accuracy: 0.001)
        XCTAssertEqual(grid.dy, 0.13, accuracy: 0.001)
        var stale = keys
        stale[8] = CGPoint(x: 0.47, y: 0.49)
        XCTAssertNil(CalculatorPixels.Grid.locate(stale, fullScreen: true))
    }

    private struct Reading {
        let time: Double
        let labels: Set<String>
        let results: Set<String>
        let litFraction: Double

        var fullScreen: Bool { calculator && labels.contains("viewonly") }
        var connected: Bool { fullScreen || (labels.contains("macconnected") && labels.contains("disconnect")) }
        var calculator: Bool { labels.contains { $0.contains("live") && $0.contains("calculator") } }
        var off: Bool { labels.contains("sharingisoff") && !calculator }
    }

    func testRecordedResultsAndClear() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["CALCULATOR_RECORDING"] else { throw XCTSkip("No private recording supplied") }
        let first = try XCTUnwrap(env["EXPECTED_FIRST"])
        let second = try XCTUnwrap(env["EXPECTED_SECOND"])
        guard first != second, [first, second].allSatisfy({ $0.count == 3 && $0.allSatisfy(\.isNumber) })
        else { return XCTFail("Supply two distinct three-digit answers") }
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.10, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = generator.requestedTimeToleranceBefore
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 3, duration < 300 else { return XCTFail("Invalid recording duration") }
        var matched = [0, 0]
        var baselineFrames = 0
        var firstTimes = [Double]()
        var secondTimes = [Double]()
        for t in stride(from: 0.5, through: duration - 0.3, by: 1.0) {
            let frame = try autoreleasepool {
                var time = CMTime.invalid
                let image = try generator.copyCGImage(at: CMTime(seconds: t, preferredTimescale: 600),
                                                       actualTime: &time)
                let reading = try read(image, time: time)
                if reading.connected && reading.calculator {
                    let sample = try CalculatorPixels(image, fullScreen: reading.fullScreen)
                    for (index, answer) in [first, second].enumerated() where reading.results.contains(answer) {
                        if sample.keypad && sample.answers == [answer] { matched[index] += 1 }
                    }
                    if reading.results.isDisjoint(with: [first, second]) {
                        XCTAssertTrue(sample.answers.isDisjoint(with: [first, second]))
                    }
                }
                return reading
            }
            guard frame.connected, frame.calculator, frame.litFraction > 0.05 else { continue }
            guard !frame.results.isSuperset(of: [first, second]) else { return XCTFail("Ambiguous answer") }
            if frame.results.contains(second) {
                guard firstTimes.count >= 2 else { return XCTFail("Second answer appeared too early") }
                secondTimes.append(frame.time)
            } else if frame.results.contains(first) {
                guard baselineFrames >= 2, secondTimes.isEmpty else { return XCTFail("Missing baseline or out-of-order answer") }
                firstTimes.append(frame.time)
            } else if firstTimes.isEmpty && frame.results.contains("%") &&
                        !frame.results.contains(where: { $0.count >= 3 && $0.allSatisfy(\.isNumber) }) {
                // Confirm a visible keypad. Zero is checked independently on the Mac.
                baselineFrames += 1
            }
        }
        XCTAssertGreaterThanOrEqual(secondTimes.count, 2)
        for count in matched { XCTAssertGreaterThanOrEqual(count, 2, "Live reader missed recording") }
        // Seeking near the end can return the penultimate frame. Decode the
        // tail sequentially to distinguish a black transition from sharing off.
        let track = try await asset.loadTracks(withMediaType: .video).first
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: try XCTUnwrap(track), outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        reader.add(output)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: duration - 0.3, preferredTimescale: 600),
                                       end: .positiveInfinity)
        guard reader.startReading() else { return XCTFail("Cannot read recording tail") }
        let context = CIContext()
        var tail = [Reading]()
        while let sample = output.copyNextSampleBuffer() {
            let source = CIImage(cvPixelBuffer: try XCTUnwrap(CMSampleBufferGetImageBuffer(sample)))
            let image = try XCTUnwrap(context.createCGImage(source, from: source.extent))
            tail.append(try read(image, time: CMSampleBufferGetPresentationTimeStamp(sample)))
        }
        XCTAssertEqual(reader.status, .completed)
        let final = try XCTUnwrap(tail.last)
        let previous = try XCTUnwrap(tail.dropLast().last)
        XCTAssertTrue(final.off, "Missing explicit sharing-off status")
        XCTAssertTrue(previous.off || previous.litFraction < 0.01, "Calculator image remains visible")
        XCTAssertGreaterThan(previous.time, try XCTUnwrap(secondTimes.last))
        XCTAssertGreaterThan(final.time, previous.time)
        for frame in [previous, final] {
            XCTAssertTrue(frame.connected, "App must remain connected after Stop")
            XCTAssertTrue(frame.results.isDisjoint(with: [first, second]))
        }
        print("First observed at", try XCTUnwrap(firstTimes.first), "second at",
              try XCTUnwrap(secondTimes.first), "cleared at", previous.time, "off at", final.time)
    }

    private func read(_ image: CGImage, time: CMTime) throws -> Reading {
        let request = VNRecognizeTextRequest()
        request.usesLanguageCorrection = false
        request.recognitionLevel = .accurate
        try VNImageRequestHandler(cgImage: image).perform([request])
        var labels = Set<String>()
        var results = Set<String>()
        let center = CGRect(x: 0.25, y: 0.15, width: 0.5, height: 0.7)
        for observation in request.results ?? [] {
            guard let text = observation.topCandidates(1).first?.string else { continue }
            labels.insert(text.lowercased().replacingOccurrences(of: " ", with: ""))
            if center.contains(observation.boundingBox) { results.insert(text.trimmingCharacters(in: .whitespaces)) }
        }
        // The middle 30% includes the keypad in both layouts.
        // Check actual pixel removal even if the last frame precedes the label update.
        let roi = CGRect(x: Double(image.width) * 0.35, y: Double(image.height) * 0.35,
                         width: Double(image.width) * 0.30, height: Double(image.height) * 0.30)
        let crop = try XCTUnwrap(image.cropping(to: roi))
        let context = try XCTUnwrap(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8,
            bytesPerRow: 64, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.draw(crop, in: CGRect(x: 0, y: 0, width: 64, height: 64))
        let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        let bright = (0..<4096).filter { bytes[$0] > 16 }.count
        return Reading(time: time.seconds, labels: labels, results: results, litFraction: Double(bright) / 4096)
    }
}
