import Foundation

// Only a new sequence can deliver single-finger input. Two contacts
// may adjust the local picture if at least one started on the surface.
struct SurfaceContacts {
    private enum Route { case image, overlay, viewport, blocked }
    private var route = Route.blocked
    var single: Bool { route == .image }
    var pair: Bool { route == .viewport }

    mutating func begin(added: Int, total: Int, onSurface: Bool) {
        if added == total {
            if total == 1 { route = onSurface ? .image : .overlay }
            else { route = total == 2 && onSurface ? .viewport : .blocked }
        } else if added == 1 && total == 2 && (single || (route == .overlay && onSurface)) {
            route = .viewport
        } else {
            route = .blocked
        }
    }

    // Tap and drag callbacks can run after the window sees the lift.
    mutating func end() { if !single { cancel() } }
    mutating func cancel() { route = .blocked }
}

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
        // While zoomed, a wide desktop in portrait can still move vertically
        // inside the letterbox. Keep all of that axis visible when it fits.
        func travel(_ length: CGFloat, _ available: CGFloat, _ scale: CGFloat) -> CGFloat {
            let extra = length * scale - available
            return extra >= 0 ? extra / 2 : min(-extra, length * (scale - 1)) / 2
        }
        let dx = travel(size.width, bounds.width, self.zoom)
        let dy = travel(size.height, bounds.height, self.zoom)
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

    // Trackpad motion stays local. Keep the hotspot inside the visible image,
    // away from the exclusive right and bottom edges of normalized input.
    func pointer(_ position: CGPoint?, movingBy delta: CGPoint = .zero) -> CGPoint? {
        let visible = image.intersection(CGRect(origin: .zero, size: bounds))
        guard visible.width >= 1, visible.height >= 1, delta.x.isFinite, delta.y.isFinite else { return nil }
        let start = position ?? CGPoint(x: visible.midX, y: visible.midY)
        return CGPoint(x: max(visible.minX, min(visible.maxX - 0.5, start.x + delta.x)),
                       y: max(visible.minY, min(visible.maxY - 0.5, start.y + delta.y)))
    }

    // Keep unsent distance in this pan only. A cancelled or out-of-image
    // gesture cannot leave work for the next contact or grant.
    enum ScrollPhase { case moving, lifted, cancelled }

    func scrollRemainder(at location: CGPoint, distance: CGFloat, phase: ScrollPhase,
                         send: (CGPoint, Int, Bool) -> Bool) -> CGFloat {
        guard phase != .cancelled, let point = normalized(location), distance.isFinite else { return 0 }
        // Commit short swipes on lift instead of queuing a final packet
        // behind several small changes. Long strokes still scroll in flight.
        if phase == .moving && abs(distance) < 120 { return distance }
        let step = Int(max(-480, min(480, distance.rounded())))
        let accepted = step != 0 && send(point, step, phase == .lifted)
        // Limit a lift to one bounded event. Never replay after finger up.
        if phase == .lifted { return 0 }
        return accepted ? distance - CGFloat(step) : distance
    }

    func normalized(_ point: CGPoint) -> CGPoint? {
        guard CGRect(origin: .zero, size: bounds).contains(point), image.contains(point) else { return nil }
        return CGPoint(x: (point.x - image.minX) / image.width, y: (point.y - image.minY) / image.height)
    }
}

// A UI restriction for a single grant. The Mac still validates each packet.
enum InputMode: String, Codable {
    case tap, reading, editing, full

    init(from decoder: Decoder) throws {
        let value = try? decoder.singleValueContainer().decode(String.self)
        self = value.flatMap(Self.init(rawValue:)) ?? .tap
    }

    var scrolls: Bool { self == .reading || self == .full }
    var edits: Bool { self == .editing || self == .full }

    func permits(_ action: RemoteAction, desktopEditing: Bool = false) -> Bool {
        switch action {
        case .key(.cut), .key(.copy), .key(.paste), .key(.redo): self == .full && desktopEditing
        case .click: true
        case .scroll: scrolls
        default: edits
        }
    }
}

enum EditorKey: String, Codable, CaseIterable {
    case selectAll = "Select All", undo = "Undo", enter = "Return", tab = "Tab", escape = "Escape"
    case cut = "Cut", copy = "Copy", paste = "Paste", redo = "Redo"
    case left = "Left", right = "Right", up = "Up", down = "Down"
}

enum ClickMode: String, Codable, CaseIterable {
    case single = "Click", double = "Double-click", secondary = "Right-click"
    var count: Int { self == .double ? 2 : 1 }
}

enum RemoteAction: Codable, Equatable {
    case click(CGPoint), modifiedClick(CGPoint, ClickMode), begin(CGPoint), move(CGPoint), drop(CGPoint), end
    case scroll(CGPoint, Int), text(String), delete, key(EditorKey)

    var point: CGPoint? {
        switch self {
        case .click(let p), .modifiedClick(let p, _), .begin(let p), .move(let p), .drop(let p), .scroll(let p, _): return p
        default: return nil
        }
    }

    var clickMode: ClickMode? {
        switch self {
        case .click: return .single
        case .modifiedClick(_, let mode): return mode
        default: return nil
        }
    }

    var usesKeyboard: Bool {
        switch self {
        case .text, .key, .delete: true
        default: false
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
        case .modifiedClick(_, let mode): return mode != .single && !dragging
        case .key, .delete, .click, .begin: return !dragging
        }
    }
}

struct ControlPacket: Codable, Equatable {
    let stream: UUID
    let grant: UUID
    let sequence: UInt64
    let sent: Date
    let action: RemoteAction
    var afterSkip: UUID? = nil
}
