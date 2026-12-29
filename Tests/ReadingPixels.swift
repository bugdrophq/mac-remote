import CoreImage
import Vision

// Work from a new upright screenshot. The previous link is only a search
// region. Return the newly recognized label position or no target at all.
enum ReadingPixels {
    static func link(in image: CIImage, context: CIContext, screen: CGSize,
                     surface: CGRect, near prior: CGPoint) throws -> CGPoint? {
        guard screen.width > 0, screen.height > 0, surface.contains(prior) else { return nil }
        let region = CGRect(x: prior.x - 40, y: prior.y - 13, width: 80, height: 26)
        guard surface.contains(region) else { return nil }
        let sx = image.extent.width / screen.width, sy = image.extent.height / screen.height
        let crop = CGRect(x: image.extent.minX + region.minX * sx,
                          y: image.extent.maxY - region.maxY * sy,
                          width: region.width * sx, height: region.height * sy)
        let patch = image.cropped(to: crop).transformed(by: .init(scaleX: 4, y: 4))
        guard let pixels = context.createCGImage(patch, from: patch.extent) else { return nil }
        let request = VNRecognizeTextRequest()
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: pixels, orientation: .up).perform([request])
        let matches = request.results?.filter { $0.topCandidates(1).first?.string == "Cross the bay" }
        guard matches?.count == 1, let box = matches?.first?.boundingBox else { return nil }
        let point = CGPoint(x: region.minX + box.midX * region.width,
                            y: region.minY + (1 - box.midY) * region.height)
        guard abs(point.x - prior.x) <= 2, abs(point.y - prior.y) <= 2 else { return nil }
        return point
    }
}
