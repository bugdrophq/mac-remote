import Vision

// Shared by the physical runner and the private recording tests only.
// Crop the actual pixels before Vision scales the input. In landscape the
// Calculator window occupies only a small fraction of the app screenshot.
struct CalculatorPixels {
    let answers: Set<String>
    let keypad: Bool
    let observations: Int
    let litPercent: Int

    init(_ image: CGImage) throws {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let rect = CGRect(x: w * 0.35, y: h * 0.35, width: w * 0.30, height: h * 0.30)
        guard let region = image.cropping(to: rect) else { throw CocoaError(.fileReadCorruptFile) }
        // Materialize the subimage in a new buffer with a fixed pixel format and
        // size. The original screenshot and movie have different backing scales.
        let scale = 1076 / CGFloat(max(region.width, region.height))
        let width = Int((CGFloat(region.width) * scale).rounded())
        let height = Int((CGFloat(region.height) * scale).rounded())
        guard let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { throw CocoaError(.fileReadCorruptFile) }
        bitmap.draw(region, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let pixels = bitmap.data?.assumingMemoryBound(to: UInt8.self), let image = bitmap.makeImage()
        else { throw CocoaError(.fileReadCorruptFile) }
        let count = width * height
        litPercent = 100 * stride(from: 0, to: count, by: 16).filter { pixels[$0] > 20 }.count * 16 / count
        let request = VNRecognizeTextRequest()
        request.usesLanguageCorrection = false
        request.minimumTextHeight = 0.015
        request.recognitionLevel = .accurate
        let orientation: CGImagePropertyOrientation = w < h ? .right : .up
        try VNImageRequestHandler(cgImage: image, orientation: orientation).perform([request])
        let tokens = Set((request.results ?? []).compactMap {
            $0.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines)
        })
        observations = tokens.count
        keypad = tokens.intersection(["4", "5", "6", "7", "8", "9", "%", "AC"]).count >= 3
        answers = tokens.filter { $0.count == 3 && $0.allSatisfy(\.isNumber) }
    }
}
