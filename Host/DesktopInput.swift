import AppKit
import ApplicationServices
import Carbon.HIToolbox

// Resolve the window again before each event. Never post a global keystroke.
// A Calculator grant is restricted to the original window and visible bounds.
final class DesktopInput: InputSink {
    static func permitsWindowChild(role: String?) -> Bool {
        guard let role, !role.isEmpty else { return false }
        return role != kAXSheetRole
    }

    #if DEBUG
    static func singleCalculatorWindow(_ windows: [[String: Any]], owner: pid_t) -> Bool {
        let candidates = windows.filter { item in
            guard item[kCGWindowOwnerPID as String] as? pid_t == owner,
                  let data = item[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: data as CFDictionary),
                  let layer = item[kCGWindowLayer as String] as? Int else { return false }
            return DisplayStream.calculatorCandidate(bundle: "com.apple.calculator", size: rect.size,
                layer: layer, visible: item[kCGWindowIsOnscreen as String] as? Bool == true)
        }
        return candidates.count == 1
    }

    #if LOCAL_CALCULATOR_SETUP
    // Local setup only. A successful request does not establish foreground eligibility.
    static func requestEditorFocus() -> String {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.TextEdit")
        guard apps.count == 1, let app = apps.first, !app.isHidden, !app.isTerminated,
              app.bundleURL?.path == "/System/Applications/TextEdit.app", !IsSecureEventInputEnabled()
        else { return "TextEdit unavailable" }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        guard let windows = attribute(ax, kAXWindowsAttribute as CFString) as? [AXUIElement]
        else { return "Window query failed" }
        if windows.count == 1, let picker = windows.first,
           attribute(picker, kAXIdentifierAttribute as CFString) as? String == "open-panel" {
            return app.activate(options: []) ? "File picker activation requested" : "Activation declined"
        }
        guard let editor = singleDocumentWindow(windows) else { return "Expected one document" }
        guard attribute(editor, kAXSubroleAttribute as CFString) as? String == kAXStandardWindowSubrole,
              let title = attribute(editor, kAXTitleAttribute as CFString) as? String,
              title == "Scratch.rtf" else { return "Expected Scratch.rtf" }
        guard ScratchDocument.location(editor) != nil else { return "Expected a local scratch file" }
        guard let field = attribute(ax, kAXFocusedUIElementAttribute as CFString),
              CFGetTypeID(field) == AXUIElementGetTypeID() else { return "No focused field" }
        let area = field as! AXUIElement
        guard attribute(area, kAXRoleAttribute as CFString) as? String == kAXTextAreaRole,
              let parent = attribute(area, kAXWindowAttribute as CFString), CFEqual(parent, editor),
              attribute(area, kAXNumberOfCharactersAttribute as CFString) as? Int == 0 else { return "Expected blank editor" }
        return app.activate(options: []) ? "Activation requested" : "Activation declined"
    }

    static func requestCalculatorFocus() {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.calculator")
        guard apps.count == 1, let app = apps.first, !app.isHidden, !app.isTerminated,
              app.bundleURL?.path == "/System/Applications/Calculator.app", !IsSecureEventInputEnabled(),
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                       kCGNullWindowID) as? [[String: Any]],
              singleCalculatorWindow(windows, owner: app.processIdentifier) else { return }
        app.activate(options: [])
    }
    #endif
    #endif

    static func singleDocumentWindow(_ windows: [AXUIElement]) -> AXUIElement? {
        var result: AXUIElement?
        for item in windows {
            guard let role = attribute(item, kAXSubroleAttribute as CFString) as? String else { return nil }
            if role == kAXDialogSubrole,
               attribute(item, kAXFocusedAttribute as CFString) as? Bool == false,
               attribute(item, kAXModalAttribute as CFString) as? Bool == false,
               attribute(item, kAXMainAttribute as CFString) as? Bool == false { continue }
            guard role == kAXStandardWindowSubrole, result == nil else { return nil }
            result = item
        }
        guard let result else { return nil }
        var owner: pid_t = 0
        guard AXUIElementGetPid(result, &owner) == .success,
              let visible = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                  kCGNullWindowID) as? [[String: Any]] else { return nil }
        let surfaces = visible.filter { $0[kCGWindowOwnerPID as String] as? pid_t == owner }
        // TextEdit also reports an inactive, nonmodal panel through AX. Only
        // accept the document itself and its small traffic-light overlay on screen.
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard let position = attribute(result, kAXPositionAttribute as CFString),
              let dimensions = attribute(result, kAXSizeAttribute as CFString),
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(dimensions) == AXValueGetTypeID(),
              AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(dimensions as! AXValue, .cgSize, &size) else { return nil }
        let frame = CGRect(origin: origin, size: size)
        var found = false
        for surface in surfaces {
            guard let data = surface[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: data as CFDictionary),
                  surface[kCGWindowLayer as String] as? Int == 0 else { return nil }
            if rect == frame && !found { found = true; continue }
            guard CGRect(origin: origin, size: CGSize(width: 90, height: 40)).contains(rect),
                  rect.width < 80, rect.height < 30 else { return nil }
        }
        guard found else { return nil }
        return result
    }

    // A scratch stream is bound before capture begins, independently of
    // whether the operator subsequently allows any keyboard input.
    final class ScratchDocument {
        private let app: NSRunningApplication
        private let ax: AXUIElement
        private let front: AXUIElement
        private let window: CGWindowID
        private(set) var bounds: CGRect
        let editor: AXUIElement
        private let file: URL

        // TextEdit may silently assign an untitled document a cloud location
        // on the first keystroke. Start with a named, local temporary file.
        static func accepts(_ url: URL) -> Bool {
            url.isFileURL && (url.host ?? "").isEmpty && url.query == nil && url.fragment == nil &&
                url.lastPathComponent == "Scratch.rtf" &&
                url.deletingLastPathComponent().lastPathComponent.hasPrefix("MacRemote-") &&
                url.deletingLastPathComponent().deletingLastPathComponent().path == "/private/tmp"
        }

        static func localScratch(_ url: URL) -> Bool {
            // Foundation abbreviates /private/tmp to /tmp even for ordinary
            // files. Check the physical path and the private parent instead.
            guard accepts(url), let resolved = realpath(url.path, nil) else { return false }
            defer { free(resolved) }
            guard String(cString: resolved) == url.path,
                  let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .volumeIsLocalKey]),
                  values.isRegularFile == true, values.volumeIsLocal == true else { return false }
            for path in [url.path, url.deletingLastPathComponent().path] {
                var info = stat()
                guard lstat(path, &info) == 0, info.st_uid == getuid(), info.st_mode & 0o077 == 0 else { return false }
            }
            return true
        }

        static func location(_ window: AXUIElement) -> URL? {
            guard let value = attribute(window, kAXDocumentAttribute as CFString) as? String,
                  let url = URL(string: value), localScratch(url) else { return nil }
            return url
        }

        init?(window: CGWindowID, owner: pid_t, bounds: CGRect) {
            guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication,
                  app.processIdentifier == owner, app.bundleIdentifier == "com.apple.TextEdit",
                  app.bundleURL?.path == "/System/Applications/TextEdit.app" else { return nil }
            self.app = app
            self.window = window
            self.bounds = bounds
            ax = AXUIElementCreateApplication(owner)
            AXUIElementSetMessagingTimeout(ax, 0.1)
            guard let focused = DesktopInput.focused(ax),
                  let field = attribute(ax, kAXFocusedUIElementAttribute as CFString),
                  CFGetTypeID(field) == AXUIElementGetTypeID() else { return nil }
            guard let url = Self.location(focused) else { return nil }
            file = url
            front = focused
            editor = field as! AXUIElement
            guard current, attribute(editor, kAXNumberOfCharactersAttribute as CFString) as? Int == 0
            else { return nil }
        }

        func reposition(_ destination: CGRect, before deadline: ContinuousClock.Instant) -> Bool {
            var origin = destination.origin
            guard destination.size == bounds.size, current, let value = AXValueCreate(.cgPoint, &origin),
                  ContinuousClock.now < deadline,
                  AXUIElementSetAttributeValue(front, kAXPositionAttribute as CFString, value) == .success else { return false }
            // macOS animates the position change. No frame or subsequent
            // command is accepted while settling. End on any unexpected
            // geometry. Require exact AX and CG agreement before returning.
            let limit = min(deadline, ContinuousClock.now.advanced(by: .milliseconds(300)))
            var prior = bounds
            repeat {
                guard let list = CGWindowListCopyWindowInfo(.optionIncludingWindow, window) as? [[String: Any]],
                      list.count == 1, let item = list.first,
                      let data = item[kCGWindowBounds as String] as? [String: Any],
                      let observed = CGRect(dictionaryRepresentation: data as CFDictionary),
                      matchesWindow(item, id: window, owner: app.processIdentifier, bounds: observed),
                      WindowDrag.approaches(destination, from: prior, observed: observed),
                      app.isActive, !IsSecureEventInputEnabled(), DisplayStream.unlocked else { return false }
                if observed == destination {
                    bounds = destination
                    return current && ContinuousClock.now < deadline
                }
                prior = observed
                Thread.sleep(forTimeInterval: 0.004)
            } while ContinuousClock.now < limit
            return false
        }

        var current: Bool {
            var origin = CGPoint.zero
            var size = CGSize.zero
            guard app.isActive, !app.isTerminated, DisplayStream.unlocked, !IsSecureEventInputEnabled(),
                  let windows = attribute(ax, kAXWindowsAttribute as CFString) as? [AXUIElement],
                  let only = singleDocumentWindow(windows), CFEqual(only, front),
                  let focused = DesktopInput.focused(ax), CFEqual(focused, front),
                  let active = attribute(ax, kAXFocusedUIElementAttribute as CFString), CFEqual(active, editor),
                  attribute(editor, kAXRoleAttribute as CFString) as? String == kAXTextAreaRole,
                  let parent = attribute(editor, kAXWindowAttribute as CFString), CFEqual(parent, front),
                  attribute(front, kAXSubroleAttribute as CFString) as? String == kAXStandardWindowSubrole,
                  let children = attribute(front, kAXChildrenAttribute as CFString) as? [AXUIElement],
                  children.allSatisfy({ permitsWindowChild(role: attribute($0, kAXRoleAttribute as CFString) as? String) }),
                  Self.location(front) == file,
                  let position = attribute(front, kAXPositionAttribute as CFString),
                  let dimensions = attribute(front, kAXSizeAttribute as CFString),
                  CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(dimensions) == AXValueGetTypeID(),
                  AXValueGetValue(position as! AXValue, .cgPoint, &origin),
                  AXValueGetValue(dimensions as! AXValue, .cgSize, &size),
                  CGRect(origin: origin, size: size) == bounds,
                  let list = CGWindowListCopyWindowInfo(.optionIncludingWindow, window) as? [[String: Any]],
                  list.count == 1, let item = list.first else { return false }
            return matchesWindow(item, id: window, owner: app.processIdentifier, bounds: bounds)
        }
    }

    private let trial: ReadingTrial?
    private let document: ScratchDocument?
    private let window: CGWindowID?
    private let originalBounds: CGRect
    private var bounds: CGRect { document?.bounds ?? originalBounds }
    private var titleDrag: WindowDrag?
    private var usedTitleDrag = false
    private let drag = DragRelease()
    private var dragging = false
    private let marker = Int64.random(in: 1...Int64.max)
    private var monitor: Any?
    private var local: Any?
    private var interrupted = false
    private let app: NSRunningApplication
    private let ax: AXUIElement
    private let front: AXUIElement

    static func attribute(_ item: AXUIElement, _ key: CFString) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(item, key, &result) == .success else { return nil }
        return result
    }

    static func focused(_ ax: AXUIElement) -> AXUIElement? {
        guard let value = attribute(ax, kAXFocusedWindowAttribute as CFString),
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    // A display is the coordinate space, never authority over whichever
    // app happens to become active next. Keep the original native window.
    struct Foreground: Equatable {
        let name: String
        let owner: pid_t
        let window: CGWindowID
        let frame: CGRect
        let element: AXUIElement

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.name == rhs.name && lhs.owner == rhs.owner && lhs.window == rhs.window &&
                lhs.frame == rhs.frame && CFEqual(lhs.element, rhs.element)
        }

        static func current(on display: CGRect) -> Self? {
            guard AXIsProcessTrusted(), DisplayStream.unlocked, !IsSecureEventInputEnabled(),
                  display == CGDisplayBounds(CGMainDisplayID()),
                  let app = NSWorkspace.shared.frontmostApplication, app.activationPolicy == .regular,
                  app.processIdentifier != getpid(), let name = app.localizedName, !name.isEmpty,
                  let bundle = app.bundleIdentifier,
                  !["com.apple.systempreferences", "com.apple.Passwords", "com.apple.keychainaccess"].contains(bundle)
            else { return nil }
            #if DEBUG && LOCAL_CALCULATOR_SETUP
            guard ["com.apple.calculator", "com.apple.TextEdit", "com.apple.Safari"].contains(bundle) else { return nil }
            #endif
            let ax = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(ax, 0.1)
            var origin = CGPoint.zero, size = CGSize.zero
            guard let front = focused(ax),
                  attribute(front, kAXSubroleAttribute as CFString) as? String == kAXStandardWindowSubrole,
                  let position = attribute(front, kAXPositionAttribute as CFString),
                  let dimensions = attribute(front, kAXSizeAttribute as CFString),
                  CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(dimensions) == AXValueGetTypeID(),
                  AXValueGetValue(position as! AXValue, .cgPoint, &origin),
                  AXValueGetValue(dimensions as! AXValue, .cgSize, &size),
                  let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                         kCGNullWindowID) as? [[String: Any]] else { return nil }
            let frame = CGRect(origin: origin, size: size)
            guard display.contains(frame), !frame.isEmpty, app.isActive else { return nil }
            let candidates = list.compactMap { item -> CGWindowID? in
                guard let id = item[kCGWindowNumber as String] as? CGWindowID,
                      matchesWindow(item, id: id, owner: app.processIdentifier, bounds: frame) else { return nil }
                return id
            }
            guard candidates.count == 1 else { return nil }
            return Self(name: name, owner: app.processIdentifier, window: candidates[0], frame: frame, element: front)
        }
    }

    private let foreground: Foreground?

    init?(window: CGWindowID?, owner: pid_t?, bounds: CGRect, document: ScratchDocument?, trial: ReadingTrial?,
          foreground: Foreground? = nil) {
        guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication,
              app.activationPolicy == .regular, app.processIdentifier != getpid(),
              let bundle = app.bundleIdentifier,
              !["com.apple.systempreferences", "com.apple.Passwords", "com.apple.keychainaccess"].contains(bundle),
              (window == nil) == (foreground != nil),
              window == nil || (owner == app.processIdentifier &&
                (document?.current ?? trial?.current ?? (bundle.lowercased() == "com.apple.calculator"))) else { return nil }
        self.foreground = foreground
        #if DEBUG && LOCAL_CALCULATOR_SETUP
        if let focus = foreground {
            switch bundle {
            case "com.apple.TextEdit":
                guard let scratch = ScratchDocument(window: focus.window, owner: focus.owner, bounds: focus.frame)
                else { return nil }
                self.document = scratch
                self.trial = nil
            case "com.apple.Safari":
                guard let article = ReadingTrial(window: focus.window, owner: focus.owner, bounds: focus.frame),
                      article.current else { return nil }
                self.trial = article
                self.document = nil
            case "com.apple.calculator":
                guard app.bundleURL?.path == "/System/Applications/Calculator.app",
                      let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                           kCGNullWindowID) as? [[String: Any]],
                      Self.singleCalculatorWindow(list, owner: focus.owner) else { return nil }
                self.document = nil
                self.trial = nil
            default: return nil
            }
        } else {
            self.trial = trial
            self.document = document
        }
        #else
        self.trial = trial
        self.document = document
        #endif
        self.window = window
        self.originalBounds = bounds
        self.app = app
        ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 0.1)
        guard let focused = Self.focused(ax) else { return nil }
        if let foreground {
            guard foreground.owner == app.processIdentifier, CFEqual(foreground.element, focused),
                  Foreground.current(on: bounds) == foreground else { return nil }
        }
        front = focused
        let events: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown,
            .mouseMoved, .leftMouseDragged, .rightMouseDragged, .flagsChanged, .keyDown, .scrollWheel]
        let observe: (NSEvent) -> Void = { [weak self] event in
            guard let self, event.cgEvent?.getIntegerValueField(.eventSourceUserData) != self.marker else { return }
            self.interrupted = true
            self.releaseDrag()
        }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: events, handler: observe)
        local = NSEvent.addLocalMonitorForEvents(matching: events) { event in observe(event); return event }
    }

    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let local { NSEvent.removeMonitor(local) }
        releaseDrag()
    }

    // Confirm the captured window still belongs to the foreground app at
    // grant time, even before the first pointer hit test.
    static func matchesWindow(_ item: [String: Any], id: CGWindowID, owner: pid_t, bounds: CGRect) -> Bool {
        guard let data = item[kCGWindowBounds as String] as? [String: Any],
              let rect = CGRect(dictionaryRepresentation: data as CFDictionary) else { return false }
        return item[kCGWindowNumber as String] as? CGWindowID == id
            && item[kCGWindowOwnerPID as String] as? pid_t == owner
            && item[kCGWindowIsOnscreen as String] as? Bool == true
            && item[kCGWindowLayer as String] as? Int == 0 && rect == bounds
    }

    var available: Bool {
        guard trial?.current != false, document?.current != false, !interrupted, !drag.timedOut, monitor != nil, local != nil, AXIsProcessTrusted(),
              DisplayStream.unlocked, !IsSecureEventInputEnabled(), app.isActive,
              CGEventSource.flagsState(.hidSystemState)
                .intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift]).isEmpty,
              window != nil || Foreground.current(on: originalBounds) == foreground,
              let current = Self.focused(ax), CFEqual(current, front),
              Self.attribute(front, kAXSubroleAttribute as CFString) as? String == kAXStandardWindowSubrole,
              let children = Self.attribute(front, kAXChildrenAttribute as CFString) as? [AXUIElement],
              children.allSatisfy({ Self.permitsWindowChild(role: Self.attribute($0, kAXRoleAttribute as CFString) as? String) })
        else { return false }
        if let window {
            guard let windows = CGWindowListCopyWindowInfo(.optionIncludingWindow, window) as? [[String: Any]],
                  windows.count == 1, let item = windows.first,
                  Self.matchesWindow(item, id: window, owner: app.processIdentifier, bounds: bounds)
            else { return false }
        }
        return true
    }

    private func safeElement(_ element: AXUIElement) -> Bool {
        guard let role = Self.attribute(element, kAXRoleAttribute as CFString) as? String else { return false }
        var subrole: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole)
        if result == .success {
            guard let name = subrole as? String else { return false }
            return name != kAXSecureTextFieldSubrole
        }
        // Ordinary buttons and TextEdit's multiline document view can have no
        // subrole. A query failure or an unidentified text field is unsafe.
        guard result == .attributeUnsupported || result == .noValue else { return false }
        if role == kAXTextAreaRole { return app.bundleIdentifier == "com.apple.TextEdit" }
        return role != kAXTextFieldRole && role != kAXComboBoxRole
    }

    // Quartz uses a top-left origin. AppKit measures from the bottom of the primary display.
    static func appKitPoint(_ point: CGPoint, primaryHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryHeight - point.y)
    }

    static func acceptsHit(_ item: [String: Any], number: Int, point: CGPoint, owner: pid_t,
                           window: CGWindowID?, bounds: CGRect) -> Bool {
        guard number > 0, let id = CGWindowID(exactly: number), bounds.contains(point),
              let data = item[kCGWindowBounds as String] as? [String: Any],
              let rect = CGRect(dictionaryRepresentation: data as CFDictionary), rect.contains(point),
              (item[kCGWindowAlpha as String] as? Double ?? 0) > 0,
              matchesWindow(item, id: id, owner: owner, bounds: rect) else { return false }
        return window == nil || (id == window && rect == bounds)
    }

    private func target(at point: CGPoint?, field: CFTypeRef? = nil) -> AXUIElement? {
        let pid = app.processIdentifier
        if let point {
            guard bounds.contains(point) else { return nil }
            // Window-list rectangles include noninteractive overlays. Ask AppKit which
            // window would actually receive mouseDown, excluding no windows.
            let location = Self.appKitPoint(point, primaryHeight: CGDisplayBounds(CGMainDisplayID()).height)
            let number = NSWindow.windowNumber(at: location, belowWindowWithWindowNumber: 0)
            guard number > 0, let id = CGWindowID(exactly: number), foreground == nil || foreground?.window == id,
                  let list = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]],
                  list.count == 1, let item = list.first,
                  Self.acceptsHit(item, number: number, point: point, owner: pid, window: window, bounds: bounds)
            else { return nil }
            var hit: AXUIElement?
            var global: AXUIElement?
            var hitOwner: pid_t = 0
            let x = Float(point.x), y = Float(point.y)
            guard AXUIElementCopyElementAtPosition(ax, x, y, &hit) == .success, let hit,
                  ((document != nil && CFEqual(hit, front)) ||
                    Self.attribute(hit, kAXWindowAttribute as CFString).map { CFEqual($0, front) } == true),
                  safeElement(hit),
                  AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), x, y, &global) == .success,
                  let global, AXUIElementGetPid(global, &hitOwner) == .success, hitOwner == pid,
                  CFEqual(global, hit) else { return nil }
            return hit
        }
        guard let field, document.map({ CFEqual($0.editor, field) }) ?? (window == nil),
              CFGetTypeID(field) == AXUIElementGetTypeID() else { return nil }
        let element = field as! AXUIElement
        var editable = DarwinBoolean(false)
        guard let role = Self.attribute(element, kAXRoleAttribute as CFString) as? String,
              [kAXTextAreaRole, kAXTextFieldRole].contains(role),
              safeElement(element),
              let parent = Self.attribute(element, kAXWindowAttribute as CFString), CFEqual(parent, front),
              AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &editable) == .success,
              editable.boolValue, let value = Self.attribute(front, kAXPositionAttribute as CFString),
              CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero
        guard AXValueGetValue(value as! AXValue, .cgPoint, &origin), bounds.contains(origin) else { return nil }
        return element
    }

    private func post(_ event: CGEvent, to pid: pid_t) {
        event.flags = []
        event.setIntegerValueField(.eventSourceUserData, value: marker)
        event.postToPid(pid)
    }

    #if DEBUG && LOCAL_CALCULATOR_SETUP
    private(set) var releasedMouseOnStop = false
    #endif

    static func inScratchBody(_ unit: CGPoint) -> Bool {
        (0.25...0.75).contains(unit.x) && (0.4...0.6).contains(unit.y)
    }

    static func pointerEvents(at point: CGPoint, dragging: Bool) -> (CGEvent, CGEvent)? {
        let type: CGEventType = dragging ? .leftMouseDragged : .leftMouseDown
        guard let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point,
                                  mouseButton: .left),
              let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: point,
                               mouseButton: .left) else { return nil }
        event.setIntegerValueField(.mouseEventClickState, value: 1)
        up.setIntegerValueField(.mouseEventClickState, value: 1)
        return (event, up)
    }

    func releaseDrag() {
        titleDrag = nil
        dragging = false
        #if DEBUG && LOCAL_CALCULATOR_SETUP
        releasedMouseOnStop = drag.finish()
        #else
        drag.finish()
        #endif
    }

    func perform(_ action: RemoteAction, before deadline: ContinuousClock.Instant) -> Bool {
        guard action.valid(dragging: dragging) else { return false }
        #if DEBUG && LOCAL_CALCULATOR_SETUP
        if foreground != nil && app.bundleIdentifier == "com.apple.calculator" {
            guard case .click = action else { return false }
        }
        #endif
        if let document, let unit = action.point {
            guard foreground == nil, let screen = NSScreen.screens.first, available else { return false }
            let visible = screen.visibleFrame
            let workArea = CGRect(x: visible.minX, y: screen.frame.maxY - visible.maxY,
                                  width: visible.width, height: visible.height)
            switch action {
            #if DEBUG && LOCAL_CALCULATOR_SETUP
            // Exercise the native mouse release path only in the empty,
            // central part of the verified scratch editor.
            case .begin where Self.inScratchBody(unit), .move where titleDrag == nil, .drop where titleDrag == nil:
                guard Self.inScratchBody(unit),
                      Self.attribute(document.editor, kAXNumberOfCharactersAttribute as CFString) as? Int == 0
                else { return false }
            #endif
            case .begin:
                guard !usedTitleDrag, let move = WindowDrag(frame: bounds, unit: unit, workArea: workArea),
                      let hit = target(at: move.anchor), CFEqual(hit, front),
                      available, ContinuousClock.now < deadline else { return false }
                usedTitleDrag = true
                titleDrag = move
                dragging = true
                return true
            case .move, .drop:
                guard let move = titleDrag, let next = move.destination(unit, workArea: workArea),
                      available, ContinuousClock.now < deadline else { return false }
                guard case .drop = action else { return true }
                defer { releaseDrag() }
                guard let hit = target(at: move.anchor), CFEqual(hit, front), available else { return false }
                return next == bounds || document.reposition(next, before: deadline)
            default: return false
            }
        }
        if trial != nil {
            switch action {
            case .click, .scroll: break
            default: return false
            }
        }
        if case .end = action { releaseDrag(); return true }
        let pid = app.processIdentifier
        if let unit = action.point {
            let area = foreground == nil ? (trial?.viewport ?? bounds) : originalBounds
            let point = CGPoint(x: area.minX + unit.x * area.width, y: area.minY + unit.y * area.height)
            guard let hit = target(at: point), available, ContinuousClock.now < deadline else { return false }
            if let document, !CFEqual(hit, document.editor) { return false }
            if let trial {
                guard trial.contains(hit) else { return false }
                if case .scroll(_, let delta) = action {
                    return trial.scroll(delta, before: deadline)
                }
                if case .click = action {
                    guard let link = trial.arrivalLink(hit),
                          AXUIElementSetMessagingTimeout(link, 0.1) == .success,
                          available, ContinuousClock.now < deadline else { return false }
                    return AXUIElementPerformAction(link, kAXPressAction as CFString) == .success
                }
            }
            // A posted event has no delivery result. For a captured window's native
            // buttons press the exact hit once, without replaying on failure.
            if case .click = action, window != nil || app.bundleIdentifier == "com.apple.calculator" {
                guard Self.attribute(hit, kAXRoleAttribute as CFString) as? String == kAXButtonRole,
                      AXUIElementSetMessagingTimeout(hit, 0.1) == .success,
                      available, ContinuousClock.now < deadline else { return false }
                return AXUIElementPerformAction(hit, kAXPressAction as CFString) == .success
            }
            switch action {
            case .click, .begin, .move, .drop:
                guard let (event, up) = Self.pointerEvents(at: point, dragging: dragging) else { return false }
                up.flags = []
                up.setIntegerValueField(.eventSourceUserData, value: marker)
                guard drag.post(action, event: { post(event, to: pid) },
                                release: { up.postToPid(pid) }) else { return false }
                dragging = !action.finishesDrag
                if case .click = action { releaseDrag() }
            case .scroll(_, let dy):
                guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
                    wheelCount: 1, wheel1: Int32(dy), wheel2: 0, wheel3: 0) else { return false }
                event.location = point
                post(event, to: pid)
            default: return false
            }
            return true
        }
        let key = CGKeyCode(action == .delete ? kVK_Delete : kVK_ANSI_A)
        guard let initial = Self.attribute(ax, kAXFocusedUIElementAttribute as CFString),
              target(at: nil, field: initial) != nil,
              let down = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: false) else { return false }
        if case .text(let text) = action {
            let units = Array(text.utf16)
            down.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            up.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
        }
        guard available, let focused = Self.attribute(ax, kAXFocusedUIElementAttribute as CFString),
              CFEqual(initial, focused), !IsSecureEventInputEnabled(), app.isActive,
              ContinuousClock.now < deadline else { return false }
        post(down, to: pid)
        post(up, to: pid)
        return true
    }
}

// A window-only stream moves with its window. Measure the displacement
// against the frame at touch-down so successive moves do not accumulate.
struct WindowDrag {
    let frame: CGRect
    let anchor: CGPoint
    private let area: CGRect

    init?(frame: CGRect, unit: CGPoint, workArea: CGRect) {
        guard workArea.contains(frame), frame.width >= 400, frame.height >= 200,
              (0.58...0.70).contains(unit.x), (5...24).contains(unit.y * frame.height) else { return nil }
        self.frame = frame
        area = workArea
        anchor = CGPoint(x: frame.minX + unit.x * frame.width, y: frame.minY + unit.y * frame.height)
    }

    static func approaches(_ destination: CGRect, from prior: CGRect, observed: CGRect) -> Bool {
        guard prior.size == observed.size, destination.size == prior.size else { return false }
        let x = min(prior.minX, destination.minX)...max(prior.minX, destination.minX)
        let y = min(prior.minY, destination.minY)...max(prior.minY, destination.minY)
        return x.contains(observed.minX) && y.contains(observed.minY)
    }

    func destination(_ unit: CGPoint, workArea: CGRect) -> CGRect? {
        guard area == workArea, RemoteAction.move(unit).valid(dragging: true) else { return nil }
        let dx = (frame.minX + unit.x * frame.width - anchor.x).rounded()
        let dy = (frame.minY + unit.y * frame.height - anchor.y).rounded()
        let result = frame.offsetBy(dx: dx, dy: dy)
        guard abs(dx) <= 240, abs(dy) <= 160, area.contains(result) else { return nil }
        return result
    }
}
