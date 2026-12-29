import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreImage

// A local trial never accepts an arbitrary page, address-bar input or
// navigation to another document. The capture source is still one window.
extension DesktopInput {
    final class ReadingTrial {
        private let app: NSRunningApplication
        private let ax: AXUIElement
        private let front: AXUIElement
        private let web: AXUIElement
        private let scrollArea: AXUIElement
        private let window: CGWindowID
        private let bounds: CGRect
        private let page: URL
        let viewport: CGRect
        private let renderer = CIContext()

        private static func articleFrame(_ scroll: AXUIElement, in window: CGRect,
                                         expected: CGRect? = nil) throws -> CGRect {
            var values: CFArray?
            let keys = [kAXPositionAttribute, kAXSizeAttribute] as CFArray
            guard AXUIElementCopyMultipleAttributeValues(scroll, keys, [], &values) == .success,
                  let values = values as? [AnyObject] else { throw FrameError.unavailable }
            return try viewport(from: values, in: window, expected: expected)
        }

        enum FrameError: String, Error {
            case unavailable = "Cannot read the article position and size."
            case nonfinite = "Invalid article coordinates."
            case tooSmall = "Article area too small."
            case outside = "Article extends beyond its window."
            case toolbar = "Article overlaps browser controls."
            case changed = "Page layout changed."
        }

        static func viewport(from values: [AnyObject], in window: CGRect, expected: CGRect?) throws -> CGRect {
            var origin = CGPoint.zero
            var size = CGSize.zero
            guard values.count == 2, values.allSatisfy({ CFGetTypeID($0) == AXValueGetTypeID() }),
                  AXValueGetValue(values[0] as! AXValue, .cgPoint, &origin),
                  AXValueGetValue(values[1] as! AXValue, .cgSize, &size) else { throw FrameError.unavailable }
            let rect = CGRect(origin: origin, size: size)
            guard origin.x.isFinite, origin.y.isFinite, size.width.isFinite, size.height.isFinite
            else { throw FrameError.nonfinite }
            guard size.width >= 300, size.height >= 200 else { throw FrameError.tooSmall }
            guard window.contains(rect) else { throw FrameError.outside }
            guard rect.minY >= window.minY + 40 else { throw FrameError.toolbar }
            let frame = rect.insetBy(dx: 6, dy: 6)
            if let expected, frame != expected { throw FrameError.changed }
            return frame
        }

        static func validFrame(bounds: CGRect, pixels: CGSize, screen: CGRect, content: CGRect,
                               scale: CGFloat, contentScale: CGFloat) -> Bool {
            guard screen == bounds, content.origin == .zero, (1...4).contains(scale),
                  (0...1).contains(contentScale), contentScale > 0 else { return false }
            let ratio = scale * contentScale
            return abs(bounds.width * ratio - pixels.width) <= 1 &&
                abs(bounds.height * ratio - pixels.height) <= 1 &&
                abs(content.width * scale - pixels.width) <= 1 &&
                abs(content.height * scale - pixels.height) <= 1
        }

        // Materialize only the verified page rectangle before encoding. The
        // browser toolbar can contain local paths even on the disposable page.
        func article(_ image: CVPixelBuffer, width: Int, height: Int) -> CVPixelBuffer? {
            let source = CIImage(cvPixelBuffer: image)
            let sx = source.extent.width / bounds.width
            let sy = source.extent.height / bounds.height
            guard abs(sx - sy) < 0.01 else { return nil }
            let rect = CGRect(x: (viewport.minX - bounds.minX) * sx, y: (bounds.maxY - viewport.maxY) * sy,
                              width: viewport.width * sx, height: viewport.height * sy)
            var output: CVPixelBuffer?
            guard CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA,
                [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &output) == kCVReturnSuccess,
                let output else { return nil }
            let content = source.cropped(to: rect)
                .transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
                .transformed(by: CGAffineTransform(scaleX: CGFloat(width) / rect.width, y: CGFloat(height) / rect.height))
            renderer.render(content, to: output)
            return output
        }

        static func accepts(_ url: URL, page: URL, link: Bool = false) -> Bool {
            guard page.isFileURL, page.query == nil, page.fragment == nil,
                  page.lastPathComponent == "trial.html" else { return false }
            let base = page.absoluteString
            if link { return url.absoluteString == base + "#arrival" }
            return [base, base + "#start", base + "#arrival"].contains(url.absoluteString)
        }

        static func ancestor(_ hit: AXUIElement, role: String) -> AXUIElement? {
            var item = hit
            for _ in 0..<12 {
                guard let name = attribute(item, kAXRoleAttribute as CFString) as? String else { return nil }
                if name == role { return item }
                guard name != kAXWindowRole, let parent = attribute(item, kAXParentAttribute as CFString),
                      CFGetTypeID(parent) == AXUIElementGetTypeID() else { return nil }
                item = parent as! AXUIElement
            }
            return nil
        }

        private static func area(_ ax: AXUIElement, bounds: CGRect) -> AXUIElement? {
            var item: AXUIElement?
            guard AXUIElementCopyElementAtPosition(ax, Float(bounds.midX), Float(bounds.midY), &item) == .success,
                  let item else { return nil }
            return ancestor(item, role: "AXWebArea")
        }

        init?(window: CGWindowID, owner: pid_t, bounds: CGRect) {
            guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication,
                  app.processIdentifier == owner, app.bundleIdentifier == "com.apple.Safari",
                  let path = app.bundleURL?.path,
                  path == "/Applications/Safari.app" || path.hasPrefix("/System/") && path.hasSuffix("/Safari.app"),
                  let url = Bundle.main.url(forResource: "trial", withExtension: "html") else { return nil }
            self.app = app
            self.window = window
            self.bounds = bounds
            page = url
            ax = AXUIElementCreateApplication(owner)
            AXUIElementSetMessagingTimeout(ax, 0.1)
            guard let focused = DesktopInput.focused(ax), let area = Self.area(ax, bounds: bounds) else { return nil }
            guard let scroll = Self.ancestor(area, role: kAXScrollAreaRole),
                  let rect = try? Self.articleFrame(scroll, in: bounds) else { return nil }
            scrollArea = scroll
            viewport = rect
            front = focused
            web = area

        }

        // Descend through browser chrome only, never into page contents.
        // A failed traversal cannot be interpreted as a single-tab window.
        private static func oneTab(_ root: AXUIElement, web: AXUIElement, page: URL) -> Bool {
            var verifiedAddress = false
            var areas = 0
            var visited = 0
            var groups = 0
            func visit(_ item: AXUIElement, depth: Int) -> Bool {
                visited += 1
                guard visited <= 200, depth < 14,
                      let role = attribute(item, kAXRoleAttribute as CFString) as? String else { return false }
                if ["AXPopover", kAXSheetRole, "AXMenu"].contains(role) { return false }
                if role == "AXWebArea" {
                    areas += 1
                    return CFEqual(item, web)
                }
                if role == kAXTextFieldRole,
                   attribute(item, kAXIdentifierAttribute as CFString) as? String == DesktopInput.addressID {
                    guard !verifiedAddress, let text = attribute(item, kAXValueAttribute as CFString) as? String,
                          let url = URL(string: text), Self.accepts(url, page: page) else { return false }
                    verifiedAddress = true
                }
                var children: CFTypeRef?
                let result = AXUIElementCopyAttributeValue(item, kAXChildrenAttribute as CFString, &children)
                if result == .attributeUnsupported || result == .noValue {
                    return ![kAXGroupRole, kAXTabGroupRole, kAXWindowRole, kAXToolbarRole].contains(role)
                }
                guard result == .success, let list = children as? [AXUIElement] else { return false }
                if role == kAXTabGroupRole {
                    groups += 1
                    var tabs: CFTypeRef?
                    let status = AXUIElementCopyAttributeValue(item, kAXTabsAttribute as CFString, &tabs)
                    if status == .success {
                        guard (tabs as? [AXUIElement])?.count == 1 else { return false }
                    } else {
                        // Safari hides the tab bar for a lone tab. Its group has
                        // one content container and no tab controls in this mode.
                        guard status == .attributeUnsupported || status == .noValue, list.count == 1,
                              let child = list.first, attribute(child, kAXRoleAttribute as CFString) as? String == kAXGroupRole,
                              let bound = Self.ancestor(web, role: kAXTabGroupRole), CFEqual(bound, item)
                        else { return false }
                    }
                }
                if role == "AXRadioButton" || role == "AXTab" { return false }
                return list.allSatisfy { visit($0, depth: depth + 1) }
            }
            return visit(root, depth: 0) && groups == 1 && areas == 1 && verifiedAddress
        }

        #if DEBUG && LOCAL_CALCULATOR_SETUP
        private(set) var lastIssue: String?
        #endif
        var current: Bool {
            let result = issue
            #if DEBUG && LOCAL_CALCULATOR_SETUP
            lastIssue = result
            #endif
            return result == nil
        }

        // Identity check only. Activation and capture still require the
        // pinned window, and capture requires all live checks below.
        var sameDocument: Bool {
            guard let focused = DesktopInput.focused(ax), CFEqual(focused, front),
                  let parent = attribute(web, kAXWindowAttribute as CFString), CFEqual(parent, front),
                  let url = attribute(web, kAXURLAttribute as CFString) as? URL,
                  Self.accepts(url, page: page) else { return false }
            return Self.oneTab(front, web: web, page: page)
        }

        // Report which prerequisite failed without exposing window titles,
        // addresses or the contents of any other tab.
        var issue: String? {
            // Preserve the first failed observation. Reading the window again
            // for diagnostics can hide a brief loss of focus or geometry.
            func problem(_ detail: String) -> String {
                #if DEBUG && LOCAL_CALCULATOR_SETUP
                return detail
                #else
                return "Check the single foreground trial window."
                #endif
            }
            guard app.isActive, !app.isTerminated else { return problem("Browser inactive.") }
            guard DisplayStream.unlocked, !IsSecureEventInputEnabled() else { return problem("Session unavailable.") }
            guard let windows = attribute(ax, kAXWindowsAttribute as CFString) as? [AXUIElement]
            else { return problem("Browser windows unavailable.") }
            var refusal = ""
            guard let only = singleDocumentWindow(windows, refused: { refusal = $0 }) else { return problem(refusal) }
            guard CFEqual(only, front) else { return problem("Trial window replaced.") }
            guard let focused = DesktopInput.focused(ax) else { return problem("Window focus unavailable.") }
            guard CFEqual(focused, front) else { return problem("Window focus changed.") }
            guard let title = attribute(front, kAXTitleAttribute as CFString) as? String
            else { return problem("Trial title unavailable.") }
            guard title == "Mac Remote · Local reading trial" || title.hasSuffix(" — Mac Remote · Local reading trial")
            else { return problem("Trial title changed.") }
            guard let scroll = Self.ancestor(web, role: kAXScrollAreaRole) else { return "Cannot find article scroll area." }
            guard CFEqual(scroll, scrollArea) else { return "Article scroll area replaced." }
            do { _ = try Self.articleFrame(scroll, in: bounds, expected: viewport) }
            catch { return (error as? FrameError ?? .unavailable).rawValue }
            guard let area = Self.area(ax, bounds: bounds), CFEqual(area, web),
                  let address = attribute(web, kAXURLAttribute as CFString) as? URL,
                  Self.accepts(address, page: page) else { return "Unverified web area." }
            guard let focus = attribute(ax, kAXFocusedUIElementAttribute as CFString),
                  CFGetTypeID(focus) == AXUIElementGetTypeID(), contains(focus as! AXUIElement)
            else { return "Focus the trial page." }
            guard Self.oneTab(front, web: web, page: page) else { return "Cannot establish a single tab." }
            guard let list = CGWindowListCopyWindowInfo(.optionIncludingWindow, window) as? [[String: Any]],
                  list.count == 1, let item = list.first,
                  matchesWindow(item, id: window, owner: app.processIdentifier, bounds: bounds)
            else { return "Window changed." }
            return nil
        }

        #if DEBUG && LOCAL_CALCULATOR_SETUP
        // Setup only. Never foreground a browser just because it is running.
        // Check the trial title before querying the address. The live stream
        // still needs its own foreground, document and geometry checks.
        static func bringTrialForward() -> Bool {
            let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari")
            guard apps.count == 1, let app = apps.first, verifiedWindow(app) != nil else { return false }
            return app.activate(options: [])
        }

        static func verifiedWindow(_ app: NSRunningApplication) -> AXUIElement? {
            guard !app.isHidden, !app.isTerminated,
                  !IsSecureEventInputEnabled(), let path = app.bundleURL?.path,
                  path == "/Applications/Safari.app" || path.hasPrefix("/System/") && path.hasSuffix("/Safari.app"),
                  let page = Bundle.main.url(forResource: "trial", withExtension: "html") else { return nil }
            let ax = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(ax, 0.1)
            guard let windows = attribute(ax, kAXWindowsAttribute as CFString) as? [AXUIElement],
                  let window = singleDocumentWindow(windows),
                  let title = attribute(window, kAXTitleAttribute as CFString) as? String,
                  title == "Mac Remote · Local reading trial" || title.hasSuffix(" — Mac Remote · Local reading trial"),
                  let focus = attribute(ax, kAXFocusedUIElementAttribute as CFString),
                  CFGetTypeID(focus) == AXUIElementGetTypeID(),
                  let web = ancestor(focus as! AXUIElement, role: "AXWebArea"),
                  let parent = attribute(web, kAXWindowAttribute as CFString), CFEqual(parent, window),
                  let url = attribute(web, kAXURLAttribute as CFString) as? URL,
                  accepts(url, page: page), oneTab(window, web: web, page: page) else { return nil }
            return window
        }

        static func preflight() -> String {
            guard let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == "com.apple.Safari",
                  let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                      kCGNullWindowID) as? [[String: Any]] else { return "Safari is not active." }
            let matches = list.filter { item in
                guard item[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier,
                      let data = item[kCGWindowBounds as String] as? [String: Any],
                      let bounds = CGRect(dictionaryRepresentation: data as CFDictionary) else { return false }
                return bounds.width >= 200 && bounds.height >= 120
            }
            guard matches.count == 1, let item = matches.first,
                  let id = item[kCGWindowNumber as String] as? CGWindowID,
                  let data = item[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: data as CFDictionary),
                  let trial = ReadingTrial(window: id, owner: app.processIdentifier, bounds: bounds)
            else { return "Cannot identify a single browser document." }
            if let issue = trial.issue { return issue }
            return "Local reading page verified."
        }
        #endif

        func contains(_ hit: AXUIElement) -> Bool {
            guard let area = Self.ancestor(hit, role: "AXWebArea") else { return false }
            return CFEqual(area, web)
        }

        static func scrollValue(_ value: Double, delta: Int, visibleHeight: CGFloat, pageHeight: CGFloat) -> Double? {
            guard (0...1).contains(value), (1...480).contains(abs(Double(delta))),
                  visibleHeight > 0, pageHeight.isFinite, pageHeight >= visibleHeight else { return nil }
            let distance = max(visibleHeight, pageHeight - visibleHeight)
            return min(1, max(0, value - Double(delta) / distance))
        }

        struct ScrollChange: Equatable {
            let bar: AXUIElement
            let current: Double
            let next: Double

            func apply() -> Bool {
                AXUIElementSetAttributeValue(bar, kAXValueAttribute as CFString, next as NSNumber) == .success
            }
        }

        static func change(web: AXUIElement, area: AXUIElement, window: AXUIElement,
                           height: CGFloat, delta: Int) -> ScrollChange? {
            var size = CGSize.zero
            var writable = DarwinBoolean(false)
            guard let parent = ancestor(web, role: kAXScrollAreaRole), CFEqual(parent, area),
                  let value = attribute(parent, kAXVerticalScrollBarAttribute as CFString),
                  CFGetTypeID(value) == AXUIElementGetTypeID(),
                  let dimensions = attribute(web, kAXSizeAttribute as CFString),
                  CFGetTypeID(dimensions) == AXValueGetTypeID(),
                  AXValueGetValue(dimensions as! AXValue, .cgSize, &size) else { return nil }
            let bar = value as! AXUIElement
            guard attribute(bar, kAXRoleAttribute as CFString) as? String == kAXScrollBarRole,
                  let front = attribute(bar, kAXWindowAttribute as CFString), CFEqual(window, front),
                  let amount = attribute(bar, kAXValueAttribute as CFString) as? Double,
                  let next = scrollValue(amount, delta: delta, visibleHeight: height, pageHeight: size.height),
                  AXUIElementIsAttributeSettable(bar, kAXValueAttribute as CFString, &writable) == .success,
                  writable.boolValue, AXUIElementSetMessagingTimeout(bar, 0.1) == .success else { return nil }
            return ScrollChange(bar: bar, current: amount, next: next)
        }

        func scroll(_ delta: Int, before deadline: ContinuousClock.Instant) -> Bool {
            #if DEBUG && LOCAL_CALCULATOR_SETUP
            lastIssue = "Cannot verify article scrollbar."
            #endif
            guard let change = Self.change(web: web, area: scrollArea, window: front,
                                           height: viewport.height, delta: delta), current else { return false }
            guard ContinuousClock.now < deadline else {
                #if DEBUG && LOCAL_CALCULATOR_SETUP
                lastIssue = "Scroll deadline expired."
                #endif
                return false
            }
            let applied = change.apply()
            #if DEBUG && LOCAL_CALCULATOR_SETUP
            if !applied { lastIssue = "Safari refused the scrollbar change." }
            #endif
            return applied
        }

        func arrivalLink(_ hit: AXUIElement) -> AXUIElement? {
            guard contains(hit), let link = Self.ancestor(hit, role: "AXLink"),
                  let address = attribute(link, kAXURLAttribute as CFString) as? URL,
                  Self.accepts(address, page: page, link: true) else { return nil }
            return link
        }
    }
}
