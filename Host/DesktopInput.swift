import AppKit
import ApplicationServices
import Carbon.HIToolbox

// Process-local identities only. Preserve order and reject duplicate entries.
struct WindowInventory: Equatable {
    let windows: [AXUIElement]

    init?(_ windows: [AXUIElement]?, pinned: AXUIElement) {
        guard let windows, windows.contains(where: { CFEqual($0, pinned) }),
              windows.indices.allSatisfy({ i in !windows[..<i].contains { CFEqual($0, windows[i]) } })
        else { return nil }
        self.windows = windows
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.windows.elementsEqual(rhs.windows, by: { CFEqual($0, $1) })
    }

    func allowsRecheck(after failure: WindowMiss?, observed: Self?) -> Bool {
        failure == .siblingInvalid && windows.count > 1 && observed == self
    }
}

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
        // Setup can start on a different Space. Capture and input still
        // require the actual onscreen checks in singleDocumentWindow.
        // AXWindows can be empty on a different desktop. For this local
        // setup button only, require the focused, named blank editor below.
        // This neither selects a switch destination nor grants access.
        guard let editor = windows.isEmpty ? focused(ax) : activationWindow(ax, listed: windows),
              attribute(editor, kAXMinimizedAttribute as CFString) as? Bool == false
        else { return "Expected one document" }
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

    static func requestCalculatorFocus() -> String {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.calculator")
        guard apps.count == 1, let app = apps.first, !app.isHidden, !app.isTerminated,
              app.bundleURL?.path == "/System/Applications/Calculator.app", !IsSecureEventInputEnabled()
        else { return "Calculator unavailable" }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        guard let windows = attribute(ax, kAXWindowsAttribute as CFString) as? [AXUIElement]
        else { return "Calculator window query failed" }
        guard let main = activationWindow(ax, listed: windows) else { return "Expected one Calculator window" }
        guard attribute(main, kAXIdentifierAttribute as CFString) as? String == "main",
              attribute(main, kAXMinimizedAttribute as CFString) as? Bool == false
        else { return "Expected the unminimized Calculator main window" }
        return app.activate(options: []) ? "Calculator activation requested" : "Calculator activation declined"
    }
    #endif
    #endif

    typealias WindowRead = (AXUIElement, CFString) -> (AXError, CFTypeRef?)

    private static func windowAttribute(_ item: AXUIElement, _ key: CFString) -> (AXError, CFTypeRef?) {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(item, key, &value)
        return (status, value)
    }

    // Classify the original failed read. Never query a possibly changed window for diagnostics.
    private static func roleMiss(_ status: AXError, pinned: Bool) -> WindowMiss {
        switch status {
        case .cannotComplete: return pinned ? .pinnedCannotComplete : .siblingCannotComplete
        case .invalidUIElement: return pinned ? .pinnedInvalid : .siblingInvalid
        case .noValue, .attributeUnsupported: return pinned ? .pinnedMissing : .siblingMissing
        case .success: return pinned ? .pinnedType : .siblingType
        default: return pinned ? .pinnedError : .siblingError
        }
    }

    static func standardRole(_ item: AXUIElement, read: WindowRead = windowAttribute,
                             miss: (WindowMiss) -> Void) -> Bool {
        let (status, value) = read(item, kAXSubroleAttribute as CFString)
        guard status == .success, let role = value as? String else {
            miss(roleMiss(status, pinned: true))
            return false
        }
        guard role == kAXStandardWindowSubrole else { miss(.pinnedUnexpectedRole); return false }
        return true
    }

    static func soleStandardWindow(_ windows: [AXUIElement]?, matching expected: AXUIElement? = nil,
                                   read: WindowRead = windowAttribute,
                                   miss: (WindowMiss) -> Void = { _ in }) -> AXUIElement? {
        func refused(_ reason: WindowMiss) -> AXUIElement? { miss(reason); return nil }
        guard let windows else { return refused(.windowList) }
        var result: AXUIElement?
        for item in windows {
            var pinned: Bool { expected.map { CFEqual(item, $0) } ?? false }
            let (status, value) = read(item, kAXSubroleAttribute as CFString)
            guard status == .success, let role = value as? String else {
                return refused(roleMiss(status, pinned: pinned))
            }
            if role == kAXDialogSubrole {
                func inactive(_ key: String, _ here: WindowMiss, _ other: WindowMiss) -> Bool {
                    let (status, value) = read(item, key as CFString)
                    guard status == .success, let flag = value as? Bool else {
                        if status == .invalidUIElement && !pinned {
                            switch key {
                            case kAXFocusedAttribute: miss(.siblingInvalidFocus)
                            case kAXModalAttribute: miss(.siblingInvalidModal)
                            case kAXMainAttribute: miss(.siblingInvalidMain)
                            default: miss(.siblingError)
                            }
                        } else { miss(roleMiss(status, pinned: pinned)) }
                        return false
                    }
                    if flag { miss(pinned ? here : other) }
                    return !flag
                }
                guard inactive(kAXFocusedAttribute, .pinnedFocused, .siblingFocused),
                      inactive(kAXModalAttribute, .pinnedModal, .siblingModal),
                      inactive(kAXMainAttribute, .pinnedMain, .siblingMain) else { return nil }
                continue
            }
            guard role == kAXStandardWindowSubrole else {
                return refused(pinned ? .pinnedUnexpectedRole : .siblingUnexpectedRole)
            }
            guard result == nil else { return refused(.multipleDocuments) }
            result = item
        }
        guard let result else { return refused(.noDocument) }
        if let expected, !sameField(expected, result) { return refused(.differentDocument) }
        return result
    }

    private static func windowFrame(_ element: AXUIElement) -> CGRect? {
        var origin = CGPoint.zero, size = CGSize.zero
        guard let position = attribute(element, kAXPositionAttribute as CFString),
              let dimensions = attribute(element, kAXSizeAttribute as CFString),
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(dimensions) == AXValueGetTypeID(),
              AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(dimensions as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    // AXWindows can omit windows on other Spaces. Only for activation,
    // reconcile the retained AX focus with the entire public CG window list.
    // Never use this instead of rechecking actual onscreen focus for capture.
    private static func activationWindow(_ ax: AXUIElement, listed: [AXUIElement],
                                         pinned: Foreground? = nil, requireOffscreen: Bool = false) -> AXUIElement? {
        guard let focus = focused(ax) else { return nil }
        let candidates = listed.contains { CFEqual($0, focus) } ? listed : listed + [focus]
        guard let only = soleStandardWindow(candidates), CFEqual(only, focus) else { return nil }
        let listedHere = !requireOffscreen && listed.contains(where: { CFEqual($0, focus) })
        // The setup UI may have no pinned target yet. An approved
        // destination must still match the complete window inventory.
        if listedHere && pinned == nil { return focus }
        var owner: pid_t = 0
        guard AXUIElementGetPid(focus, &owner) == .success, let bounds = windowFrame(focus),
              let all = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements],
                                                   kCGNullWindowID) as? [[String: Any]] else { return nil }
        guard pinned == nil || (pinned?.owner == owner && pinned?.frame == bounds),
              uniqueOffscreenWindow(all, owner: owner, id: pinned?.window, bounds: bounds,
                                    accessories: pinned?.accessories ?? [], allowVisibleDocument: listedHere) else { return nil }
        return focus
    }

    static func uniqueOffscreenWindow(_ all: [[String: Any]], owner: pid_t, id: CGWindowID?,
                                      bounds: CGRect, accessories: [Accessory] = [], allowVisibleDocument: Bool = false) -> Bool {
        var pending = accessories
        var found = false
        for entry in all where entry[kCGWindowOwnerPID as String] as? pid_t == owner {
            guard let layer = entry[kCGWindowLayer as String] as? Int else { return false }
            if layer != 0 { continue }
            guard let data = entry[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: data as CFDictionary) else { return false }
            // Exclude the menu strip and traffic-light widgets.
            if frame.height <= 30 { continue }
            let visible = entry[kCGWindowIsOnscreen as String] as? Bool == true
            guard let number = entry[kCGWindowNumber as String] as? CGWindowID else { return false }
            if let index = pending.firstIndex(of: Accessory(id: number, frame: frame)) {
                guard !visible else { return false }
                pending.remove(at: index)
                continue
            }
            guard !found, !visible || allowVisibleDocument, bounds == frame, id == nil || id == number else { return false }
            found = true
        }
        return found && pending.isEmpty
    }

    static func singleDocumentWindow(_ windows: [AXUIElement],
                                     refused: (String) -> Void = { _ in }) -> AXUIElement? {
        guard let result = soleStandardWindow(windows) else { refused("Expected one standard window."); return nil }
        var owner: pid_t = 0
        guard AXUIElementGetPid(result, &owner) == .success,
              let visible = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                  kCGNullWindowID) as? [[String: Any]] else { refused("Window list unavailable."); return nil }
        let surfaces = visible.filter { $0[kCGWindowOwnerPID as String] as? pid_t == owner }
        guard let frame = windowFrame(result) else { refused("Window frame unavailable."); return nil }
        if let issue = surfaceIssue(surfaces, frame: frame) { refused(issue); return nil }
        return result
    }

    static func surfaceIssue(_ surfaces: [[String: Any]], frame: CGRect) -> String? {
        // TextEdit also reports an inactive, nonmodal panel through AX. Only
        // accept the document itself and its small traffic-light overlay on screen.
        var found = false
        for surface in surfaces {
            guard let data = surface[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: data as CFDictionary) else { return "Missing surface bounds." }
            guard surface[kCGWindowLayer as String] as? Int == 0 else { return "Unexpected window layer." }
            if rect == frame && !found { found = true; continue }
            guard CGRect(origin: frame.origin, size: CGSize(width: 90, height: 40)).contains(rect),
                  rect.width < 80, rect.height < 30 else { return "Unexpected window surface." }
        }
        return found ? nil : "No matching window frame."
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

        func reposition(_ destination: CGRect, before deadline: ContinuousClock.Instant) -> InputFailure? {
            guard current else { return .editorChanged }
            if let failure = DesktopInput.reposition(front, window: window, app: app, from: bounds,
                                                     to: destination, before: deadline) { return failure }
            bounds = destination
            guard current else { return .editorChanged }
            return ContinuousClock.now < deadline ? nil : .deadline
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

    private static func reposition(_ front: AXUIElement, window: CGWindowID, app: NSRunningApplication,
                                   from bounds: CGRect, to destination: CGRect,
                                   before deadline: ContinuousClock.Instant) -> InputFailure? {
        var origin = destination.origin, size = destination.size
        let resizing = size != bounds.size
        let key = (resizing ? kAXSizeAttribute : kAXPositionAttribute) as CFString
        var writable = DarwinBoolean(false)
        guard !resizing || WindowDrag.validResize(from: bounds, to: destination),
              AXUIElementIsAttributeSettable(front, key, &writable) == .success, writable.boolValue,
              let value = resizing ? AXValueCreate(.cgSize, &size) : AXValueCreate(.cgPoint, &origin)
        else { return .unsupported }
        guard windowFrame(front) == bounds else { return .windowGeometry }
        guard app.isActive else { return .inactiveApp }
        guard DisplayStream.unlocked else { return .locked }
        guard !IsSecureEventInputEnabled() else { return .secureInput }
        // macOS animates the position change. No frame or subsequent
        // command is accepted while settling. End on any unexpected
        // geometry. Require exact AX and CG agreement before returning.
        var prior = bounds
        return WindowDrag.commit(before: deadline, write: {
            AXUIElementSetAttributeValue(front, key, value) == .success
        }) {
            guard let list = CGWindowListCopyWindowInfo(.optionIncludingWindow, window) as? [[String: Any]],
                  list.count == 1, let item = list.first,
                  let data = item[kCGWindowBounds as String] as? [String: Any],
                  let observed = CGRect(dictionaryRepresentation: data as CFDictionary),
                  matchesWindow(item, id: window, owner: app.processIdentifier, bounds: observed),
                  WindowDrag.approaches(destination, from: prior, observed: observed)
            else { return .failed(.windowGeometry) }
            guard app.isActive else { return .failed(.inactiveApp) }
            guard !IsSecureEventInputEnabled() else { return .failed(.secureInput) }
            guard DisplayStream.unlocked else { return .failed(.locked) }
            if observed == destination {
                return windowFrame(front) == destination ? .confirmed : .failed(.windowGeometry)
            }
            prior = observed
            return .pending
        }
    }

    private(set) var movedWindow: Foreground?
    private let trial: ReadingTrial?
    func validates(_ article: ReadingTrial) -> Bool { trial === article }
    var boundDisplayFocus: Foreground? { window == nil ? foreground : nil }
    #if DEBUG && LOCAL_CALCULATOR_SETUP
    var trialIssue: String? { trial?.lastIssue ?? failure?.rawValue }
    #endif
    private let document: ScratchDocument?
    var boundScratch: ScratchDocument? { document }
    private let window: CGWindowID?
    private let originalBounds: CGRect
    private var bounds: CGRect { document?.bounds ?? originalBounds }
    private var windowDrag: WindowDrag?
    private var textDrag: (field: AXUIElement, anchor: TextBoundary)?
    private var committedWindowChange = false
    var entireDesktop = false
    var fieldSkip = false
    private let drag = DragRelease()
    private var dragging = false
    private let marker = Int64.random(in: 1...Int64.max)
    private var monitor: Any?
    private var local: Any?
    private(set) var interrupted = false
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
    struct Accessory: Equatable {
        let id: CGWindowID
        let frame: CGRect
    }

    struct Foreground: Equatable {
        let name: String
        let owner: pid_t
        let window: CGWindowID
        let frame: CGRect
        let element: AXUIElement
        private(set) var accessories: [Accessory] = []
        private(set) var returnApplication: NSRunningApplication?
        private(set) var returnURL: URL?
        private(set) var article: ReadingTrial?
        // Carry the original scratch binding through switches and verified moves.
        var scratch: ScratchDocument?
        private(set) var continuingWindow = false
        var visibleSelection = false

        func currentMiss(_ observed: Self?) -> WindowMiss? {
            guard let observed else { return .currentUnavailable }
            return observed == self ? nil : .currentMismatch
        }

        func matchesCapture(original: Self?, bound: Self?) -> Bool {
            // Original focus records window identity. The input binding must
            // also retain the stricter checks of a visible-window selection.
            original == self && bound == self && bound?.visibleSelection == visibleSelection &&
                bound?.returnApplication == returnApplication && bound?.accessories == accessories
        }

        // A desktop drag changes the bounds of the already focused window.
        // It must never activate the application or pick a sibling window.
        func afterDrop(from source: Self, desktop: Bool) -> Self? {
            guard isTranslation(of: source) || desktop && isResize(of: source) else { return nil }
            var destination = self
            #if !(DEBUG && LOCAL_CALCULATOR_SETUP)
            destination.continuingWindow = desktop
            #endif
            return destination
        }

        var validDestination: Bool {
            if let returnApplication {
                return soleApplication == returnApplication && returnApplication.isActive &&
                    Self.current(on: CGDisplayBounds(CGMainDisplayID())) == self && visibleDocument()
            }
            if visibleSelection {
                return Self.current(on: CGDisplayBounds(CGMainDisplayID())) == self && visibleDocument()
            }
            guard continuingWindow else { return soleApplication != nil }
            return Self.current(on: CGDisplayBounds(CGMainDisplayID())) == self &&
                attribute(element, kAXMinimizedAttribute as CFString) as? Bool == false
        }

        // Only the outgoing, visible document can establish this binding.
        // Other hidden surfaces are an inventory, never selectable targets.
        func dockOrigin() -> Self? {
            #if DEBUG && LOCAL_CALCULATOR_SETUP
            return nil
            #else
            guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier == owner,
                  app.isActive, !app.isTerminated, !app.isHidden,
                  let url = app.bundleURL?.standardizedFileURL else { return nil }
            let rows = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements],
                                                   kCGNullWindowID) as? [[String: Any]]
            return dockOrigin(app: app, url: url, rows: rows ?? []) {
                visibleDocument() && Self.current(on: CGDisplayBounds(CGMainDisplayID())) == self
            }
            #endif
        }

        func dockOrigin(app: NSRunningApplication, url: URL, rows: [[String: Any]],
                        verified: () -> Bool) -> Self? {
            // A sole unambiguous window already has a standard Dock path.
            // Otherwise retain the URL for refusal even if verification fails.
            if dockWindow(in: rows, owner: owner, frame: frame) == window { return nil }
            var pin = self
            pin.accessories = []
            pin.returnApplication = app
            pin.returnURL = url
            pin.visibleSelection = false
            pin.continuingWindow = false
            if let candidate = VisibleDockCandidate(in: rows, owner: owner, frame: frame),
               candidate.window == window, verified() {
                pin.accessories = candidate.hidden
            }
            return pin
        }

        func canReturn(to app: NSRunningApplication) -> Bool {
            let ax = AXUIElementCreateApplication(owner)
            guard app == returnApplication, !app.isActive, !app.isHidden, !app.isTerminated,
                  owner == app.processIdentifier, !accessories.isEmpty,
                  AXUIElementSetMessagingTimeout(ax, 0.1) == .success,
                  let windows = attribute(ax, kAXWindowsAttribute as CFString) as? [AXUIElement],
                  let only = activationWindow(ax, listed: windows, pinned: self, requireOffscreen: true),
                  CFEqual(only, element), sameField(element, attribute(ax, kAXMainWindowAttribute as CFString)),
                  attribute(element, kAXMinimizedAttribute as CFString) as? Bool == false,
                  let children = attribute(element, kAXChildrenAttribute as CFString) as? [AXUIElement],
                  children.allSatisfy({ permitsWindowChild(role: attribute($0, kAXRoleAttribute as CFString) as? String) })
            else { return false }
            return true
        }

        // For a tap on a visible document, the point identifies the window.
        // Require that exact document to be the only one on screen. This
        // cannot by itself authorize a selection from the Dock.
        func visibleDocument(at point: CGPoint? = nil, inventory: ([AXUIElement]?) -> Void = { _ in },
                             miss: (WindowMiss) -> Void = { _ in }) -> Bool {
            let ax = AXUIElementCreateApplication(owner)
            guard AXUIElementSetMessagingTimeout(ax, 0.1) == .success,
                  sameField(element, focused(ax)) else { miss(.focus); return false }
            guard sameField(element, attribute(ax, kAXMainWindowAttribute as CFString))
            else { miss(.main); return false }
            let windows = attribute(ax, kAXWindowsAttribute as CFString) as? [AXUIElement]
            inventory(windows)
            guard soleStandardWindow(windows, matching: element, miss: miss) != nil else { return false }
            guard windowFrame(element) == frame, attribute(element, kAXMinimizedAttribute as CFString) as? Bool == false
            else { miss(.changed); return false }
            guard let children = attribute(element, kAXChildrenAttribute as CFString) as? [AXUIElement],
                  children.allSatisfy({ permitsWindowChild(role: attribute($0, kAXRoleAttribute as CFString) as? String) })
            else { miss(.children); return false }
            guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                        kCGNullWindowID) as? [[String: Any]],
                  visibleInventory(list) else { miss(.inventory); return false }
            guard let point else { return true }
            let docks = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock")
            let dock = docks.count == 1 && docks[0].bundleURL?.path == "/System/Library/CoreServices/Dock.app"
                ? docks[0].processIdentifier : nil
            guard exposed(in: list, at: point, display: CGDisplayBounds(CGMainDisplayID()), systemDock: dock)
            else { miss(.occlusion); return false }
            return true
        }

        func visibleInventory(_ list: [[String: Any]]) -> Bool {
            let surfaces = list.filter { $0[kCGWindowOwnerPID as String] as? pid_t == owner }
            return surfaceIssue(surfaces, frame: frame) == nil &&
                surfaces.contains { matchesWindow($0, id: window, owner: owner, bounds: frame) }
        }

        // AppKit can hit through an overlay. Walk the front-to-back list
        // independently. The system Dock maintains one display-sized layer
        // even over the unobstructed desktop. Never exempt individual panels.
        func exposed(in list: [[String: Any]], at point: CGPoint, display: CGRect, systemDock: pid_t?) -> Bool {
            var passedDock = false
            for row in list {
                guard let data = row[kCGWindowBounds as String] as? [String: Any],
                      let rect = CGRect(dictionaryRepresentation: data as CFDictionary) else { return false }
                guard rect.contains(point) else { continue }
                if !passedDock, let systemDock, rect == display,
                   row[kCGWindowOwnerPID as String] as? pid_t == systemDock,
                   row[kCGWindowLayer as String] as? CGWindowLevel == CGWindowLevelForKey(.dockWindow) {
                    passedDock = true
                    continue
                }
                return acceptsHit(row, number: Int(window), point: point, owner: owner, window: window, bounds: frame)
            }
            return false
        }

        func isTranslation(of source: Self) -> Bool {
            name == source.name && owner == source.owner && window == source.window &&
                CFEqual(element, source.element) && frame.size == source.frame.size &&
                frame.origin != source.frame.origin && abs(frame.minX - source.frame.minX) <= 240 &&
                abs(frame.minY - source.frame.minY) <= 160
        }

        func isResize(of source: Self) -> Bool {
            name == source.name && owner == source.owner && window == source.window &&
                CFEqual(element, source.element) && WindowDrag.validResize(from: source.frame, to: frame)
        }

        func translated(to frame: CGRect, scratch: ScratchDocument?) -> Self {
            var result = Self(name: name, owner: owner, window: window, frame: frame, element: element)
            result.accessories = accessories
            result.scratch = scratch
            return result
        }

        // Record an existing hidden palette only at selection, while the
        // single document is verified in front. Never learn one on activation.
        func selected() -> Self? {
            guard let app = NSRunningApplication(processIdentifier: owner),
                  ["com.apple.TextEdit", "com.apple.Safari"].contains(app.bundleIdentifier ?? "") else { return self }
            guard app.isActive,
                  let all = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements],
                                                       kCGNullWindowID) as? [[String: Any]] else { return nil }
            var selected = self
            if app.bundleIdentifier == "com.apple.Safari" {
                // Only the single verified local article may retain Safari’s
                // hidden surfaces. They confer no right to view or activate
                // any window besides the pinned document and web area.
                guard let trial = ReadingTrial(window: window, owner: owner, bounds: frame),
                      trial.current else {
                    #if DEBUG && LOCAL_CALCULATOR_SETUP
                    return nil
                    #else
                    return self
                    #endif
                }
                selected.article = trial
            }
            let hidden = all.compactMap { entry -> Accessory? in
                guard entry[kCGWindowOwnerPID as String] as? pid_t == owner,
                      entry[kCGWindowLayer as String] as? Int == 0,
                      entry[kCGWindowIsOnscreen as String] as? Bool != true,
                      let id = entry[kCGWindowNumber as String] as? CGWindowID, id != window,
                      let data = entry[kCGWindowBounds as String] as? [String: Any],
                      let frame = CGRect(dictionaryRepresentation: data as CFDictionary),
                      frame.height > 30 else { return nil }
                return Accessory(id: id, frame: frame)
            }
            if selected.article != nil {
                guard hidden.count <= 2, hidden.allSatisfy({ $0.frame.width < frame.width &&
                    $0.frame.height < frame.height }) else { return nil }
                selected.accessories = hidden
            } else {
                let palettes = hidden.filter { $0.frame.size == CGSize(width: 64, height: 64) }
                if palettes.count == 1 { selected.accessories = palettes }
            }
            return selected.soleApplication == nil ? nil : selected
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.name == rhs.name && lhs.owner == rhs.owner && lhs.window == rhs.window &&
                lhs.frame == rhs.frame && CFEqual(lhs.element, rhs.element)
        }

        // Public app activation is only unambiguous for a single window.
        var soleApplication: NSRunningApplication? {
            guard let app = NSRunningApplication(processIdentifier: owner), !app.isTerminated,
                  !app.isHidden, app.localizedName == name, !IsSecureEventInputEnabled(),
                  DisplayStream.unlocked, AXIsProcessTrusted() else { return nil }
            if let article, !article.sameDocument { return nil }
            let ax = AXUIElementCreateApplication(owner)
            AXUIElementSetMessagingTimeout(ax, 0.1)
            guard let windows = attribute(ax, kAXWindowsAttribute as CFString) as? [AXUIElement],
                  let only = activationWindow(ax, listed: windows, pinned: self), CFEqual(only, element),
                  attribute(element, kAXMinimizedAttribute as CFString) as? Bool == false else { return nil }
            return app
        }

        // App activation precedes the Space animation. Observe only:
        // a second activation request can fail during a valid transition.
        var awaitingSpace: Bool {
            guard let app = soleApplication, app.isActive,
                  NSWorkspace.shared.frontmostApplication == app,
                  let listed = attribute(AXUIElementCreateApplication(owner),
                                         kAXWindowsAttribute as CFString) as? [AXUIElement],
                  let verified = activationWindow(AXUIElementCreateApplication(owner), listed: listed,
                                                  pinned: self, requireOffscreen: true),
                  CFEqual(verified, element) else { return false }
            return true
        }

        // During the macOS Space animation both windows can be "onscreen"
        // at translated positions. This check permits waiting only.
        func slidingFrom(_ other: Self, on display: CGRect) -> Bool {
            guard DisplayStream.unlocked, AXIsProcessTrusted(), !IsSecureEventInputEnabled(),
                  display == CGDisplayBounds(CGMainDisplayID()),
                  let app = NSWorkspace.shared.frontmostApplication, app.isActive,
                  app.processIdentifier == owner, !app.isHidden,
                  let front = focused(AXUIElementCreateApplication(owner)), CFEqual(front, element),
                  let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                           kCGNullWindowID) as? [[String: Any]]
            else { return false }
            return slidingFrom(other, in: windows, width: display.width)
        }

        func slidingFrom(_ other: Self, in windows: [[String: Any]], width: CGFloat) -> Bool {
            func offset(_ focus: Self) -> CGFloat? {
                guard let entry = windows.first(where: { $0[kCGWindowNumber as String] as? CGWindowID == focus.window }),
                      let data = entry[kCGWindowBounds as String] as? [String: Any],
                      let rect = CGRect(dictionaryRepresentation: data as CFDictionary),
                      rect.size == focus.frame.size, rect.minY == focus.frame.minY,
                      matchesWindow(entry, id: focus.window, owner: focus.owner, bounds: rect) else { return nil }
                return rect.minX - focus.frame.minX
            }
            guard let start = offset(other), let end = offset(self) else { return false }
            // At either endpoint a window can already be at rest while
            // the other is still marked onscreen a full desktop away.
            return start * end < 0 || (start == 0 && abs(end) >= width)
                || (end == 0 && abs(start) >= width)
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
            guard !list.contains(where: { item in
                guard let pid = item[kCGWindowOwnerPID as String] as? pid_t else { return false }
                return protectedSurface(NSRunningApplication(processIdentifier: pid)?.bundleIdentifier)
            }) else { return nil }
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

    static func protectedSurface(_ bundle: String?) -> Bool {
        guard let bundle else { return false }
        return ["com.apple.securityagent", "com.apple.coreservices.uiagent", "com.apple.coreservicesuiagent",
                "com.apple.tccuiservice", "com.apple.usernotificationcenter"].contains(bundle.lowercased())
    }

    // Resolve the target twice, including immediately before activation.
    // Never deliver the selecting tap into the destination.
    struct AppAction {
        enum Kind { case dock, window, offscreenDock, returning, refusedReturn }
        var destination: Foreground? = nil
        var launch: DockLaunch? = nil
        var kind: Kind = .dock
        let press: (_ stillValid: () -> Bool) -> Bool

        // A recognized attempt to leave the current app must never become
        // an ordinary miss with queued input still going to that app.
        static func dockReturn(_ target: Foreground, verified: Bool,
                               press: @escaping (_ stillValid: () -> Bool) -> Bool) -> Self {
            guard verified else { return Self(kind: .refusedReturn) { _ in false } }
            return Self(destination: target, kind: .returning, press: press)
        }
    }

    static func permitsDockTarget(_ bundle: String, owner: pid_t, from: pid_t, matches: Int) -> Bool {
        matches == 1 && permitsOtherApp(bundle, owner: owner, from: from)
    }

    private static func permitsOtherApp(_ bundle: String, owner: pid_t, from: pid_t) -> Bool {
        owner > 0 && owner != from && owner != getpid() && permitsDockBundle(bundle)
    }

    private static func permitsDockBundle(_ bundle: String) -> Bool {
        guard !bundle.isEmpty, bundle != Bundle.main.bundleIdentifier, !protectedSurface(bundle),
              !["com.apple.systempreferences", "com.apple.Passwords", "com.apple.keychainaccess",
                "com.apple.loginwindow", "com.apple.dock"].contains(bundle) else { return false }
        #if DEBUG && LOCAL_CALCULATOR_SETUP
        return ["com.apple.calculator", "com.apple.Safari", "com.apple.TextEdit"].contains(bundle)
        #else
        return true
        #endif
    }

    // A cold launch has no window or PID to pin yet. Only the local Dock
    // supplies the app URL. Bind the first matching activation, never a later
    // process with the same name or a window that was already running.
    final class DockLaunch {
        let url: URL
        let bundle: String
        private(set) var activated: NSRunningApplication?

        static func ordinaryApplication(_ info: [String: Any]) -> Bool {
            guard info["CFBundlePackageType"] as? String == "APPL" else { return false }
            for key in ["LSBackgroundOnly", "LSUIElement"] {
                if let value = info[key], (value as? Bool) != false { return false }
            }
            return true
        }

        init?(_ url: URL) {
            guard url.isFileURL, url.pathExtension == "app",
                  ["/Applications", "/System/Applications"].contains(url.deletingLastPathComponent().path),
                  url.resolvingSymlinksInPath().path == url.path,
                  let app = Bundle(url: url), let info = app.infoDictionary, Self.ordinaryApplication(info),
                  let id = app.bundleIdentifier, permitsDockBundle(id),
                  NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.standardizedFileURL == url
            else { return nil }
            #if DEBUG && LOCAL_CALCULATOR_SETUP
            guard url.path == "/System/Applications/Calculator.app", id == "com.apple.calculator" else { return nil }
            #endif
            self.url = url
            bundle = id
        }

        private var instances: [NSRunningApplication] {
            NSWorkspace.shared.runningApplications.filter {
                $0.bundleIdentifier == bundle || $0.bundleURL?.standardizedFileURL == url
            }
        }

        var canStart: Bool { activated == nil && instances.isEmpty }

        func observe(_ app: NSRunningApplication) -> Bool {
            guard activated == nil, app.bundleIdentifier == bundle,
                  app.bundleURL?.standardizedFileURL == url, app.activationPolicy == .regular,
                  !app.isTerminated, instances == [app] else { return false }
            activated = app
            return true
        }

        func matches(_ focus: Foreground) -> Bool {
            guard let app = activated, !app.isTerminated, app.isActive,
                  app.processIdentifier == focus.owner, instances == [app] else { return false }
            return focus.soleApplication == app
        }

        // Activation may precede the first window. A missing AX response,
        // nonstandard window or system prompt is not an empty window list.
        var awaitingFirstWindow: Bool {
            guard let app = activated, !app.isTerminated, app.isActive, !app.isHidden,
                  NSWorkspace.shared.frontmostApplication == app, instances == [app],
                  DisplayStream.unlocked, !IsSecureEventInputEnabled(), AXIsProcessTrusted() else { return false }
            let ax = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(ax, 0.1)
            guard let windows = attribute(ax, kAXWindowsAttribute as CFString) as? [AXUIElement],
                  windows.isEmpty,
                  let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                        kCGNullWindowID) as? [[String: Any]] else { return false }
            return !list.contains { entry in
                guard let pid = entry[kCGWindowOwnerPID as String] as? pid_t else { return true }
                return pid == app.processIdentifier ||
                    protectedSurface(NSRunningApplication(processIdentifier: pid)?.bundleIdentifier)
            }
        }
    }

    private static func dockItem(at point: CGPoint) -> (AXUIElement, URL)? {
        var item: AXUIElement?
        var pid: pid_t = 0
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.1)
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &item) == .success,
              let item, AXUIElementGetPid(item, &pid) == .success,
              NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.apple.dock",
              AXUIElementSetMessagingTimeout(item, 0.1) == .success,
              attribute(item, kAXRoleAttribute as CFString) as? String == "AXDockItem",
              attribute(item, kAXSubroleAttribute as CFString) as? String == "AXApplicationDockItem",
              let url = attribute(item, kAXURLAttribute as CFString) as? URL, url.isFileURL,
              windowFrame(item)?.contains(point) == true else { return nil }
        return (item, url.standardizedFileURL)
    }

    // A running app can have its sole window on another Space. Retain
    // only the identity here. Capture still requires a visible destination.
    static func dockWindow(in list: [[String: Any]], owner: pid_t, frame: CGRect) -> CGWindowID? {
        guard frame.height > 30, !frame.isEmpty else { return nil }
        let matches = list.filter { entry in
            guard entry[kCGWindowOwnerPID as String] as? pid_t == owner,
                  entry[kCGWindowLayer as String] as? Int == 0,
                  let data = entry[kCGWindowBounds as String] as? [String: Any] else { return false }
            return CGRect(dictionaryRepresentation: data as CFDictionary) == frame
        }
        guard matches.count == 1, let entry = matches.first,
              let id = entry[kCGWindowNumber as String] as? CGWindowID, id != kCGNullWindowID,
              uniqueOffscreenWindow(list, owner: owner, id: id, bounds: frame,
                                    allowVisibleDocument: true) else { return nil }
        return id
    }

    // Hidden surfaces can make an app-only Dock activation ambiguous. On
    // this Space only, bind the full inventory and require a separate hit
    // on the app's exposed, focused main document before using activation.
    struct VisibleDockCandidate: Equatable {
        let window: CGWindowID
        let hidden: [Accessory]

        init?(in list: [[String: Any]], owner: pid_t, frame: CGRect) {
            var document: CGWindowID?
            var hidden: [Accessory] = []
            var ids = Set<CGWindowID>()
            for row in list where row[kCGWindowOwnerPID as String] as? pid_t == owner {
                guard let layer = row[kCGWindowLayer as String] as? Int else { return nil }
                if layer != 0 { continue }
                guard let data = row[kCGWindowBounds as String] as? [String: Any],
                      let rect = CGRect(dictionaryRepresentation: data as CFDictionary),
                      let id = row[kCGWindowNumber as String] as? CGWindowID,
                      id != kCGNullWindowID, ids.insert(id).inserted else { return nil }
                if rect.height <= 30 { continue }
                if row[kCGWindowIsOnscreen as String] as? Bool == true {
                    guard document == nil, rect == frame else { return nil }
                    document = id
                } else {
                    guard rect != frame else { return nil }
                    hidden.append(Accessory(id: id, frame: rect))
                }
            }
            guard let document, !hidden.isEmpty else { return nil }
            window = document
            self.hidden = hidden.sorted { $0.id < $1.id }
        }
    }

    #if !(DEBUG && LOCAL_CALCULATOR_SETUP)
    private static func exposedWindow(at point: CGPoint, from: Foreground,
                                      miss: (WindowMiss) -> Void = { _ in }) -> Foreground? {
        let display = CGDisplayBounds(CGMainDisplayID())
        let number = NSWindow.windowNumber(at: appKitPoint(point, primaryHeight: display.height),
                                           belowWindowWithWindowNumber: 0)
        guard let id = CGWindowID(exactly: number), id != 0, display.contains(point), !from.frame.contains(point),
              let list = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]],
              list.count == 1, let row = list.first, let pid = row[kCGWindowOwnerPID as String] as? pid_t
        else { miss(.lookup); return nil }
        guard let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular,
              !app.isHidden, !app.isActive, !app.isTerminated, let name = app.localizedName,
              let bundle = app.bundleIdentifier, permitsOtherApp(bundle, owner: pid, from: from.owner)
        else { miss(.application); return nil }
        let ax = AXUIElementCreateApplication(pid)
        var local: AXUIElement?, global: AXUIElement?
        var hitOwner: pid_t = 0
        let x = Float(point.x), y = Float(point.y)
        guard AXUIElementSetMessagingTimeout(ax, 0.1) == .success, let window = focused(ax)
        else { miss(.focus); return nil }
        guard let frame = windowFrame(window), display.contains(frame), !frame.isEmpty,
              acceptsHit(row, number: number, point: point, owner: pid, window: id, bounds: frame)
        else { miss(.geometry); return nil }
        guard AXUIElementCopyElementAtPosition(ax, x, y, &local) == .success, let local
        else { miss(.localHit); return nil }
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), x, y, &global) == .success, let global
        else { miss(.systemHit); return nil }
        guard CFEqual(global, local), AXUIElementGetPid(global, &hitOwner) == .success, hitOwner == pid
        else { miss(.hitMismatch); return nil }
        guard sameField(window, attribute(local, kAXWindowAttribute as CFString))
        else { miss(.document); return nil }
        var target = Foreground(name: name, owner: pid, window: id, frame: frame, element: window)
        target.visibleSelection = true
        return target.visibleDocument(at: point, miss: miss) ? target : nil
    }
    #endif

    static func appAction(_ unit: CGPoint, from: Foreground, returning: Foreground?,
                          miss: inout SelectionMiss) -> AppAction? {
        let display = CGDisplayBounds(CGMainDisplayID())
        let point = CGPoint(x: display.minX + unit.x * display.width, y: display.minY + unit.y * display.height)
        guard display.contains(point), !from.frame.contains(point) else { return nil }
        #if !(DEBUG && LOCAL_CALCULATOR_SETUP)
        if let target = exposedWindow(at: point, from: from, miss: { miss.window = $0 }) {
            return AppAction(destination: target, kind: .window) { stillValid in
                guard let app = NSRunningApplication(processIdentifier: target.owner),
                      exposedWindow(at: point, from: from) == target,
                      DisplayStream.unlocked, !IsSecureEventInputEnabled(), stillValid() else { return false }
                return app.activate(options: [])
            }
        }
        #endif
        guard let (item, url) = dockItem(at: point) else { miss.dock = .hit; return nil }
        func instances() -> [NSRunningApplication] {
            NSWorkspace.shared.runningApplications.filter {
                $0.bundleURL?.standardizedFileURL == url && $0.activationPolicy == .regular
            }
        }
        let matches = instances()
        #if !(DEBUG && LOCAL_CALCULATOR_SETUP)
        if let returning, let original = returning.returnApplication, returning.returnURL == url {
            let verified = matches == [original] && original.bundleIdentifier.map {
                permitsDockTarget($0, owner: returning.owner, from: from.owner, matches: matches.count)
            } == true && display.contains(returning.frame) && returning.canReturn(to: original)
            return AppAction.dockReturn(returning, verified: verified) { stillValid in
                guard instances() == [original], let (hit, current) = dockItem(at: point),
                      CFEqual(hit, item), current == url, returning.canReturn(to: original),
                      DisplayStream.unlocked, !IsSecureEventInputEnabled(), stillValid() else { return false }
                return original.activate(options: [])
            }
        }
        #endif
        if matches.isEmpty {
            guard let launch = DockLaunch(url), launch.canStart else { miss.dock = .launch; return nil }
            return AppAction(launch: launch) { stillValid in
                guard let (hit, current) = dockItem(at: point), CFEqual(hit, item), current == url,
                      DockLaunch(current)?.bundle == launch.bundle, launch.canStart, stillValid() else { return false }
                return AXUIElementPerformAction(hit, kAXPressAction as CFString) == .success
            }
        }
        guard let app = matches.first, !app.isHidden, !app.isTerminated,
              let bundle = app.bundleIdentifier, let name = app.localizedName,
              permitsDockTarget(bundle, owner: app.processIdentifier, from: from.owner, matches: matches.count)
        else { miss.dock = .application; return nil }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 0.1)
        guard let windows = attribute(ax, kAXWindowsAttribute as CFString) as? [AXUIElement],
              let only = activationWindow(ax, listed: windows) else { miss.dock = .window; return nil }
        guard let frame = windowFrame(only), display.contains(frame), !frame.isEmpty,
              attribute(only, kAXMinimizedAttribute as CFString) as? Bool == false
        else { miss.dock = .geometry; return nil }
        func inventory() -> [[String: Any]]? {
            CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        }
        guard let list = inventory() else { miss.dock = .inventory; return nil }
        #if !(DEBUG && LOCAL_CALCULATOR_SETUP)
        let owner = app.processIdentifier
        if let candidate = VisibleDockCandidate(in: list, owner: owner, frame: frame) {
            // This is a hit test, never a second click. Refuse even a
            // partially visible app if this point is covered or ambiguous.
            let probe = CGPoint(x: frame.minX + frame.width / 4, y: frame.minY + frame.height / 4)
            guard let target = exposedWindow(at: probe, from: from), target.owner == owner,
                  target.window == candidate.window, target.frame == frame, CFEqual(target.element, only)
            else { miss.dock = .occlusion; return nil }
            return AppAction(destination: target) { stillValid in
                guard !app.isTerminated, instances() == [app],
                      let (hit, current) = dockItem(at: point), CFEqual(hit, item), current == url,
                      let fresh = inventory(),
                      VisibleDockCandidate(in: fresh, owner: owner, frame: frame) == candidate,
                      exposedWindow(at: probe, from: from) == target,
                      DisplayStream.unlocked, !IsSecureEventInputEnabled(), stillValid() else { return false }
                return app.activate(options: [])
            }
        }
        #endif
        guard let id = dockWindow(in: list, owner: app.processIdentifier, frame: frame)
        else { miss.dock = .inventory; return nil }
        let next = Foreground(name: name, owner: app.processIdentifier, window: id, frame: frame, element: only)
        #if DEBUG && LOCAL_CALCULATOR_SETUP
        func disposableTarget() -> Bool {
            switch bundle {
            case "com.apple.calculator": return url.path == "/System/Applications/Calculator.app"
            case "com.apple.Safari": return ReadingTrial.verifiedWindow(app).map { CFEqual($0, only) } == true
            case "com.apple.TextEdit":
                guard url.path == "/System/Applications/TextEdit.app", ScratchDocument.location(only) != nil,
                      let field = attribute(ax, kAXFocusedUIElementAttribute as CFString),
                      CFGetTypeID(field) == AXUIElementGetTypeID() else { return false }
                let editor = field as! AXUIElement
                guard let parent = attribute(editor, kAXWindowAttribute as CFString), CFEqual(parent, only),
                      attribute(editor, kAXRoleAttribute as CFString) as? String == kAXTextAreaRole else { return false }
                return attribute(editor, kAXNumberOfCharactersAttribute as CFString) as? Int == 0
            default: return false
            }
        }
        guard disposableTarget() else { return nil }
        #endif
        func offscreen(_ rows: [[String: Any]]) -> Bool {
            uniqueOffscreenWindow(rows, owner: app.processIdentifier, id: id, bounds: frame)
        }
        let away = offscreen(list)
        return AppAction(destination: next, kind: away ? .offscreenDock : .dock) { stillValid in
            #if DEBUG && LOCAL_CALCULATOR_SETUP
            guard disposableTarget() else { return false }
            #endif
            guard next.soleApplication == app, !app.isTerminated, windowFrame(only) == frame,
                  let fresh = inventory(), dockWindow(in: fresh, owner: app.processIdentifier, frame: frame) == id,
                  offscreen(fresh) == away,
                  let (hit, current) = dockItem(at: point), CFEqual(hit, item), current == url,
                  stillValid() else { return false }
            return AXUIElementPerformAction(hit, kAXPressAction as CFString) == .success
        }
    }

    private let foreground: Foreground?

    init?(window: CGWindowID?, owner: pid_t?, bounds: CGRect, document: ScratchDocument?, trial: ReadingTrial?,
          foreground: Foreground? = nil, captureOnly: Bool = false) {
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
                guard let scratch = focus.scratch ?? document ?? ScratchDocument(window: focus.window, owner: focus.owner,
                                                                    bounds: focus.frame),
                      scratch.bounds == focus.frame, scratch.current else { return nil }
                self.document = scratch
                self.trial = nil
            case "com.apple.Safari":
                guard let article = focus.article ?? trial ?? ReadingTrial(window: focus.window, owner: focus.owner, bounds: focus.frame),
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
        #if DEBUG
        clickApp = switch bundle {
        case "com.apple.Safari": .safari
        case "com.apple.TextEdit": .textEdit
        case "com.apple.calculator": .calculator
        case "com.apple.finder": .finder
        default: .other
        }
        #endif
        if captureOnly { return }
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

    private(set) var delivery: Delivery?
    private(set) var failure: InputFailure?
    private(set) var captureMiss: WindowMiss?
    private(set) var inventory: WindowInventory?
    private(set) var staleInventory: WindowInventory?
    #if DEBUG
    private let clickApp: ClickTarget.App
    private(set) var clickTarget: ClickTarget?

    static func clickElement(_ role: String) -> ClickTarget.Element {
        switch role {
        case kAXTextFieldRole: .field
        case kAXStaticTextRole: .text
        case kAXTextAreaRole: .document
        case kAXButtonRole: .button
        case kAXCheckBoxRole: .checkbox
        case "AXLink": .link
        case kAXGroupRole: .group
        default: .other
        }
    }
    #endif

    // Nested checks can fail at several levels. Keep the innermost cause,
    // without repeating an AX read or changing the input failure.
    @discardableResult
    private func elementFailed(_ check: ElementCheck) -> Bool {
        #if DEBUG
        if clickTarget?.failed == nil { clickTarget?.failed = check }
        #endif
        return false
    }

    private func refuse(_ reason: InputFailure) -> Bool {
        failure = reason
        return false
    }

    // A switched stream retains the verified document and window while
    // view-only. Only the current grant owns local takeover monitors.
    func freshInput() -> DesktopInput? {
        guard let foreground, captureValid else { return nil }
        return DesktopInput(window: nil, owner: nil, bounds: originalBounds,
                            document: document, trial: trial, foreground: foreground)
    }

    var available: Bool {
        guard monitor != nil, local != nil else { return refuse(.monitor) }
        return captureValid
    }

    var captureValid: Bool {
        failure = nil
        let previous = inventory
        inventory = nil
        staleInventory = nil
        captureMiss = nil
        func record(_ miss: WindowMiss) { captureMiss = miss }
        func verified(_ focus: Foreground) -> Bool {
            var observed: WindowInventory?
            let valid = focus.visibleDocument(inventory: {
                observed = WindowInventory($0, pinned: focus.element)
            }, miss: record)
            if valid { inventory = observed }
            else if previous?.allowsRecheck(after: captureMiss, observed: observed) == true { staleInventory = previous }
            return valid
        }
        guard trial?.current != false else { return refuse(.articleChanged) }
        guard document?.current != false else { return refuse(.editorChanged) }
        guard !interrupted else { return refuse(.takeover) }
        guard !drag.timedOut else { return refuse(.dragTimeout) }
        guard AXIsProcessTrusted() else { return refuse(.permission) }
        guard DisplayStream.unlocked else { return refuse(.locked) }
        guard !IsSecureEventInputEnabled() else { return refuse(.secureInput) }
        guard app.isActive else { return refuse(.inactiveApp) }
        guard CGEventSource.flagsState(.hidSystemState)
                .intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift]).isEmpty
        else { return refuse(.modifier) }
        if window == nil {
            guard let foreground else { return refuse(.foreground) }
            if let miss = foreground.currentMiss(Foreground.current(on: originalBounds)) {
                record(miss)
                return refuse(.foreground)
            }
        }
        // The visible-document check already verifies the focused standard
        // window, its children and its on-screen siblings. Do this once per
        // validation, including both sides of video encoding.
        if let foreground, let original = foreground.returnApplication {
            // The current foreground was checked above. Revalidate the pinned
            // inventory and the visible document independently for this frame.
            guard original == app, original.isActive, !original.isHidden, !original.isTerminated,
                  original.localizedName == foreground.name, foreground.article?.sameDocument != false
            else { return refuse(.ownerMismatch) }
            guard let rows = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements],
                                                        kCGNullWindowID) as? [[String: Any]],
                  let candidate = VisibleDockCandidate(in: rows, owner: foreground.owner, frame: foreground.frame),
                  candidate.window == foreground.window, candidate.hidden == foreground.accessories
            else { return refuse(.windowGeometry) }
            return verified(foreground) || refuse(.windowMismatch)
        }
        if let foreground, foreground.visibleSelection {
            return verified(foreground) || refuse(.foreground)
        }
        guard let current = Self.focused(ax), CFEqual(current, front) else { return refuse(.focus) }
        guard Self.standardRole(front, miss: record) else { return refuse(.windowRole) }
        guard let children = Self.attribute(front, kAXChildrenAttribute as CFString) as? [AXUIElement],
              children.allSatisfy({ Self.permitsWindowChild(role: Self.attribute($0, kAXRoleAttribute as CFString) as? String) })
        else { return refuse(.windowChildren) }
        if let window {
            guard let windows = CGWindowListCopyWindowInfo(.optionIncludingWindow, window) as? [[String: Any]],
                  windows.count == 1, let item = windows.first,
                  Self.matchesWindow(item, id: window, owner: app.processIdentifier, bounds: bounds)
            else { return refuse(.windowGeometry) }
        }
        return true
    }

    private func safeElement(_ element: AXUIElement, pointed: Bool = false, singleTap: CGPoint? = nil) -> Bool {
        guard let role = Self.attribute(element, kAXRoleAttribute as CFString) as? String else { return elementFailed(.role) }
        #if DEBUG
        if pointed, clickTarget?.element == .unknown { clickTarget?.element = Self.clickElement(role) }
        #endif
        var subrole: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole)
        if result == .success {
            guard let name = subrole as? String else { return elementFailed(.subroleType) }
            return name != kAXSecureTextFieldSubrole || elementFailed(.secure)
        }
        // Ordinary buttons and TextEdit's multiline document view can have no
        // subrole. A query failure or an unidentified text field is unsafe.
        guard result == .attributeUnsupported || result == .noValue else { return elementFailed(.subroleRead) }
        if role == kAXTextAreaRole { return app.bundleIdentifier == "com.apple.TextEdit" || elementFailed(.textArea) }
        if role == kAXTextFieldRole {
            if let point = singleTap, fieldSkip, entireDesktop, nativeSafari, subrole == nil,
               Self.safariRegion(element, front: front) == .web {
                // No permission to use this field. Only a positive, repeated
                // identification can distinguish a harmless miss from a stop.
                guard stableWebField(element, at: point) else { return false }
                #if DEBUG
                clickTarget?.region = .web
                #endif
                return refuse(.webField)
            }
            return nativeAddress(element, original: pointed)
        }
        return role != kAXComboBoxRole || elementFailed(.comboBox)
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

    // Classify the actual AppKit result. The original window check remains
    // authoritative. A point outside a pinned frame cannot identify its owner.
    static func windowFailure(number: Int, point: CGPoint, pinned: CGWindowID?, frame: CGRect?) -> InputFailure? {
        guard number > 0, let id = CGWindowID(exactly: number) else { return .noWindow }
        guard let pinned, id != pinned else { return nil }
        return frame?.contains(point) == false ? .outsideBounds : .otherWindow
    }

    private func appHit(at point: CGPoint, title: Bool = false) -> AXUIElement? {
        let pid = app.processIdentifier
        func miss(_ reason: InputFailure) -> AXUIElement? { failure = reason; return nil }
        guard bounds.contains(point) else { return miss(.outsideBounds) }
        // Window-list rectangles include noninteractive overlays. Ask AppKit which
        // window would actually receive mouseDown, excluding no windows.
        let location = Self.appKitPoint(point, primaryHeight: CGDisplayBounds(CGMainDisplayID()).height)
        let number = NSWindow.windowNumber(at: location, belowWindowWithWindowNumber: 0)
        if let reason = Self.windowFailure(number: number, point: point, pinned: foreground?.window,
                                           frame: foreground?.frame) { return miss(reason) }
        guard let id = CGWindowID(exactly: number),
              let list = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]],
              list.count == 1, let item = list.first else { return miss(.windowLookup) }
        guard Self.acceptsHit(item, number: number, point: point, owner: pid, window: window, bounds: bounds)
        else { return miss(.windowMismatch) }
        var hit: AXUIElement?
        let x = Float(point.x), y = Float(point.y)
        guard AXUIElementCopyElementAtPosition(ax, x, y, &hit) == .success, let hit else { return miss(.appLookup) }
        guard (CFEqual(hit, front) && (document != nil || title)) ||
            Self.attribute(hit, kAXWindowAttribute as CFString).map({ CFEqual($0, front) }) == true
        else { return miss(.elementWindow) }
        return hit
    }

    private func systemHit(_ hit: AXUIElement, at point: CGPoint) -> Bool {
        var global: AXUIElement?
        var pid: pid_t = 0
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y),
                                               &global) == .success, let global else { return refuse(.systemLookup) }
        guard AXUIElementGetPid(global, &pid) == .success, pid == app.processIdentifier else { return refuse(.ownerMismatch) }
        return CFEqual(global, hit) || refuse(.elementMismatch)
    }

    struct WebField: Equatable {
        let hit, web, focus: AXUIElement
        let frame: CGRect

        init?(hit: AXUIElement, web: AXUIElement?, focus: AXUIElement?, frame: CGRect?, point: CGPoint,
              role: String?, status: AXError, subrole: CFTypeRef?) {
            guard let web, let focus, !CFEqual(hit, focus), let frame, frame.contains(point),
                  role == kAXTextFieldRole, subrole == nil, status == .attributeUnsupported || status == .noValue
            else { return nil }
            self.hit = hit
            self.web = web
            self.focus = focus
            self.frame = frame
        }
    }

    // This predicate can only discard a tap. It never returns a delivery target.
    private func stableWebField(_ hit: AXUIElement, at point: CGPoint) -> Bool {
        func sample() -> WebField? {
            guard systemHit(hit, at: point), let web = ReadingTrial.ancestor(hit, role: "AXWebArea"),
                  let focused = Self.attribute(ax, kAXFocusedUIElementAttribute as CFString),
                  CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
            let focus = focused as! AXUIElement
            for node in [hit, web, focus] {
                var pid: pid_t = 0
                guard AXUIElementGetPid(node, &pid) == .success, pid == app.processIdentifier,
                      Self.sameField(front, Self.attribute(node, kAXWindowAttribute as CFString)) else { return nil }
            }
            var subrole: CFTypeRef?
            let status = AXUIElementCopyAttributeValue(hit, kAXSubroleAttribute as CFString, &subrole)
            return WebField(hit: hit, web: web, focus: focus, frame: Self.windowFrame(hit), point: point,
                            role: Self.attribute(hit, kAXRoleAttribute as CFString) as? String,
                            status: status, subrole: subrole)
        }
        guard let first = sample(), available, Self.sameField(hit, appHit(at: point)) else { return false }
        return sample() == first
    }

    private func target(at point: CGPoint?, field: CFTypeRef? = nil, title: Bool = false,
                        original: Bool = false, singleTap: Bool = false) -> AXUIElement? {
        if let point {
            guard let hit = appHit(at: point, title: title) else { return nil }
            guard safeElement(hit, pointed: original, singleTap: singleTap ? point : nil) else {
                if failure == nil { failure = .unsafeElement }
                return nil
            }
            return systemHit(hit, at: point) ? hit : nil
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

    private func post(_ event: CGEvent, to pid: pid_t, flags: CGEventFlags = []) {
        event.flags = flags
        event.setIntegerValueField(.eventSourceUserData, value: marker)
        delivery = .posted
        event.postToPid(pid)
    }

    #if DEBUG
    private(set) var releasedMouseOnStop = false
    #endif

    static func inScratchBody(_ unit: CGPoint) -> Bool {
        (0.25...0.75).contains(unit.x) && (0.4...0.6).contains(unit.y)
    }

    static func pointerEvents(window: CGWindowID, frame: CGRect, at point: CGPoint,
                              dragging: Bool) -> (CGEvent, CGEvent)? {
        guard let event = clickEvent(dragging ? .leftMouseDragged : .leftMouseDown,
                                     window: window, frame: frame, point: point, count: 1),
              let up = clickEvent(.leftMouseUp, window: window, frame: frame, point: point, count: 1)
        else { return nil }
        return (event, up)
    }

    func releaseDrag() {
        windowDrag = nil
        textDrag = nil
        dragging = false
        #if DEBUG
        releasedMouseOnStop = drag.finish()
        #else
        drag.finish()
        #endif
    }

    private var requiresButtonPress: Bool {
        window != nil || app.bundleIdentifier == "com.apple.calculator"
    }

    private func acceptsAnchor(_ move: WindowDrag) -> Bool {
        guard let hit = target(at: move.anchor, title: true) else { return false }
        if !move.resizing { return CFEqual(hit, front) || refuse(.dragAnchor) }
        guard entireDesktop, foreground != nil else { return false }
        // A resize writes the pinned window's size, never clicks the view
        // beneath the touch. target() checked window, local and global hit.
        return true
    }

    var inputMode: InputMode {
        if trial != nil { return .reading }
        if document != nil { return .editing }
        // Advertise the safe subset common to a Calculator window and
        // display capture. Both use the single-button press path below.
        if requiresButtonPress { return .tap }
        return .full
    }

    func perform(_ action: RemoteAction, before deadline: ContinuousClock.Instant) -> Bool {
        failure = nil
        delivery = nil
        #if DEBUG
        clickTarget = action.clickMode == nil ? nil : ClickTarget(app: clickApp)
        #endif
        guard action.valid(dragging: dragging) else { return refuse(.invalidAction) }
        #if DEBUG && LOCAL_CALCULATOR_SETUP
        if foreground != nil && app.bundleIdentifier == "com.apple.calculator" {
            guard case .click = action else { return refuse(.unsupported) }
        }
        #endif
        if let document, let mode = action.clickMode, let unit = action.point {
            let area = foreground == nil ? bounds : originalBounds
            let point = CGPoint(x: area.minX + unit.x * area.width, y: area.minY + unit.y * area.height)
            guard let hit = target(at: point, original: true), CFEqual(hit, document.editor) else { return false }
            return click(mode, at: point, hit: hit, before: deadline)
        }
        if let point = action.point, trial == nil,
           document != nil || (foreground != nil && (windowDrag != nil || action.startsDrag)) {
            // Staged moves validate after computing each destination below.
            // Other paths still need the initial check before hit testing.
            guard let screen = NSScreen.screens.first, windowDrag != nil || available else { return false }
            let frame = foreground?.frame ?? bounds
            let unit = WindowDrag.local(point, in: frame, display: foreground == nil ? frame : originalBounds)
            let visible = screen.visibleFrame
            let workArea = CGRect(x: visible.minX, y: screen.frame.maxY - visible.maxY,
                                  width: visible.width, height: visible.height)
            let candidate = WindowDrag(frame: frame, unit: unit, workArea: workArea,
                                       allowsResize: entireDesktop && foreground != nil)
            switch action {
            case .begin where WindowDrag.corner(unit, in: frame) && candidate == nil:
                return refuse(.unsupported)
            case .begin where document == nil && candidate == nil:
                break // Ordinary drag inside an approved application.
            #if DEBUG && LOCAL_CALCULATOR_SETUP
            // Exercise the native mouse release path only in the empty,
            // central part of the verified scratch editor.
            case .begin where Self.inScratchBody(unit), .move where windowDrag == nil, .drop where windowDrag == nil:
                guard foreground == nil, let document, Self.inScratchBody(unit),
                      Self.attribute(document.editor, kAXNumberOfCharactersAttribute as CFString) as? Int == 0
                else { return false }
            #endif
            case .begin:
                guard !committedWindowChange, let move = candidate,
                      acceptsAnchor(move),
                      available, ContinuousClock.now < deadline else { return false }
                windowDrag = move
                dragging = true
                return true
            case .move, .drop:
                guard let move = windowDrag else { return refuse(.dragDestination) }
                let next: CGRect
                switch move.step(unit, workArea: workArea, before: deadline, validate: {
                    available ? nil : failure ?? .unavailable
                }) {
                case .failure(let reason): return refuse(reason)
                case .success(let destination): next = destination
                }
                guard case .drop = action else { return true }
                defer { releaseDrag() }
                guard acceptsAnchor(move), available else { return false }
                guard ContinuousClock.now < deadline else { return refuse(.deadline) }
                if next == frame { return true }
                committedWindowChange = true
                delivery = .reposition
                if let document {
                    if let error = document.reposition(next, before: deadline) { return refuse(error) }
                } else {
                    guard let foreground else { return refuse(.foreground) }
                    if let error = Self.reposition(front, window: foreground.window, app: app,
                                                   from: frame, to: next, before: deadline) { return refuse(error) }
                }
                if let foreground {
                    let moved = foreground.translated(to: next, scratch: document)
                    guard Foreground.current(on: originalBounds) == moved else { return refuse(.foreground) }
                    guard !interrupted else { return refuse(.takeover) }
                    guard ContinuousClock.now < deadline else { return refuse(.deadline) }
                    movedWindow = moved
                }
                return true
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
            guard let hit = target(at: point, original: true, singleTap: action.clickMode == .single)
            else { return false }
            guard available else { return false }
            guard ContinuousClock.now < deadline else { return refuse(.deadline) }
            if let document, !CFEqual(hit, document.editor) { return refuse(.outsideEditor) }
            if let trial {
                guard trial.contains(hit) else { return refuse(.outsideArticle) }
                if case .scroll(_, let delta) = action {
                    return trial.scroll(delta, before: deadline)
                }
                if case .click = action {
                    guard let link = trial.arrivalLink(hit),
                          AXUIElementSetMessagingTimeout(link, 0.1) == .success,
                          available, ContinuousClock.now < deadline else { return false }
                    delivery = .press
                    return AXUIElementPerformAction(link, kAXPressAction as CFString) == .success
                }
            }
            // A posted event has no delivery result. For a captured window's native
            // buttons press the exact hit once, without replaying on failure.
            if let mode = action.clickMode, requiresButtonPress {
                guard mode == .single else { return refuse(.unsupported) }
                guard Self.attribute(hit, kAXRoleAttribute as CFString) as? String == kAXButtonRole
                else { return refuse(.notButton) }
                guard AXUIElementSetMessagingTimeout(hit, 0.1) == .success else { return refuse(.buttonSetup) }
                guard available else { return false }
                guard ContinuousClock.now < deadline else { return refuse(.deadline) }
                delivery = .press
                guard AXUIElementPerformAction(hit, kAXPressAction as CFString) == .success else { return refuse(.buttonPress) }
                return true
            }
            switch action {
            case .click:
                return click(.single, at: point, hit: hit, before: deadline)
            case .modifiedClick(_, let mode):
                return click(mode, at: point, hit: hit, before: deadline)
            case .begin, .move, .drop:
                // Process-directed drags can move the caret without extending
                // a selection. Stage a range only for a real character hit
                // in the focused desktop editor. No button is held.
                if action.startsDrag, foreground != nil, document == nil,
                   Self.permitsTextDrag(entireDesktop: entireDesktop,
                                        role: Self.attribute(hit, kAXRoleAttribute as CFString) as? String),
                   focusedEditor(hit), let anchor = Self.boundary(hit, at: point), anchor.canStart {
                    guard available, ContinuousClock.now < deadline else { return false }
                    textDrag = (hit, anchor)
                    dragging = true
                    return true
                }
                if let pending = textDrag {
                    guard entireDesktop, CFEqual(hit, pending.field), focusedEditor(hit) else { return refuse(.editorChanged) }
                    guard case .drop = action else { return true }
                    defer { releaseDrag() }
                    return select(in: hit, from: pending.anchor, to: point, before: deadline)
                }
                guard let number = foreground?.window ?? window,
                      let (event, up) = Self.pointerEvents(window: number, frame: foreground?.frame ?? bounds,
                                                          at: point, dragging: dragging),
                      let current = target(at: point), CFEqual(current, hit),
                      available, ContinuousClock.now < deadline else { return false }
                up.flags = []
                up.setIntegerValueField(.eventSourceUserData, value: marker)
                guard drag.post(action, event: { post(event, to: pid) },
                                release: { up.postToPid(pid) }) else { return false }
                dragging = !action.finishesDrag
            case .scroll(_, let dy):
                if nativeSafari { return scrollWeb(hit, at: point, delta: dy, before: deadline) }
                guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
                    wheelCount: 1, wheel1: Int32(dy), wheel2: 0, wheel3: 0) else { return false }
                event.location = point
                post(event, to: pid)
            default: return false
            }
            return true
        }
        guard let (key, flags) = Self.keystroke(action) else { return false }
        guard let initial = Self.attribute(ax, kAXFocusedUIElementAttribute as CFString),
              CFGetTypeID(initial) == AXUIElementGetTypeID() else { return false }
        let field = initial as! AXUIElement
        let editable = target(at: nil, field: field) != nil
        guard editable || permitsFinderKey(action, original: field, focused: field),
              let down = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: false) else { return false }
        if case .text(let text) = action {
            let units = Array(text.utf16)
            down.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            up.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
        }
        if flags.contains(.maskCommand) {
            // AppKit can return lowercase z for both shortcuts. Verify the
            // Command-layout key and the exact outgoing modifiers separately.
            let mapped = NSEvent(cgEvent: down)?.characters(byApplyingModifiers: .command)
            guard Self.matchesCommand(action, character: mapped, flags: flags) else { return false }
        }
        guard available, let focused = Self.attribute(ax, kAXFocusedUIElementAttribute as CFString),
              Self.sameField(field, focused),
              editable || permitsFinderKey(action, original: field, focused: focused as! AXUIElement),
              !IsSecureEventInputEnabled(), app.isActive, ContinuousClock.now < deadline else { return false }
        // Command applies to this event pair only. Never hold a modifier
        // across packets or send independent modifier key events.
        post(down, to: pid, flags: flags)
        post(up, to: pid, flags: flags)
        return true
    }

    static func permitsTextDrag(entireDesktop: Bool, role: String?) -> Bool {
        entireDesktop && role == kAXTextAreaRole
    }

    private func focusedEditor(_ hit: AXUIElement) -> Bool {
        var writable = DarwinBoolean(false)
        let field = Self.attribute(ax, kAXFocusedUIElementAttribute as CFString)
        return Self.sameField(hit, field) && target(at: nil, field: field) != nil &&
            AXUIElementIsAttributeSettable(hit, kAXSelectedTextRangeAttribute as CFString, &writable) == .success &&
            writable.boolValue
    }

    private static func range(_ value: CFTypeRef?) -> NSRange? {
        var span = CFRange()
        guard let value, CFGetTypeID(value) == AXValueGetTypeID(),
              AXValueGetValue(value as! AXValue, .cfRange, &span) else { return nil }
        return NSRange(location: span.location, length: span.length)
    }

    // Only numeric metadata crosses this boundary. Never request the
    // document string, selected text or clipboard contents.
    private static func boundary(_ field: AXUIElement, at point: CGPoint) -> TextBoundary? {
        var position = point, box = CGRect.zero
        var rangeValue: CFTypeRef?, boundsValue: CFTypeRef?
        guard let count = attribute(field, kAXNumberOfCharactersAttribute as CFString) as? Int, count > 0,
              let selected = range(attribute(field, kAXSelectedTextRangeAttribute as CFString)),
              let parameter = AXValueCreate(.cgPoint, &position),
              AXUIElementCopyParameterizedAttributeValue(field, kAXRangeForPositionParameterizedAttribute as CFString,
                                                          parameter, &rangeValue) == .success,
              let rangeValue, let glyph = range(rangeValue),
              AXUIElementCopyParameterizedAttributeValue(field, kAXBoundsForRangeParameterizedAttribute as CFString,
                                                          rangeValue, &boundsValue) == .success,
              let boundsValue, CFGetTypeID(boundsValue) == AXValueGetTypeID(),
              AXValueGetValue(boundsValue as! AXValue, .cgRect, &box) else { return nil }
        return TextBoundary(point: point, glyph: glyph, bounds: box, count: count, selected: selected)
    }

    private func select(in field: AXUIElement, from start: TextBoundary, to point: CGPoint,
                        before deadline: ContinuousClock.Instant) -> Bool {
        guard Self.sameField(field, target(at: start.point)),
              let end = Self.boundary(field, at: point),
              let span = start.selection(to: end, rechecked: Self.boundary(field, at: start.point))
        else { return refuse(.dragDestination) }
        var selection = CFRange(location: span.location, length: span.length)
        let key = kAXSelectedTextRangeAttribute as CFString
        guard let value = AXValueCreate(.cfRange, &selection),
              Self.sameField(field, target(at: point)), available, focusedEditor(field),
              Self.range(Self.attribute(field, key)) == start.selected,
              ContinuousClock.now < deadline else { return false }
        delivery = .selection
        return AXUIElementSetAttributeValue(field, key, value) == .success &&
            Self.range(Self.attribute(field, key)) == span
    }

    // A process-directed mouse event needs the actual window number and
    // AppKit's window-relative point. AX hit testing uses screen coordinates.
    static func clickEvent(_ type: NSEvent.EventType, window: CGWindowID, frame: CGRect,
                           point: CGPoint, count: Int) -> CGEvent? {
        guard window != kCGNullWindowID, frame.contains(point) else { return nil }
        let local = CGPoint(x: point.x - frame.minX, y: frame.maxY - point.y)
        return NSEvent.mouseEvent(with: type, location: local, modifierFlags: [],
                                 timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: Int(window),
                                 context: nil, eventNumber: 0, clickCount: count, pressure: 1)?.cgEvent
    }

    // A process-directed wheel event can be acknowledged without moving
    // the document. Only write the scrollbar of the actual web hit.
    struct WebScroll: Equatable {
        let web: AXUIElement
        let area: AXUIElement
        let frame: CGRect
        let change: ReadingTrial.ScrollChange
    }

    private func webScroll(_ hit: AXUIElement, at point: CGPoint, delta: Int) -> WebScroll? {
        guard let web = ReadingTrial.ancestor(hit, role: "AXWebArea"),
              let area = ReadingTrial.ancestor(hit, role: kAXScrollAreaRole),
              let frame = Self.windowFrame(area), let window = foreground?.frame,
              window.contains(frame), frame.contains(point),
              let change = ReadingTrial.change(web: web, area: area, window: front,
                                               height: frame.height, delta: delta) else { return nil }
        for element in [web, area, change.bar] {
            var pid: pid_t = 0
            guard AXUIElementGetPid(element, &pid) == .success, pid == app.processIdentifier,
                  Self.sameField(front, Self.attribute(element, kAXWindowAttribute as CFString)) else { return nil }
        }
        return WebScroll(web: web, area: area, frame: frame, change: change)
    }

    private func scrollWeb(_ hit: AXUIElement, at point: CGPoint, delta: Int,
                           before deadline: ContinuousClock.Instant) -> Bool {
        guard let scroll = webScroll(hit, at: point, delta: delta),
              let current = target(at: point), CFEqual(current, hit),
              webScroll(current, at: point, delta: delta) == scroll else { return refuse(failure ?? .elementMismatch) }
        guard available else { return false }
        guard ContinuousClock.now < deadline else { return refuse(.deadline) }
        delivery = .scrollbar
        return scroll.change.apply()
    }

    // Bind a web action to its element and page. Only links can be
    // resolved through a direct static label. Never infer actions from text.
    struct WebPress: Equatable {
        let element, web: AXUIElement
        let frame: CGRect
        let role: String
        let checked: Bool?

        static func directControl(_ role: String, desktop: Bool) -> Bool {
            desktop && (role == kAXCheckBoxRole || role == kAXButtonRole)
        }

        static func linkCandidate(role: String, parent: String?) -> Bool? {
            if role == "AXLink" { return true }
            if role != kAXStaticTextRole { return false }
            return parent.map { $0 == "AXLink" }
        }

        init?(element: AXUIElement, web: AXUIElement?, frame: CGRect, role: String,
              desktop: Bool, enabled: Bool?, value: NSNumber?) {
            guard let web else { return nil }
            if role != "AXLink" {
                guard Self.directControl(role, desktop: desktop), enabled == true else { return nil }
            }
            if role == kAXCheckBoxRole {
                guard let value, value == 0 || value == 1 else { return nil }
                checked = value == 1
            } else { checked = nil }
            self.element = element
            self.web = web
            self.frame = frame
            self.role = role
        }
    }

    private func webPress(_ hit: AXUIElement, role: String, at point: CGPoint) -> WebPress? {
        let item: AXUIElement
        if role == "AXLink", Self.attribute(hit, kAXRoleAttribute as CFString) as? String == kAXStaticTextRole {
            guard let parent = Self.attribute(hit, kAXParentAttribute as CFString),
                  CFGetTypeID(parent) == AXUIElementGetTypeID() else { return nil }
            item = parent as! AXUIElement
        } else { item = hit }
        var actions: CFArray?
        guard Self.attribute(item, kAXRoleAttribute as CFString) as? String == role,
              let web = ReadingTrial.ancestor(item, role: "AXWebArea"),
              Self.sameField(web, ReadingTrial.ancestor(hit, role: "AXWebArea")),
              let frame = Self.windowFrame(item), frame.contains(point),
              Self.windowFrame(hit)?.contains(point) == true, safeElement(item),
              AXUIElementCopyActionNames(item, &actions) == .success,
              (actions as? [String])?.contains(kAXPressAction) == true else { return nil }
        for node in [item, web] {
            var pid: pid_t = 0
            guard AXUIElementGetPid(node, &pid) == .success, pid == app.processIdentifier,
                  Self.sameField(front, Self.attribute(node, kAXWindowAttribute as CFString)) else { return nil }
        }
        let enabled = role == "AXLink" ? nil : Self.attribute(item, kAXEnabledAttribute as CFString) as? Bool
        let value = role == kAXCheckBoxRole ? Self.attribute(item, kAXValueAttribute as CFString) as? NSNumber : nil
        return WebPress(element: item, web: web, frame: frame, role: role, desktop: entireDesktop,
                        enabled: enabled, value: value)
    }

    private func pressWeb(_ hit: AXUIElement, role: String, at point: CGPoint,
                          before deadline: ContinuousClock.Instant) -> Bool {
        guard let first = webPress(hit, role: role, at: point) else { return refuse(failure ?? .elementMismatch) }
        #if DEBUG
        clickTarget?.region = .web
        #endif
        guard AXUIElementSetMessagingTimeout(first.element, 0.1) == .success,
              let current = target(at: point), CFEqual(current, hit),
              webPress(current, role: role, at: point) == first else { return refuse(failure ?? .elementMismatch) }
        guard available else { return false }
        guard ContinuousClock.now < deadline else { return refuse(.deadline) }
        delivery = .press
        return AXUIElementPerformAction(first.element, kAXPressAction as CFString) == .success
    }

    // Safari can return a static label for the point above its native
    // address field. Bind only the one overlapping field in the same group.
    static let addressID = "WEB_BROWSER_ADDRESS_AND_SEARCH_FIELD"

    enum SafariRegion: Equatable {
        case web, window, toolbar([AXUIElement])

        var isToolbar: Bool {
            if case .toolbar = self { return true }
            return false
        }
    }

    // Stop at the first web boundary. Only a positive walk to the pinned
    // window can identify ordinary native controls outside the toolbar.
    static func safariRegion(_ hit: AXUIElement, front: AXUIElement,
                             read: (AXUIElement, CFString) -> CFTypeRef? = DesktopInput.attribute) -> SafariRegion? {
        var item = hit
        var path: [AXUIElement] = []
        for _ in 0..<12 {
            guard let role = read(item, kAXRoleAttribute as CFString) as? String else { return nil }
            if role == "AXWebArea" { return .web }
            if CFEqual(item, front) { return .window }
            guard let parent = read(item, kAXParentAttribute as CFString),
                  CFGetTypeID(parent) == AXUIElementGetTypeID() else { return nil }
            if role == kAXToolbarRole { return CFEqual(parent, front) ? .toolbar(path) : nil }
            item = parent as! AXUIElement
            path.append(item)
        }
        return nil
    }

    static func ambiguousToolbarContainer(_ role: String, inToolbar: @autoclosure () -> Bool?) -> Bool {
        if role == kAXToolbarRole { return true }
        guard [kAXGroupRole, kAXRadioGroupRole, "AXSegmentedControl"].contains(role) else { return false }
        return inToolbar() != false
    }

    struct ToolbarButton: Equatable {
        let hit: AXUIElement
        let path: [AXUIElement]
        let identifier: String
        let frame: CGRect

        // A toolbar action can navigate before Safari replies. Give that
        // single press more than the lookup budget, never a second press.
        static func replyTimeout(remaining: Duration) -> Float? {
            guard remaining >= .milliseconds(1) else { return nil }
            let ms = min(remaining, .milliseconds(300)) / .milliseconds(1)
            return Float(ms.rounded(.down)) / 1000
        }

        init?(hit: AXUIElement, path: [AXUIElement], identifier: String?, enabled: Bool?,
              actions: [String]?, frame: CGRect?, point: CGPoint) {
            guard !path.isEmpty, let identifier, !identifier.isEmpty, enabled == true,
                  actions?.contains(kAXPressAction) == true, let frame, frame.contains(point)
            else { return nil }
            self.hit = hit
            self.path = path
            self.identifier = identifier
            self.frame = frame
        }
    }

    private func toolbarButton(_ hit: AXUIElement, path: [AXUIElement], at point: CGPoint) -> ToolbarButton? {
        var actions: CFArray?
        guard Self.attribute(hit, kAXRoleAttribute as CFString) as? String == kAXButtonRole,
              AXUIElementCopyActionNames(hit, &actions) == .success else { return nil }
        return ToolbarButton(hit: hit, path: path,
            identifier: Self.attribute(hit, kAXIdentifierAttribute as CFString) as? String,
            enabled: Self.attribute(hit, kAXEnabledAttribute as CFString) as? Bool,
            actions: actions as? [String], frame: Self.windowFrame(hit), point: point)
    }

    private func pressToolbarButton(_ hit: AXUIElement, path: [AXUIElement], at point: CGPoint,
                                    before deadline: ContinuousClock.Instant) -> Bool {
        guard let initial = toolbarButton(hit, path: path, at: point),
              AXUIElementSetMessagingTimeout(hit, 0.1) == .success,
              let current = target(at: point), CFEqual(current, hit),
              case .toolbar(let ancestry)? = Self.safariRegion(current, front: front),
              toolbarButton(current, path: ancestry, at: point) == initial
        else { return refuse(failure ?? .buttonSetup) }
        guard available, entireDesktop else { return false }
        guard let timeout = ToolbarButton.replyTimeout(remaining: ContinuousClock.now.duration(to: deadline))
        else { return refuse(.deadline) }
        guard AXUIElementSetMessagingTimeout(hit, timeout) == .success else { return refuse(.buttonSetup) }
        guard ContinuousClock.now < deadline else { return refuse(.deadline) }
        delivery = .press
        let reply = AXUIElementPerformAction(hit, kAXPressAction as CFString)
        return reply == .success || refuse(reply == .cannotComplete ? .buttonUnconfirmed : .buttonPress)
    }

    static func fieldRoute(role: String, inToolbar: @autoclosure () -> Bool?,
                           hit: AXUIElement, focused: @autoclosure () -> CFTypeRef?,
                           miss: (ElementCheck) -> Void = { _ in }) -> Delivery? {
        guard role == kAXStaticTextRole || role == kAXTextFieldRole else { return .posted }
        guard let toolbar = inToolbar() else { miss(.fieldRegion); return nil }
        guard toolbar else { return .posted }
        guard let current = focused(), CFGetTypeID(current) == AXUIElementGetTypeID()
        else { miss(.fieldFocus); return nil }
        return role == kAXTextFieldRole && CFEqual(hit, current) ? .posted : .focus
    }

    static func matchesPresentation(_ role: String?, hit: AXUIElement, field: AXUIElement) -> Bool {
        role == kAXStaticTextRole || (role == kAXTextFieldRole && CFEqual(hit, field))
    }

    static func sameField(_ hit: AXUIElement, _ candidate: CFTypeRef?) -> Bool {
        guard let candidate, CFGetTypeID(candidate) == AXUIElementGetTypeID() else { return false }
        return CFEqual(hit, candidate)
    }

    private var nativeSafari: Bool {
        guard foreground != nil, trial == nil, document == nil, app.bundleIdentifier == "com.apple.Safari",
              let path = app.bundleURL?.path else { return false }
        return path == "/Applications/Safari.app" || path.hasPrefix("/System/") && path.hasSuffix("/Safari.app")
    }

    private func toolbarGroup(_ item: AXUIElement, original: Bool = false) -> AXUIElement? {
        func parent(_ child: AXUIElement, role: String) -> AXUIElement? {
            guard let value = Self.attribute(child, kAXParentAttribute as CFString),
                  CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
            let element = value as! AXUIElement
            let actual = Self.attribute(element, kAXRoleAttribute as CFString) as? String
            #if DEBUG
            if original, actual == "AXWebArea" { clickTarget?.region = .web }
            #endif
            return actual == role ? element : nil
        }
        guard let group = parent(item, role: kAXGroupRole) else { elementFailed(.addressGroup); return nil }
        guard let bar = parent(group, role: kAXToolbarRole) else { elementFailed(.addressToolbar); return nil }
        guard Self.sameField(front, Self.attribute(bar, kAXParentAttribute as CFString))
        else { elementFailed(.toolbarWindow); return nil }
        #if DEBUG
        if original { clickTarget?.region = .toolbar }
        #endif
        return group
    }

    static func addressType(identifier: String?, status: AXError, subrole: String?) -> Bool {
        guard identifier == addressID else { return false }
        switch status {
        case .success: return subrole?.isEmpty == false && subrole != kAXSecureTextFieldSubrole
        case .attributeUnsupported, .noValue: return subrole == nil
        default: return false
        }
    }

    private func nativeAddress(_ field: AXUIElement, original: Bool = false) -> Bool {
        var pid: pid_t = 0
        guard nativeSafari else { return elementFailed(.addressApp) }
        guard AXUIElementGetPid(field, &pid) == .success, pid == app.processIdentifier else { return elementFailed(.addressOwner) }
        guard Self.attribute(field, kAXRoleAttribute as CFString) as? String == kAXTextFieldRole
        else { return elementFailed(.addressRole) }
        guard Self.sameField(front, Self.attribute(field, kAXWindowAttribute as CFString))
        else { return elementFailed(.addressWindow) }
        guard toolbarGroup(field, original: original) != nil else { return false }
        var subrole: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(field, kAXSubroleAttribute as CFString, &subrole)
        let identifier = Self.attribute(field, kAXIdentifierAttribute as CFString) as? String
        guard Self.addressType(identifier: identifier, status: status, subrole: subrole as? String)
        else { return elementFailed(identifier == Self.addressID ? .addressSubrole : .addressIdentifier) }
        #if DEBUG
        clickTarget?.verifiedAddress(original: original)
        #endif
        return true
    }

    static func uniqueCover(_ frames: [CGRect?], at point: CGPoint) -> Int? {
        var index: Int?
        for (i, frame) in frames.enumerated() {
            guard let frame else { return nil }
            if frame.contains(point) {
                guard index == nil else { return nil }
                index = i
            }
        }
        return index
    }

    private func fieldUnderLabel(_ hit: AXUIElement, at point: CGPoint) -> AXUIElement? {
        guard Self.windowFrame(hit)?.contains(point) == true, let group = toolbarGroup(hit),
              let children = Self.attribute(group, kAXChildrenAttribute as CFString) as? [AXUIElement],
              children.count <= 16, let index = Self.uniqueCover(children.map(Self.windowFrame), at: point)
        else { elementFailed(.fieldCover); return nil }
        let field = children[index]
        guard Self.matchesPresentation(Self.attribute(hit, kAXRoleAttribute as CFString) as? String,
                                       hit: hit, field: field) else { elementFailed(.fieldPresentation); return nil }
        guard nativeAddress(field), Self.sameField(group, toolbarGroup(field))
        else { elementFailed(.focusIdentity); return nil }
        return field
    }

    private func focusField(_ hit: AXUIElement, at point: CGPoint, before deadline: ContinuousClock.Instant) -> Bool {
        let key = kAXFocusedAttribute as CFString
        var writable = DarwinBoolean(false)
        func rejected(_ reason: ElementCheck) -> Bool {
            elementFailed(reason)
            return refuse(failure ?? .unsafeElement)
        }
        guard let field = fieldUnderLabel(hit, at: point) else { return rejected(.fieldCover) }
        #if DEBUG
        // The first presentation has now been bound to one native field in its group.
        clickTarget?.verifiedAddress(original: true)
        #endif
        guard let frame = Self.windowFrame(field) else { return rejected(.focusFrame) }
        guard AXUIElementSetMessagingTimeout(field, 0.1) == .success else { return rejected(.focusTimeout) }
        guard AXUIElementIsAttributeSettable(field, key, &writable) == .success, writable.boolValue
        else { return rejected(.focusWritable) }
        guard target(at: nil, field: field) != nil else { return rejected(.focusTarget) }
        guard Self.sameField(hit, target(at: point)) else { return rejected(.focusHit) }
        guard Self.sameField(field, fieldUnderLabel(hit, at: point)) else { return rejected(.focusIdentity) }
        guard Self.windowFrame(field) == frame else { return rejected(.focusGeometry) }
        guard available else { return false }
        guard ContinuousClock.now < deadline else { return refuse(.deadline) }
        delivery = .focus
        guard AXUIElementSetAttributeValue(field, key, kCFBooleanTrue) == .success,
              let focused = Self.attribute(ax, kAXFocusedUIElementAttribute as CFString),
              Self.sameField(field, focused), nativeAddress(field),
              target(at: nil, field: focused) != nil else { return refuse(.focus) }
        return available
    }

    private var nativeFinder: Bool {
        app.bundleIdentifier == "com.apple.finder" && app.bundleURL?.path == "/System/Library/CoreServices/Finder.app"
    }

    static func permitsListKey(_ action: RemoteAction, desktop: Bool, finder: Bool,
                               role: String?, id: String?, original: AXUIElement, focused: AXUIElement) -> Bool {
        action == .key(.selectAll) && desktop && finder && role == kAXOutlineRole &&
            id == "ListView" && CFEqual(original, focused)
    }

    // Keep the Finder shortcut separate from editable field validation.
    private func permitsFinderKey(_ action: RemoteAction, original: AXUIElement, focused: AXUIElement) -> Bool {
        var pid: pid_t = 0
        guard foreground != nil, entireDesktop, nativeFinder, action == .key(.selectAll),
              AXUIElementGetPid(focused, &pid) == .success, pid == app.processIdentifier,
              Self.sameField(front, Self.attribute(focused, kAXWindowAttribute as CFString)),
              safeElement(focused) else { return false }
        return Self.permitsListKey(action, desktop: entireDesktop, finder: nativeFinder,
                                   role: Self.attribute(focused, kAXRoleAttribute as CFString) as? String,
                                   id: Self.attribute(focused, kAXIdentifierAttribute as CFString) as? String,
                                   original: original, focused: focused)
    }

    // Finder can ignore process-directed clicks in the empty part of a name
    // cell. Select the actual row, without opening it or reading file names.
    struct ListHit: Equatable {
        let row, outline: AXUIElement
        let frame: CGRect
        let selected: [AXUIElement]
        let expanded: Bool?

        init?(row: AXUIElement, outline: AXUIElement, id: String?, frame: CGRect?, point: CGPoint,
              selected: [AXUIElement]?, disclosure: Bool, expanded: Bool?) {
            guard id == "ListView", let frame, frame.contains(point), let selected,
                  !disclosure || expanded != nil else { return nil }
            self.row = row
            self.outline = outline
            self.frame = frame
            self.selected = selected
            self.expanded = disclosure ? expanded : nil
        }

        func confirmed(selected current: [AXUIElement]?, expanded after: Bool?) -> Bool {
            if let expanded { return current == selected && after == !expanded }
            return current == [row]
        }
    }

    private enum FinderHit: Equatable {
        case other, list(ListHit)
    }

    private func listHit(_ hit: AXUIElement, disclosure: Bool, at point: CGPoint) -> FinderHit? {
        func parent(_ child: AXUIElement, _ role: String? = nil) -> AXUIElement? {
            guard let raw = Self.attribute(child, kAXParentAttribute as CFString),
                  CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
            let node = raw as! AXUIElement
            var owner: pid_t = 0
            guard AXUIElementGetPid(node, &owner) == .success, owner == app.processIdentifier,
                  role == nil || Self.attribute(node, kAXRoleAttribute as CFString) as? String == role,
                  Self.sameField(front, Self.attribute(node, kAXWindowAttribute as CFString))
            else { return nil }
            return node
        }
        let expected = disclosure ? kAXDisclosureTriangleRole : kAXCellRole
        guard Self.attribute(hit, kAXRoleAttribute as CFString) as? String == expected,
              Self.windowFrame(hit)?.contains(point) == true,
              let cell = disclosure ? parent(hit, kAXCellRole) : hit,
              let row = parent(cell, kAXRowRole), let outline = parent(row),
              let role = Self.attribute(outline, kAXRoleAttribute as CFString) as? String else { return nil }
        guard role == kAXOutlineRole else { return .other }
        guard let id = Self.attribute(outline, kAXIdentifierAttribute as CFString) as? String, !id.isEmpty
        else { return nil }
        guard id == "ListView" else { return .other }
        return ListHit(row: row, outline: outline, id: id,
                       frame: Self.windowFrame(row), point: point,
                       selected: Self.attribute(outline, kAXSelectedRowsAttribute as CFString) as? [AXUIElement],
                       disclosure: disclosure,
                       expanded: Self.attribute(row, kAXDisclosingAttribute as CFString) as? Bool).map(FinderHit.list)
    }

    private func clickList(_ first: ListHit, hit: AXUIElement, at point: CGPoint,
                           before deadline: ContinuousClock.Instant) -> Bool {
        let disclosure = first.expanded != nil
        let item = disclosure ? first.row : first.outline
        let key = (disclosure ? kAXDisclosingAttribute : kAXSelectedRowsAttribute) as CFString
        var writable = DarwinBoolean(false)
        guard AXUIElementSetMessagingTimeout(item, 0.1) == .success,
              AXUIElementIsAttributeSettable(item, key, &writable) == .success, writable.boolValue
        else { return refuse(.listTarget) }
        let value: CFTypeRef
        if let open = first.expanded { value = open ? kCFBooleanFalse : kCFBooleanTrue }
        else { value = [first.row] as CFArray }
        guard Self.sameField(hit, target(at: point)),
              listHit(hit, disclosure: disclosure, at: point) == .list(first) else { return refuse(failure ?? .listChanged) }
        guard available, entireDesktop else { return false }
        guard ContinuousClock.now < deadline else { return refuse(.deadline) }
        delivery = .selection
        guard AXUIElementSetAttributeValue(item, key, value) == .success else { return refuse(.listWrite) }
        let rows = Self.attribute(first.outline, kAXSelectedRowsAttribute as CFString) as? [AXUIElement]
        let open = Self.attribute(first.row, kAXDisclosingAttribute as CFString) as? Bool
        return first.confirmed(selected: rows, expanded: open) || refuse(.listUnconfirmed)
    }

    // Complete each down/up pair synchronously. Recheck the exact hit
    // before a second click, since the first may have changed the window.
    private func click(_ mode: ClickMode, at point: CGPoint, hit: AXUIElement,
                       before deadline: ContinuousClock.Instant) -> Bool {
        let right = mode == .secondary
        guard let number = foreground?.window ?? window else { return false }
        if entireDesktop, foreground != nil, mode == .single, nativeFinder {
            guard let role = Self.attribute(hit, kAXRoleAttribute as CFString) as? String else { return refuse(.unsafeElement) }
            if role == kAXCellRole || role == kAXDisclosureTriangleRole {
                guard let route = listHit(hit, disclosure: role == kAXDisclosureTriangleRole, at: point)
                else { return refuse(.listTarget) }
                if case .list(let first) = route { return clickList(first, hit: hit, at: point, before: deadline) }
            }
        }
        var windowControl: String?
        if nativeSafari, mode == .single {
            func region() -> SafariRegion? {
                let result = Self.safariRegion(hit, front: front)
                #if DEBUG
                switch result {
                case .toolbar: clickTarget?.region = .toolbar
                case .web: clickTarget?.region = .web
                case .window: clickTarget?.region = .window
                case nil: clickTarget?.region = .unknown
                }
                #endif
                return result
            }
            guard let role = Self.attribute(hit, kAXRoleAttribute as CFString) as? String
            else { elementFailed(.clickRole); return refuse(.unsafeElement) }
            if entireDesktop && Self.ambiguousToolbarContainer(role, inToolbar: region()?.isToolbar) {
                return refuse(.notButton)
            }
            if WebPress.directControl(role, desktop: entireDesktop) {
                switch region() {
                case .web: return pressWeb(hit, role: role, at: point, before: deadline)
                case .toolbar(let path) where role == kAXButtonRole:
                    return pressToolbarButton(hit, path: path, at: point, before: deadline)
                case .window: windowControl = role
                default: return refuse(.buttonSetup)
                }
            }
            var parentRole: String?
            if role == kAXStaticTextRole, let parent = Self.attribute(hit, kAXParentAttribute as CFString),
               CFGetTypeID(parent) == AXUIElementGetTypeID() {
                parentRole = Self.attribute(parent as! AXUIElement, kAXRoleAttribute as CFString) as? String
            }
            guard let link = WebPress.linkCandidate(role: role, parent: parentRole)
            else { elementFailed(.linkParent); return refuse(.unsafeElement) }
            if link { return pressWeb(hit, role: "AXLink", at: point, before: deadline) }
            guard let route = Self.fieldRoute(role: role, inToolbar: region()?.isToolbar, hit: hit,
                                              focused: Self.attribute(ax, kAXFocusedUIElementAttribute as CFString),
                                              miss: { self.elementFailed($0) })
            else { return refuse(.unsafeElement) }
            if route == .focus { return focusField(hit, at: point, before: deadline) }
        }
        let frame = foreground?.frame ?? bounds
        for count in 1...mode.count {
            if mode != .single {
                guard let focused = Self.attribute(ax, kAXFocusedUIElementAttribute as CFString),
                      let editor = target(at: nil, field: focused), CFEqual(hit, editor) else { return false }
            }
            guard let down = Self.clickEvent(right ? .rightMouseDown : .leftMouseDown, window: number,
                                            frame: frame, point: point, count: count),
                  let up = Self.clickEvent(right ? .rightMouseUp : .leftMouseUp, window: number,
                                          frame: frame, point: point, count: count),
                  let current = target(at: point), CFEqual(current, hit) else { return false }
            if let windowControl {
                guard Self.attribute(current, kAXRoleAttribute as CFString) as? String == windowControl,
                      Self.safariRegion(current, front: front) == .window else { return refuse(.elementMismatch) }
            }
            guard available, ContinuousClock.now < deadline else { return false }
            post(down, to: app.processIdentifier)
            post(up, to: app.processIdentifier)
        }
        return true
    }

    static func matchesCommand(_ action: RemoteAction, character: String?, flags: CGEventFlags) -> Bool {
        if case .key(.redo) = action {
            return flags == [.maskCommand, .maskShift] && character == "z"
        }
        guard flags == .maskCommand else { return false }
        switch action {
        case .key(.selectAll): return character == "a"
        case .key(.undo): return character == "z"
        case .key(.cut): return character == "x"
        case .key(.copy): return character == "c"
        case .key(.paste): return character == "v"
        default: return false
        }
    }

    static func keystroke(_ action: RemoteAction) -> (CGKeyCode, CGEventFlags)? {
        switch action {
        case .text: return (CGKeyCode(kVK_ANSI_A), [])
        case .delete: return (CGKeyCode(kVK_Delete), [])
        case .key(.selectAll): return (CGKeyCode(kVK_ANSI_A), .maskCommand)
        case .key(.undo): return (CGKeyCode(kVK_ANSI_Z), .maskCommand)
        case .key(.redo): return (CGKeyCode(kVK_ANSI_Z), [.maskCommand, .maskShift])
        case .key(.cut): return (CGKeyCode(kVK_ANSI_X), .maskCommand)
        case .key(.copy): return (CGKeyCode(kVK_ANSI_C), .maskCommand)
        case .key(.paste): return (CGKeyCode(kVK_ANSI_V), .maskCommand)
        case .key(.enter): return (CGKeyCode(kVK_Return), [])
        case .key(.escape): return (CGKeyCode(kVK_Escape), [])
        case .key(.tab): return (CGKeyCode(kVK_Tab), [])
        case .key(.left): return (CGKeyCode(kVK_LeftArrow), [])
        case .key(.right): return (CGKeyCode(kVK_RightArrow), [])
        case .key(.up): return (CGKeyCode(kVK_UpArrow), [])
        case .key(.down): return (CGKeyCode(kVK_DownArrow), [])
        default: return nil
        }
    }
}

struct TextBoundary: Equatable {
    let point: CGPoint
    let selected: NSRange
    private let count: Int
    private let glyph: NSRange
    private let bounds: CGRect

    init?(point: CGPoint, glyph: NSRange, bounds: CGRect, count: Int, selected: NSRange) {
        func valid(_ range: NSRange) -> Bool {
            range.location >= 0 && range.location <= count && range.length >= 0 &&
                range.length <= count - range.location
        }
        guard count > 0, valid(selected), valid(glyph), glyph.length > 0,
              !bounds.isEmpty, !bounds.isInfinite, bounds.contains(point) else { return nil }
        self.point = point
        self.selected = selected
        self.count = count
        self.glyph = glyph
        self.bounds = bounds
    }

    var canStart: Bool { NSIntersectionRange(selected, glyph).length == 0 }
    var index: Int { point.x < bounds.midX ? glyph.location : NSMaxRange(glyph) }

    func selection(to end: Self, rechecked: Self?) -> NSRange? {
        guard canStart, rechecked == self, count == end.count, selected == end.selected else { return nil }
        return NSRange(location: min(index, end.index), length: abs(index - end.index))
    }
}

// A window-only stream moves with its window. Measure the displacement
// against the frame at touch-down so successive moves do not accumulate.
private extension RemoteAction {
    var startsDrag: Bool {
        if case .begin = self { return true }
        return false
    }
}

struct WindowDrag {
    enum Observation { case pending, confirmed, failed(InputFailure) }

    static func commit(before deadline: ContinuousClock.Instant,
                       now: () -> ContinuousClock.Instant = { .now },
                       pause: () -> Void = { Thread.sleep(forTimeInterval: 0.004) },
                       write: () -> Bool, observe: () -> Observation) -> InputFailure? {
        guard now() < deadline else { return .deadline }
        guard write() else { return .windowWrite }
        // The original packet and video budget also bounds readback. A
        // successful write never starts a new timer or permits another write.
        while now() < deadline {
            switch observe() {
            case .confirmed: return now() < deadline ? nil : .windowSettle
            case .failed(let reason): return reason
            case .pending:
                guard now() < deadline else { return .windowSettle }
                pause()
            }
        }
        return .windowSettle
    }

    static func local(_ point: CGPoint, in frame: CGRect, display: CGRect) -> CGPoint {
        CGPoint(x: (display.minX + point.x * display.width - frame.minX) / frame.width,
                y: (display.minY + point.y * display.height - frame.minY) / frame.height)
    }

    let frame: CGRect
    let anchor: CGPoint
    let resizing: Bool
    private let area: CGRect

    static func corner(_ unit: CGPoint, in frame: CGRect) -> Bool {
        (1...24).contains((1 - unit.x) * frame.width) && (1...24).contains((1 - unit.y) * frame.height)
    }

    static func validResize(from start: CGRect, to end: CGRect) -> Bool {
        start.origin == end.origin && start.size != end.size && end.width >= 400 && end.height >= 200 &&
            abs(end.width - start.width) <= 240 && abs(end.height - start.height) <= 160
    }

    init?(frame: CGRect, unit: CGPoint, workArea: CGRect, allowsResize: Bool = false) {
        resizing = Self.corner(unit, in: frame)
        guard !resizing || allowsResize, workArea.contains(frame), frame.width >= 400, frame.height >= 200,
              resizing || (0.58...0.70).contains(unit.x) && (5...24).contains(unit.y * frame.height) else { return nil }
        self.frame = frame
        area = workArea
        anchor = CGPoint(x: frame.minX + unit.x * frame.width, y: frame.minY + unit.y * frame.height)
    }

    static func approaches(_ destination: CGRect, from prior: CGRect, observed: CGRect) -> Bool {
        if destination.size != prior.size {
            guard destination.origin == prior.origin, observed.origin == prior.origin else { return false }
            return (min(prior.width, destination.width)...max(prior.width, destination.width)).contains(observed.width)
                && (min(prior.height, destination.height)...max(prior.height, destination.height)).contains(observed.height)
        }
        guard prior.size == observed.size, destination.size == prior.size else { return false }
        let x = min(prior.minX, destination.minX)...max(prior.minX, destination.minX)
        let y = min(prior.minY, destination.minY)...max(prior.minY, destination.minY)
        return x.contains(observed.minX) && y.contains(observed.minY)
    }

    func step(_ unit: CGPoint, workArea: CGRect, before deadline: ContinuousClock.Instant,
              now: () -> ContinuousClock.Instant = { .now },
              validate: () -> InputFailure?) -> Result<CGRect, InputFailure> {
        guard let next = destination(unit, workArea: workArea) else { return .failure(.dragDestination) }
        if let reason = validate() { return .failure(reason) }
        guard now() < deadline else { return .failure(.deadline) }
        return .success(next)
    }

    func destination(_ unit: CGPoint, workArea: CGRect) -> CGRect? {
        guard area == workArea, unit.x.isFinite, unit.y.isFinite,
              resizing || RemoteAction.move(unit).valid(dragging: true) else { return nil }
        let dx = (frame.minX + unit.x * frame.width - anchor.x).rounded()
        let dy = (frame.minY + unit.y * frame.height - anchor.y).rounded()
        if resizing {
            let size = CGSize(width: frame.width + dx, height: frame.height + dy)
            let result = CGRect(origin: frame.origin, size: size)
            guard size.width >= 400, size.height >= 200, area.contains(result),
                  result == frame || Self.validResize(from: frame, to: result) else { return nil }
            return result
        }
        let result = frame.offsetBy(dx: dx, dy: dy)
        guard abs(dx) <= 240, abs(dy) <= 160, area.contains(result) else { return nil }
        return result
    }
}
