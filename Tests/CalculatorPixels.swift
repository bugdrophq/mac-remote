import Vision

// Shared by the physical runner and the private recording tests only.
// Crop the actual pixels before Vision scales the input. In landscape the
// Calculator window occupies only a small fraction of the app screenshot.
struct CalculatorPixels {
    let answers: Set<String>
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
        static func locate(_ keys: [Int: CGPoint]) -> Grid? {
            guard keys.count >= 4 else { return nil }
            for inverted in [false, true] {
                let samples = keys.map { digit, value in
                    (column: CGFloat((digit - 4) % 3), row: CGFloat(digit < 7 ? 1 : 0),
                     p: inverted ? CGPoint(x: 1 - value.x, y: 1 - value.y) : value)
                }
                guard let left = samples.min(by: { $0.column < $1.column }),
                      let right = samples.max(by: { $0.column < $1.column }),
                      let top = samples.first(where: { $0.row == 0 }),
                      let bottom = samples.first(where: { $0.row == 1 }),
                      right.column > left.column else { continue }
                let dx = (right.p.x - left.p.x) / (right.column - left.column)
                let dy = bottom.p.y - top.p.y
                let start = CGPoint(x: left.p.x - left.column * dx, y: top.p.y)
                guard (0.015...0.05).contains(dx), (0.035...0.1).contains(dy),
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
    }

    init(_ image: CGImage, highContrast: Bool = false) throws {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let rect = CGRect(x: w * 0.35, y: h * 0.35, width: w * 0.30, height: h * 0.30)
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
        let tokens = Set((request.results ?? []).compactMap {
            $0.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines)
        })
        // Optical location on the calibrated landscape phone, in top-left
        // normalized coordinates. Resolve rotation from the observed key rows.
        func key(_ label: String) -> CGPoint? {
            let hits = (request.results ?? []).filter { $0.topCandidates(1).first?.string == label }
            guard hits.count == 1, let box = hits.first?.boundingBox else { return nil }
            return CGPoint(x: 0.35 + box.midX * 0.30, y: 0.35 + (1 - box.midY) * 0.30)
        }
        func locate() -> Grid? {
            var keys = [Int: CGPoint]()
            for digit in 4...9 { keys[digit] = key(String(digit)) }
            return Grid.locate(keys)
        }
        if let found = locate() { grid = found }
        else if w < h && tokens.count >= 3 {
            try VNImageRequestHandler(cgImage: image, orientation: .left).perform([request])
            grid = locate()
        } else { grid = nil }
        keypad = tokens.intersection(["4", "5", "6", "7", "8", "9", "%", "AC"]).count >= 3
        answers = tokens.filter { $0.count == 3 && $0.allSatisfy(\.isNumber) }
    }
}
