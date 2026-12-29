import Foundation

struct Viewport {
    let bounds: CGSize
    let content: CGSize
    let zoom: CGFloat
    let pan: CGSize

    init(bounds: CGSize, content: CGSize, zoom: CGFloat = 1, pan: CGSize = .zero) {
        self.bounds = bounds
        self.content = content
        self.zoom = min(5, max(1, zoom))
        let size = Self.fit(bounds, content)
        let dx = max(0, (size.width * self.zoom - bounds.width) / 2)
        let dy = max(0, (size.height * self.zoom - bounds.height) / 2)
        self.pan = CGSize(width: min(dx, max(-dx, pan.width)), height: min(dy, max(-dy, pan.height)))
    }

    private static func fit(_ bounds: CGSize, _ content: CGSize) -> CGSize {
        guard content.width > 0, content.height > 0 else { return .zero }
        let scale = min(bounds.width / content.width, bounds.height / content.height)
        return CGSize(width: content.width * scale, height: content.height * scale)
    }

    var image: CGRect {
        let fit = Self.fit(bounds, content)
        let w = fit.width * zoom, h = fit.height * zoom
        return CGRect(x: (bounds.width - w) / 2 + pan.width, y: (bounds.height - h) / 2 + pan.height,
                      width: w, height: h)
    }

    func normalized(_ point: CGPoint) -> CGPoint? {
        guard CGRect(origin: .zero, size: bounds).contains(point), image.contains(point) else { return nil }
        return CGPoint(x: (point.x - image.minX) / image.width, y: (point.y - image.minY) / image.height)
    }
}

enum RemoteAction: Codable, Equatable {
    case click(CGPoint), begin(CGPoint), move(CGPoint), drop(CGPoint), end
    case scroll(CGPoint, Int), text(String), delete

    var point: CGPoint? {
        switch self {
        case .click(let p), .begin(let p), .move(let p), .drop(let p), .scroll(let p, _): return p
        default: return nil
        }
    }

    var finishesDrag: Bool {
        switch self {
        case .drop, .end: return true
        default: return false
        }
    }

    func valid(dragging: Bool) -> Bool {
        if let point, !(0..<1).contains(point.x) || !(0..<1).contains(point.y) { return false }
        switch self {
        case .move, .drop, .end: return dragging
        case .scroll(_, let dy): return !dragging && dy != 0 && (-480...480).contains(dy)
        case .text(let text):
            return !dragging && (1...64).contains(text.utf8.count)
                && !text.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
        case .delete, .click, .begin: return !dragging
        }
    }
}

struct ControlPacket: Codable, Equatable {
    let stream: UUID
    let grant: UUID
    let sequence: UInt64
    let sent: Date
    let action: RemoteAction
}
