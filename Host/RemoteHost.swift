import SwiftUI
import Combine

@main
struct RemoteHost: App {
    @NSApplicationDelegateAdaptor(HostDelegate.self) private var delegate

    var body: some Scene {
        HostMenu(host: delegate.host, show: delegate.show)
    }
}

// Clicking the host's controls must not activate the host in place of the
// window the operator is authorizing. Keep one panel for the app's lifetime.
final class HostDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let host = HostModel()
    private lazy var panel: NSPanel = {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 580, height: 700),
                            styleMask: [.titled, .closable, .miniaturizable, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.title = "Mac Remote"
        panel.identifier = PairingView.panelID
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: PairingView(host: host))
        panel.center()
        // Leave the center clear for the active app on a paired desktop.
        if host.trust != nil, let screen = panel.screen?.visibleFrame, screen.width > panel.frame.width + 40 {
            panel.setFrameOrigin(NSPoint(x: screen.maxX - panel.frame.width - 20, y: panel.frame.minY))
        }
        return panel
    }()

    private var spaces: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        show()
        // A desktop session can change Spaces without a named switch list.
        // Keep the local grant and Stop controls reachable during the switch.
        spaces = host.$destinations.combineLatest(host.$state)
            .map { !$0.isEmpty || $1 == .connected }
            .removeDuplicates().sink { [weak self] selected in
            guard let self else { return }
            if selected { panel.collectionBehavior.insert(.canJoinAllSpaces) }
            else { panel.collectionBehavior.remove(.canJoinAllSpaces) }
        }
    }

    func show() {
        if panel.isMiniaturized { panel.deminiaturize(nil) }
        panel.orderFrontRegardless()
    }

    func windowWillClose(_ notification: Notification) {
        if host.oneUse != nil { host.stopSharing() }
        if host.trust == nil { host.cancel() }
    }
}

private struct HostMenu: Scene {
    @ObservedObject var host: HostModel
    let show: () -> Void

    var body: some Scene {
        MenuBarExtra(host.sharing == nil ? "Mac Remote" : "Sharing", systemImage: host.sharing == nil ? "display" : "record.circle.fill") {
            if let sharing = host.sharing {
                Text("Sharing " + sharing.rawValue)
                if host.controlEnabled && host.oneUse == nil {
                    Button("Disable Control", action: host.disableControl)
                } else if let request = host.controlRequest, AXIsProcessTrusted() {
                    GrantButton(host: host, request: request)
                }
                Button("Stop Sharing", action: host.stopSharing)
                if let id = host.pendingRequest {
                    Text("The paired iPhone requested control.")
                    Button("Dismiss Request") { host.dismissRequest(id) }
                }
            } else if host.oneUse != nil {
                Button("Cancel One Use", action: host.stopSharing)
            }
            Button("Mac Remote…", action: show)
            Button("Quit Mac Remote") { host.shutdown(); NSApp.terminate(nil) }
        }
    }
}

private struct GrantButton: View {
    let host: HostModel
    let request: HostModel.ControlRequest

    var body: some View {
        Button(request.title) {
            host.enableControl(for: request)
        }
        .accessibilityIdentifier("grantControl")
    }
}

struct PairingView: View {
    static let panelID = NSUserInterfaceItemIdentifier("sharingPanel")
    @ObservedObject var host: HostModel
    #if DEBUG && LOCAL_CALCULATOR_SETUP
    @State private var setupStatus = ""
    #endif
    @State private var confirmDisplay = false
    @State private var reviewing: HostModel.ApprovalTarget?
    @State private var includeControl = false
    @State private var unavailable = false
    @State private var captureAccess = false
    @State private var showReport = false
    @State private var inputAccess = false
    private var inputSetting: String {
        if #available(macOS 27.3, *) { return "System & App Protection Override" }
        if #available(macOS 27, *) { return "Device Control and Data Access" }
        return "Accessibility"
    }

    @ViewBuilder private var approval: some View {
        if let target = reviewing {
            Text("Allow the paired iPhone to start viewing the entire main display once?")
                .font(.headline)
            Text("Everything visible, including notifications and private content, will be shared. Keep " +
                 target.focus.name + " in front.")
            Toggle("Also allow desktop control", isOn: $includeControl)
                .accessibilityIdentifier("includeDesktopControl")
            Text("Control lets the iPhone operate apps and switch Spaces. Start each approved action on the phone within five minutes. Using the Mac cancels access.")
            HStack {
                Button("Cancel") { reviewing = nil }
                Button(includeControl ? "Approve View and Control Once" : "Approve One View") {
                    unavailable = !host.approveOnce(target, control: includeControl)
                    reviewing = nil
                }
                .accessibilityIdentifier("approveOnce")
            }
        } else {
            Button("Prepare One Use…") {
                includeControl = false
                reviewing = host.approvalTarget()
                unavailable = reviewing == nil
            }
            if unavailable {
                Text("Keep one eligible window in front and the iPhone disconnected. Then try again.")
            }
        }
    }

    var body: some View {
        VStack(spacing: 16) {
            switch host.state {
            case .idle:
                Image(systemName: "iphone.and.arrow.forward").font(.system(size: 52))
                Text("Pair your iPhone").font(.largeTitle.bold())
                Text("Open Mac Remote on your iPhone on the same Wi-Fi.")
                Button("Pair", action: host.invite).accessibilityIdentifier("pair")
            case .chooseNetwork(let addresses):
                Text("Choose the Mac address on your iPhone’s network.")
                ForEach(addresses, id: \.self) { address in
                    Button(address) { host.choose(address) }
                }
                Button("Cancel", action: host.cancel)
            case .revocationFailed:
                Text("Access paused. Keychain deletion failed. Retry revocation before restarting.")
            case .preparing, .saving, .confirming:
                ProgressView("Connecting…")
            case .inviting(let invite):
                Text("Scan with Mac Remote").font(.title.bold())
                if let image = PairingCode.render(invite.payload) {
                    Image(decorative: image, scale: 1).interpolation(.none).resizable()
                        .frame(width: 430, height: 430)
                        .padding(48).background(.white)
                }
                Text(invite.expires, style: .timer).monospacedDigit()
                Button("Cancel", action: host.cancel)
            case .verifying(let code, _):
                Text("Pair this iPhone?").font(.largeTitle.bold())
                Text("Allow only if this number matches the iPhone in front of you.")
                Text(code).font(.system(size: 54, weight: .medium, design: .monospaced))
                    .accessibilityIdentifier("verification")
                #if DEBUG
                if let bound = host.scanBound {
                    Text("Scan and connection within " + bound.formatted(.units(allowed: [.seconds],
                        fractionalPart: .show(length: 2, rounded: .up))))
                        .font(.caption).foregroundStyle(.secondary)
                }
                #endif
                HStack {
                    Button("Cancel", action: host.cancel)
                    Button("Allow", action: host.allow).buttonStyle(.borderedProminent)
                }
            case .paired, .connected:
                Image(systemName: "iphone").font(.system(size: 52))
                Text(host.state == .connected ? "iPhone connected" : "iPhone paired").font(.title.bold())
                if let arm = host.oneUse, !host.controlEnabled, host.switchingTo == nil {
                    if host.sharing == nil || arm.allowsControl {
                        Text(arm.allowsControl ? "One use · Viewing and desktop control" : "One use · Viewing only")
                            .font(.headline)
                        HStack {
                            Text("Start on iPhone within")
                            Text(arm.expires, style: .timer).monospacedDigit()
                        }
                    }
                    if host.sharing == nil {
                        Text("Sharing is off. Keep " + arm.target.focus.name + " in front.")
                        Button("Cancel One Use", action: host.stopSharing).buttonStyle(.borderedProminent)
                    }
                }
                if let target = host.sharing {
                    Label("Sharing " + target.rawValue, systemImage: "record.circle.fill").foregroundStyle(.red)
                    if let destination = host.switchingTo {
                        Text("Switching to " + destination + ". Input paused.")
                    } else if let app = host.controlledApp {
                        if host.desktopControl { Text("Entire desktop control is on.").bold().foregroundStyle(.red) }
                        if host.recheckAllowed { Text("One same-window recovery allowed.") }
                        if !host.destinations.isEmpty {
                            Text("Switching order: " + host.destinations.map(\.name).joined(separator: " → "))
                        }
                        Text("This iPhone can control " + app + " until sharing ends.")
                            .foregroundStyle(.red)
                        #if DEBUG
                        if host.moving { Text("Drag in progress") }
                        #endif
                        if host.oneUse == nil {
                            Button("Disable Control", action: host.disableControl)
                        }
                    } else {
                        Text("View only. Control is off.")
                        if let detail = host.controlExplanation { Text(detail).font(.callout) }
                        if let request = host.controlRequest, AXIsProcessTrusted() {
                            if request.alternate != nil {
                                Text("Allow switching in the listed order until sharing ends. Only the selected window appears after each switch.")
                            } else {
                                Text("Keep " + request.label + " in front. Control ends with this stream.")
                            }
                            GrantButton(host: host, request: request)
                            if request.offersDesktop {
                                Divider()
                                Text("Allow this iPhone to open and operate apps across Spaces on the main display, including private content, until sharing ends or you disconnect.")
                                    .multilineTextAlignment(.center)
                                Button("Control Entire Desktop") { host.enableControl(for: request, desktop: true) }
                                    .accessibilityIdentifier("grantDesktop")
                                if request.offersRecheck {
                                    Text("Optional recovery clears the picture and resumes control once if a stale window reference clears and the same window is verified again.")
                                        .font(.callout).multilineTextAlignment(.center)
                                    Button("Control Entire Desktop with One Recovery") {
                                        host.enableControl(for: request, desktop: true, allowRecheck: true)
                                    }.accessibilityIdentifier("grantDesktopWithRecovery")
                                }
                            }
                        } else if host.oneUse == nil && target == .display && host.displayed {
                            Text("To request control, stop sharing and share again with the intended window in front.")
                        }
                    }
                    Button("Stop Sharing", action: host.stopSharing).buttonStyle(.borderedProminent)
                    // Reserve space below the consent buttons so they do not
                    // move under the pointer when a request arrives or expires.
                    if !host.controlEnabled {
                        let id = host.pendingRequest
                        HStack {
                            Text("The paired iPhone requested control.").bold()
                            Button("Dismiss Request") { if let id { host.dismissRequest(id) } }
                        }
                        .opacity(id == nil ? 0 : 1).disabled(id == nil).accessibilityHidden(id == nil)
                    }
                } else if host.oneUse == nil {
                    Text("Screen sharing and control are off.")
                    if host.state == .paired && inputAccess && captureAccess && host.destinations.isEmpty {
                        approval
                    }
                    if host.state == .paired && reviewing == nil && AXIsProcessTrusted() {
                        HStack {
                            if host.destinations.count < 2 {
                                Button("Add Front Window for Switching", action: host.selectAlternate)
                            }
                            if !host.destinations.isEmpty {
                                Button("Clear Selection", action: host.clearDestinations)
                            }
                        }
                    }
                    if !host.destinations.isEmpty {
                        Text("Selected " + host.destinations.map(\.name).joined(separator: " → ") +
                             ". Bring the starting app forward before sharing the main display.")
                    }
                    #if DEBUG
                    if host.mouseUpOnStop { Text("Mouse release posted when sharing ended") }
                    #endif
                    #if DEBUG && LOCAL_CALCULATOR_SETUP
                    if host.state == .paired && captureAccess {
                        if !host.destinations.isEmpty {
                            let selected = host.destinations
                            Button("Check Switch Destinations") {
                                guard host.state == .paired, host.sharing == nil, !host.controlEnabled,
                                      host.destinations == selected else { return }
                                if let unavailable = selected.first(where: { $0.soleApplication == nil }) {
                                    setupStatus = unavailable.name + " unavailable"
                                } else { setupStatus = "Destination identities verified" }
                            }
                        }
                        Button("Check Local Reading Trial") {
                            guard host.state == .paired, host.sharing == nil, !host.controlEnabled,
                                  DisplayStream.unlocked, AXIsProcessTrusted() else { return }
                            if let retained = host.destinations.compactMap(\.article).first {
                                setupStatus = retained.issue ?? "Selected reading page verified."
                            } else {
                                setupStatus = DesktopInput.ReadingTrial.preflight()
                            }
                        }
                        Button("Bring Local Reading Trial to Front") {
                            guard host.state == .paired, host.sharing == nil, !host.controlEnabled,
                                  DisplayStream.unlocked, AXIsProcessTrusted() else { return }
                            setupStatus = DesktopInput.ReadingTrial.bringTrialForward()
                                ? "Trial activation requested" : "Cannot verify existing trial"
                        }
                        Button("Open Local Reading Trial") {
                            guard host.state == .paired, host.sharing == nil, !host.controlEnabled,
                                  DisplayStream.unlocked, CGPreflightScreenCaptureAccess(),
                                  NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari").isEmpty,
                                  let page = Bundle.main.url(forResource: "trial", withExtension: "html"),
                                  let safari = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari"),
                                  safari.path == "/Applications/Safari.app" ||
                                    (safari.path.hasPrefix("/System/") && safari.lastPathComponent == "Safari.app")
                            else { setupStatus = "Reading trial unavailable"; return }
                            NSWorkspace.shared.open([page], withApplicationAt: safari, configuration: .init()) { _, error in
                                setupStatus = error == nil ? "Reading trial requested" : "Could not open reading trial"
                            }
                        }
                        Button("Bring TextEdit Setup to Front") {
                            guard host.state == .paired, host.sharing == nil, !host.controlEnabled,
                                  DisplayStream.unlocked, CGPreflightScreenCaptureAccess() else { return }
                            setupStatus = DesktopInput.requestEditorFocus()
                        }
                        Text(setupStatus)
                        if let error = host.captureError { Text(error) }
                        Button("Bring Calculator to Front") {
                            guard host.state == .paired, host.sharing == nil, !host.controlEnabled,
                                  DisplayStream.unlocked, CGPreflightScreenCaptureAccess() else { return }
                            setupStatus = DesktopInput.requestCalculatorFocus()
                        }
                        .accessibilityIdentifier("bringCalculatorForward")
                    }
                    #endif
                    if host.state == .connected || !captureAccess {
                        if captureAccess {
                            if host.restriction == nil && confirmDisplay {
                                // A modal sheet can activate this host in place
                                // of the window the owner intends to share.
                                Text("Share everything visible on the main display?")
                                HStack {
                                    Button("Cancel", role: .cancel) { confirmDisplay = false }
                                    Button("Share Entire Main Display") {
                                        guard confirmDisplay, host.restriction == nil else { return }
                                        confirmDisplay = false
                                        host.startSharing(DisplayStream(.display))
                                    }
                                }
                            } else if host.restriction == .reading {
                                #if DEBUG && LOCAL_CALCULATOR_SETUP
                                Button("Share Reading Trial Only") { host.startSharing(DisplayStream(.reading)) }
                                #else
                                Text("Reading trial unavailable in this build.")
                                #endif
                            } else if host.restriction == .textEdit {
                                Text("Keep the empty local Scratch.rtf in front.")
                                Button("Share TextEdit Only") { host.startSharing(DisplayStream(.textEdit)) }
                            } else {
                                Button("Share Calculator Only") { host.startSharing(DisplayStream(.calculator)) }
                            }
                            if host.restriction == nil && !confirmDisplay {
                                Button("Share Main Display…") { confirmDisplay = true }
                            }
                        } else {
                            Text("The Mac owner must allow screen recording before sharing.")
                            Button("Request Screen Recording Access") {
                                captureAccess = CGRequestScreenCaptureAccess()
                            }
                        }
                        if let error = host.captureError {
                            Text(error)
                        }
                    }
                }
            case .error(let error):
                Text(error)
                Button("Retry", action: host.restore)
            }
            if host.trust != nil {
                if !inputAccess && !host.controlEnabled {
                    Text("To allow control, check Mac Remote in System Settings → Privacy & Security → " + inputSetting + ".")
                        .font(.callout).multilineTextAlignment(.center)
                    Button("Check Input Access") { inputAccess = AXIsProcessTrusted() }
                }
                #if DEBUG
                if host.sharing == nil && host.history.hasReport {
                    Button("Control report") { showReport = true }
                        .popover(isPresented: $showReport) {
                            VStack {
                                ScrollView {
                                    // Keep later events accessible even when readers truncate a long text element.
                                    let lines = host.history.report.components(separatedBy: "\n")
                                    VStack(alignment: .leading, spacing: 0) {
                                        ForEach(lines.indices, id: \.self) { Text(verbatim: lines[$0]) }
                                    }.font(.caption.monospaced())
                                }
                                HStack {
                                    Button("Clear report") { host.clearReport(); showReport = false }
                                    Button("Done") { showReport = false }
                                }
                            }.padding().frame(width: 470, height: 360)
                        }
                }
                #endif
                HStack(spacing: 24) {
                    if let disconnect = host.disconnectAction {
                        Button("Disconnect iPhone", action: disconnect)
                    }
                    Button("Revoke pairing", role: .destructive, action: host.revoke)
                }
            }
        }
        .onAppear {
            captureAccess = CGPreflightScreenCaptureAccess()
            inputAccess = AXIsProcessTrusted()
        }
        .onChange(of: host.state) { _, _ in
            reviewing = nil
            includeControl = false
            unavailable = false
            inputAccess = AXIsProcessTrusted()
            confirmDisplay = false
            captureAccess = CGPreflightScreenCaptureAccess()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)) { _ in
            confirmDisplay = false
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            if (note.object as? NSWindow)?.identifier == Self.panelID { confirmDisplay = false }
        }
        .controlSize(.large)
        .frame(width: 580, height: 700)
    }
}
