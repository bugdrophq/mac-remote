import SwiftUI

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

    func applicationDidFinishLaunching(_ notification: Notification) { show() }

    func show() {
        if panel.isMiniaturized { panel.deminiaturize(nil) }
        panel.orderFrontRegardless()
    }

    func windowWillClose(_ notification: Notification) {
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
                if host.controlEnabled {
                    Button("Disable Control", action: host.disableControl)
                } else if let request = host.controlRequest, AXIsProcessTrusted() {
                    GrantButton(host: host, request: request)
                }
                Button("Stop Sharing", action: host.stopSharing)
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
        Button("Allow This iPhone to Control " + request.label) {
            host.enableControl(for: request)
        }
        .accessibilityIdentifier("grantControl")
    }
}

struct PairingView: View {
    @ObservedObject var host: HostModel
    #if DEBUG && LOCAL_CALCULATOR_SETUP
    @State private var setupStatus = ""
    #endif
    @State private var confirmDisplay = false
    @State private var captureAccess = false
    @State private var inputAccess = false
    private var inputSetting: String {
        if #available(macOS 27.3, *) { return "System & App Protection Override" }
        if #available(macOS 27, *) { return "Device Control and Data Access" }
        return "Accessibility"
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
                if let target = host.sharing {
                    Label("Sharing " + target.rawValue, systemImage: "record.circle.fill").foregroundStyle(.red)
                    if host.controlEnabled {
                        Text("This iPhone can control " + target.rawValue + " until sharing ends.")
                            .foregroundStyle(.red)
                        #if DEBUG && LOCAL_CALCULATOR_SETUP
                        if host.moving { Text("Drag in progress") }
                        #endif
                        Button("Disable Control", action: host.disableControl)
                    } else {
                        Text("View only. Control is off.")
                        if let request = host.controlRequest, AXIsProcessTrusted() {
                            Text("Keep " + request.label + " in front. Control ends with this stream.")
                            GrantButton(host: host, request: request)
                        } else if target == .display && host.displayed {
                            Text("To request control, stop sharing and share again with the intended window in front.")
                        }
                    }
                    Button("Stop Sharing", action: host.stopSharing).buttonStyle(.borderedProminent)
                } else {
                    Text("Screen sharing and control are off.")
                    #if DEBUG && LOCAL_CALCULATOR_SETUP
                    if host.mouseUpOnStop { Text("Mouse release completed during Stop") }
                    if host.state == .paired && captureAccess {
                        Button("Check Local Reading Trial") {
                            guard host.state == .paired, host.sharing == nil, !host.controlEnabled,
                                  DisplayStream.unlocked, AXIsProcessTrusted() else { return }
                            setupStatus = DesktopInput.ReadingTrial.preflight()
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
                            DesktopInput.requestCalculatorFocus()
                        }
                        .accessibilityIdentifier("bringCalculatorForward")
                    }
                    #endif
                    if host.state == .connected || !captureAccess {
                        if captureAccess {
                            if host.restriction == .reading {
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
                            if host.restriction == nil {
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
                Button("Revoke pairing", role: .destructive, action: host.revoke)
            }
        }
        .onAppear {
            captureAccess = CGPreflightScreenCaptureAccess()
            inputAccess = AXIsProcessTrusted()
        }
        .onChange(of: host.state) { _, _ in
            inputAccess = AXIsProcessTrusted()
            confirmDisplay = false
            captureAccess = CGPreflightScreenCaptureAccess()
        }
        .confirmationDialog("Share everything visible on the main display?", isPresented: $confirmDisplay) {
            Button("Share Entire Main Display") { host.startSharing(DisplayStream(.display)) }
            Button("Cancel", role: .cancel) {}
        }
        .controlSize(.large)
        .frame(width: 580, height: 700)
    }
}
