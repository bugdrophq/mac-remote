import CoreImage
import Vision

// Work from a new upright screenshot. The previous link is only a search
// region. Return the newly recognized label position or no target at all.
enum ReadingPixels {
    // The caller verifies every icon, its neighbors and the current grant
    // on each read. Only the newest observation can supply a tap point.
    static func settledDock(count: Int, read: () throws -> [CGPoint]) rethrows -> [CGPoint]? {
        func agrees(_ a: [CGPoint], _ b: [CGPoint]) -> Bool {
            a.count == count && b.count == count &&
                zip(a, b).allSatisfy { hypot($0.x - $1.x, $0.y - $1.y) < 3 }
        }
        let first = try read(), next = try read()
        guard count > 0, first.count == count, next.count == count else { return nil }
        if agrees(first, next) { return next }
        // A Dock shift can occur between screenshots. Require two more
        // complete reads matching each other and the new layout. Never retap.
        let third = try read()
        guard agrees(next, third) else { return nil }
        let last = try read()
        return agrees(next, last) && agrees(third, last) ? last : nil
    }

    static func stableArrival(_ observations: [[String: [CGPoint]]]) -> Bool {
        guard observations.count == 2 else { return false }
        let headings = observations.compactMap { labels -> CGPoint? in
            guard let heading = labels["Juniper Harbor"], heading.count == 1,
                  labels["Boarding pier"] == nil, labels["Cross the bay"] == nil,
                  labels["The morning ferry"] == nil else { return nil }
            return heading[0]
        }
        return headings.count == 2 && hypot(headings[0].x - headings[1].x, headings[0].y - headings[1].y) < 3
    }

    // Vision can read an upside-down heading. On the cleared desktop the
    // departure heading must be in the upper part of the screen.
    static func departure(_ point: CGPoint, on screen: CGRect) -> Bool {
        screen.contains(point) && point.y < screen.minY + screen.height / 3
    }

    // Read both labels again on the second screenshot. A narrower crop
    // can recover missing text, never override a conflicting observation.
    static func freshLink(piers: [CGPoint], links: [CGPoint], prior: (pier: CGPoint, link: CGPoint),
                          close: () throws -> CGPoint?) rethrows -> CGPoint? {
        func agrees(_ point: CGPoint, _ original: CGPoint) -> Bool {
            abs(point.x - original.x) <= 2 && abs(point.y - original.y) <= 2
        }
        guard piers.count == 1, agrees(piers[0], prior.pier), links.count <= 1,
              let point = try links.first ?? close(), agrees(point, prior.link),
              piers[0].y < point.y else { return nil }
        return point
    }

    static func link(in image: CIImage, context: CIContext, screen: CGSize,
                     surface: CGRect, near prior: CGPoint) throws -> CGPoint? {
        guard screen.width > 0, screen.height > 0, surface.contains(prior) else { return nil }
        // Avoid resampling a different fractional edge for small OCR jitter.
        // Only align the crop. Check the new result against the original point.
        let region = CGRect(x: prior.x.rounded() - 40, y: prior.y.rounded() - 13, width: 80, height: 26)
        guard surface.contains(region) else { return nil }
        let sx = image.extent.width / screen.width, sy = image.extent.height / screen.height
        let crop = CGRect(x: image.extent.minX + region.minX * sx,
                          y: image.extent.maxY - region.maxY * sy,
                          width: region.width * sx, height: region.height * sy)
        // Enlarging small display text too far can merge glyphs. Retry
        // the same fresh crop only when there was no exact match.
        for scale: CGFloat in [4, 2] {
            let patch = image.cropped(to: crop).transformed(by: .init(scaleX: scale, y: scale))
            guard let pixels = context.createCGImage(patch, from: patch.extent) else { return nil }
            let request = VNRecognizeTextRequest()
            request.usesLanguageCorrection = false
            try VNImageRequestHandler(cgImage: pixels, orientation: .up).perform([request])
            let matches = request.results?.filter { $0.topCandidates(1).first?.string == "Cross the bay" }
            if matches?.isEmpty == true { continue }
            guard matches?.count == 1, let box = matches?.first?.boundingBox else { return nil }
            let point = CGPoint(x: region.minX + box.midX * region.width,
                                y: region.minY + (1 - box.midY) * region.height)
            guard abs(point.x - prior.x) <= 2, abs(point.y - prior.y) <= 2 else { return nil }
            return point
        }
        return nil
    }
}
