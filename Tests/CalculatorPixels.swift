import Vision

// Shared by the physical runner and the private recording tests only.
// Crop the actual pixels before Vision scales the input. In landscape the
// Calculator window occupies only a small fraction of the app screenshot.
struct CalculatorPixels {
    let answers: Set<String>
    let readout: CGPoint?
    let keypad: Bool
    let litPercent: Int
    var seven: CGPoint? { grid?.origin }
    let grid: Grid?

    // Only infer multiplication and equals positions from a verified
    // centered basic Calculator layout on the disposable rig.
    struct Grid {
        let origin: CGPoint
        let dx: CGFloat
        let dy: CGFloat
        // Calibrate from at least four visible digit keys. Some phone PNGs
        // have the opposite backing rotation from the test recording.
        static func locate(_ keys: [Int: CGPoint], fullScreen: Bool = false) -> Grid? {
            guard keys.count >= 4 else { return nil }
            for inverted in [false, true] {
                let samples = keys.map { digit, value in
                    (column: CGFloat((digit - 4) % 3), row: CGFloat(digit < 7 ? 1 : 0),
                     p: inverted ? CGPoint(x: 1 - value.x, y: 1 - value.y) : value)
                }
                // OCR centers vary slightly even on one row. Use every
                // observation in stable order, not a random dictionary pair.
                func center(_ values: [CGFloat]) -> CGFloat? {
                    guard !values.isEmpty else { return nil }
                    return values.sorted().reduce(0, +) / CGFloat(values.count)
                }
                guard let first = samples.map(\.column).min(), let last = samples.map(\.column).max(),
                      last > first,
                      let left = center(samples.filter { $0.column == first }.map { $0.p.x }),
                      let right = center(samples.filter { $0.column == last }.map { $0.p.x }),
                      let top = center(samples.filter { $0.row == 0 }.map { $0.p.y }),
                      let bottom = center(samples.filter { $0.row == 1 }.map { $0.p.y }) else { continue }
                let dx = (right - left) / (last - first)
                let dy = bottom - top
                let start = CGPoint(x: left - first * dx, y: top)
                // Full-height landscape surface on the test phone, through
                // the 1.55x pinch. Keep the original limits on legacy replays.
                let pitch = fullScreen ? (0.048...0.105) : (0.015...0.05)
                let height = fullScreen ? (0.10...0.23) : (0.035...0.1)
                guard pitch.contains(dx), height.contains(dy),
                      abs(start.x + 1.5 * dx - 0.5) < 0.012,
                      samples.allSatisfy({ abs(start.x + dx * $0.column - $0.p.x) < 0.005 &&
                                           abs(start.y + dy * $0.row - $0.p.y) < 0.008 }) else { continue }
                return Grid(origin: start, dx: dx, dy: dy)
            }
            return nil
        }

        func point(column: Int, row: Int) -> CGPoint {
            CGPoint(x: origin.x + CGFloat(column) * dx, y: origin.y + CGFloat(row) * dy)
        }

        // The top digit row on the centered 1920 × 1080 fixture. Reject a
        // shifted, stretched or still-zoomed crop before mapping into Fit.
        func fittedKey(column: Int, screen: CGSize) -> CGPoint? {
            guard (0...3).contains(column), screen.width > 0, screen.height > 0,
                  abs(dx * 640 - 54) < 4, abs(dy * 320 - 54) < 4,
                  abs((origin.x - 0.5) * 640 + 81) < 5,
                  abs((origin.y - 0.5) * 320 + 19) < 5 else { return nil }
            let scale = min(screen.width / 1920, screen.height / 1080)
            let key = point(column: column, row: 0)
            return CGPoint(x: 0.5 + (key.x - 0.5) * 640 * scale / screen.width,
                           y: 0.5 + (key.y - 0.5) * 320 * scale / screen.height)
        }
    }

    // Read a small, centered area at the fitted desktop scale. Only the
    // current image supplies the key positions, including after rotation.
    static func fittedKey(_ image: CGImage, screen: CGSize, column: Int) throws -> CGPoint? {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let rotated = w < h && screen.width > screen.height
        guard screen.width > 0, screen.height > 0,
              abs((rotated ? h / w : w / h) - screen.width / screen.height) < 0.005 else { return nil }
        let scale = min((rotated ? h : w) / 1920, (rotated ? w : h) / 1080)
        let width = (rotated ? 320 : 640) * scale
        let height = (rotated ? 640 : 320) * scale
        guard let patch = image.cropping(to: CGRect(x: (w - width) / 2, y: (h - height) / 2,
                                                    width: width, height: height)) else { return nil }
        for contrast in [false, true] {
            let sample = try CalculatorPixels(patch, highContrast: contrast, fullScreen: true)
            if sample.keypad, let grid = sample.grid { return grid.fittedKey(column: column, screen: screen) }
        }
        return nil
    }

    init(_ image: CGImage, highContrast: Bool = false, fullScreen: Bool = false) throws {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let span: CGFloat = fullScreen ? 0.80 : 0.30
        let start = (1 - span) / 2
        let rect = CGRect(x: w * start, y: h * start, width: w * span, height: h * span)
        guard let region = image.cropping(to: rect) else { throw CocoaError(.fileReadCorruptFile) }
        // Materialize the subimage in a new buffer with a fixed pixel format and
        // size. Verify the grid at both live screenshot and replay backing scales.
        let scale = 1280 / CGFloat(max(region.width, region.height))
        let width = Int((CGFloat(region.width) * scale).rounded())
        let height = Int((CGFloat(region.height) * scale).rounded())
        guard let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { throw CocoaError(.fileReadCorruptFile) }
        bitmap.draw(region, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let pixels = bitmap.data?.assumingMemoryBound(to: UInt8.self) else { throw CocoaError(.fileReadCorruptFile) }
        let count = width * height
        litPercent = 100 * stride(from: 0, to: count, by: 16).filter { pixels[$0] > 20 }.count * 16 / count
        if highContrast {
            // Separate white labels from the gray key faces on the test rig.
            for i in 0..<count { pixels[i] = UInt8(clamping: (Int(pixels[i]) - 135) * 4) }
        }
        guard let image = bitmap.makeImage() else { throw CocoaError(.fileReadCorruptFile) }
        let request = VNRecognizeTextRequest()
        request.usesLanguageCorrection = false
        request.minimumTextHeight = 0.015
        request.recognitionLevel = .accurate
        let orientation: CGImagePropertyOrientation = w < h ? .right : .up
        try VNImageRequestHandler(cgImage: image, orientation: orientation).perform([request])
        func labels() -> Set<String> {
            Set((request.results ?? []).compactMap {
                $0.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines)
            })
        }
        var tokens = labels()
        // Optical location on the calibrated landscape phone, in top-left
        // normalized coordinates. Resolve rotation from the observed key rows.
        func key(_ label: String) -> CGPoint? {
            let hits = (request.results ?? []).filter { $0.topCandidates(1).first?.string == label }
            guard hits.count == 1, let box = hits.first?.boundingBox else { return nil }
            return CGPoint(x: start + box.midX * span, y: start + (1 - box.midY) * span)
        }
        func locate() -> Grid? {
            var keys = [Int: CGPoint]()
            for digit in 4...9 { keys[digit] = key(String(digit)) }
            return Grid.locate(keys, fullScreen: fullScreen)
        }
        if let found = locate() { grid = found }
        else if fullScreen || w < h && tokens.count >= 3 {
            // An inverted first read may yield no labels at all. A validated
            // grid, answer and keypad must describe the same orientation.
            try VNImageRequestHandler(cgImage: image, orientation: w < h ? .left : .down).perform([request])
            grid = locate()
            if grid != nil { tokens = labels() }
            else { tokens.formUnion(labels()) } // conservative Stop/clear checks
        } else { grid = nil }
        keypad = tokens.intersection(["4", "5", "6", "7", "8", "9", "%", "AC"]).count >= 3
        answers = tokens.filter { $0.count == 3 && $0.allSatisfy(\.isNumber) }
        // Only the center of a single, fresh result above the calibrated keys.
        // Resolve rotation independently of the grid's backing orientation.
        if let grid, answers.count == 1, let answer = answers.first, let point = key(answer) {
            readout = [point, CGPoint(x: 1 - point.x, y: 1 - point.y)].first {
                let rows = (grid.origin.y - $0.y) / grid.dy
                return (1.6...2.9).contains(rows) && (grid.origin.x ... grid.origin.x + 3.3 * grid.dx).contains($0.x)
            }
        } else { readout = nil }
    }
}
