import SwiftUI
import AVFoundation

// Keep remote keystrokes out of third-party keyboard extensions. This
// affects this app only and does not alter the device's keyboard settings.
final class ClientDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     shouldAllowExtensionPointIdentifier identifier: UIApplication.ExtensionPointIdentifier) -> Bool {
        identifier != .keyboard
    }
}

@main
struct RemoteClient: App {
    @UIApplicationDelegateAdaptor(ClientDelegate.self) private var delegate
    @StateObject private var client = ClientModel()
    @State private var report = false
    @State private var camera = "Starting camera…"
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            Group {
                if client.state == .connected, let video = client.video {
                    DesktopView(client: client, video: video)
                } else {
                    connection
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { client.resume() }
                else { client.suspend(background: phase == .background) }
            }
        }
    }

    private var connection: some View {
        VStack(spacing: 22) {
            if client.state != .scanning && client.video == nil && client.oneUseOffer == nil && client.stoppedReason == nil {
                Image(systemName: "desktopcomputer").font(.system(size: 64)).foregroundStyle(.tint)
                Text("Mac Remote").font(.largeTitle.bold())
            }
            switch client.state {
            case .unpaired:
                Text("Open Pair on your Mac, then scan its code.")
                Button("Scan") {
                    camera = "Starting camera…"
                    client.scan()
                }.buttonStyle(.borderedProminent).accessibilityIdentifier("scan")
            case .scanning:
                Text(camera).accessibilityIdentifier(camera == "Camera ready" ? "cameraReady" : "cameraStatus")
                Scanner(status: $camera, detected: client.detected)
                Button("Cancel", action: client.restore).accessibilityIdentifier("cancelScanner")
            case .connecting:
                ProgressView("Connecting to Mac…").accessibilityIdentifier("connecting")
                Button("Cancel", action: client.restore)
            case .verifying(let code):
                Text("Check this number on your Mac")
                Text(code).font(.system(size: 48, weight: .medium, design: .monospaced))
                    .accessibilityIdentifier("verification")
                Text("Choose Allow on your Mac only if both match.")
                Button("Cancel", action: client.restore)
            case .paired:
                Text("Mac paired")
                Button("Reconnect") { client.reconnect() }.buttonStyle(.borderedProminent)
                Button("Calculator Only") { client.reconnect(only: .calculator) }
                    .accessibilityIdentifier("windowOnly")
                #if DEBUG
                Button("Reading Trial Only") { client.reconnect(only: .reading) }
                    .accessibilityIdentifier("readingOnly")
                #endif
                Button("TextEdit Only") { client.reconnect(only: .textEdit) }
                    .accessibilityIdentifier("textEditOnly")
            case .connected:
                Text("Mac connected").accessibilityIdentifier("authenticated")
                if client.switching {
                    Text("Switching windows…")
                } else if client.startingView {
                    ProgressView("Starting the approved view…")
                } else {
                    Text("Sharing is off").accessibilityIdentifier("viewOff")
                    if let reason = client.stoppedReason {
                        Text(reason.explanation).accessibilityIdentifier("sharingEndedReason")
                        Text("Disconnect, choose Prepare One Use on the Mac, then reconnect.").font(.footnote)
                    }
                    if let offer = client.oneUseOffer, case .view = offer {
                        Button("Start Viewing") { client.redeem(offer) }
                            .buttonStyle(.borderedProminent)
                        Text("One use of the entire main display.").font(.footnote)
                    }
                }
                Button("Disconnect", action: client.restore)
            case .error(let message):
                Text(message)
                Button("Back", action: client.restore)
            }
            #if DEBUG
            if client.history.hasReport && !client.switching {
                Button("Control report") { report = true }
                    .sheet(isPresented: $report) {
                        ScrollView {
                            Text(client.history.report).font(.caption.monospaced()).accessibilityIdentifier("controlReport")
                        }.padding()
                        HStack {
                            Button("Clear report") { client.clearReport(); report = false }
                            Button("Done") { report = false }
                        }.padding()
                    }
            }
            #endif
            if client.trust != nil && client.state != .connected && client.state != .connecting {
                Button("Forget Mac", role: .destructive, action: client.forget)
            }
        }
        .controlSize(.large).padding().multilineTextAlignment(.center)
    }
}

private struct DesktopView: View {
    @ObservedObject var client: ClientModel
    let video: AVSampleBufferDisplayLayer
    @State private var showingControls = false
    @State private var trackpad = false
    @FocusState private var editing: Bool
    @State private var draft = ""
    @State private var typing = false
    @State private var fitRequest = 0

    private func keys(_ list: [EditorKey], grant: UUID) -> some View {
        ForEach(list, id: \.self) { key in
            Button(key.rawValue) {
                guard client.grant == grant else { return }
                client.send(.key(key))
                closePanel()
            }
        }
    }

    var body: some View {
        let grant = client.grant
        ZStack(alignment: .bottom) {
            StreamSurface(video: video, size: client.contentSize, grant: grant, mode: client.inputMode,
                          resetClick: client.resetClick, fitRequest: fitRequest,
                          touchRevision: client.touchRevision, trackpad: trackpad, blocked: showingControls || typing,
                          registerIdle: { client.idleSurface = $0 },
                          registerFlush: { client.finishTouches = $0 },
                          gestureStart: client.gestureStart, record: client.record,
                          send: client.inputHandler,
                          sendScroll: client.sendScroll)
                .background(.black)
                .ignoresSafeArea()
                .accessibilityElement().accessibilityIdentifier("streamSurface")

            VStack(alignment: .trailing) {
                status
                Spacer(minLength: 0)
                if !showingControls && !typing {
                    Button { showingControls = true } label: {
                        Image(systemName: "chevron.up")
                            .font(.headline.bold()).frame(width: 54, height: 44)
                            .background(.ultraThinMaterial, in: Capsule())
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Controls")
                    .accessibilityHint("Tap or swipe up for input options and Disconnect")
                    .simultaneousGesture(DragGesture(minimumDistance: 10).onEnded { drag in
                        if drag.translation.height < -12 { showingControls = true }
                    })
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(8)

            if showingControls || typing {
                Color.black.opacity(0.22).ignoresSafeArea()
                    .onTapGesture { closePanel() }
                if typing, let grant {
                    keyboard(grant)
                } else {
                    controls(grant)
                        .transition(.move(edge: .bottom))
                }
            }
        }
        .animation(showingControls ? .easeOut(duration: 0.18) : nil, value: showingControls)
        .preferredColorScheme(.dark)
        .statusBarHidden()
        #if DEBUG
        .onChange(of: showingControls) { _, open in client.history.note(open ? .drawerOpen : .drawerClosed) }
        .onChange(of: trackpad) { _, pad in client.history.note(pad ? .trackpad : .direct) }
        .onChange(of: fitRequest) { _, _ in client.history.note(.fit) }
        #endif
        .onChange(of: client.touchRevision) { _, _ in
            closePanel()
            draft = ""
        }
        .onChange(of: client.grant) { _, _ in
            closePanel()
            draft = ""
            trackpad = false
        }
    }

    private var status: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(client.hasPicture ? "Live · " + (client.target?.rawValue ?? "") : "Waiting for video…")
                .accessibilityIdentifier(client.hasPicture ? "liveView" : "waitingView")
                #if DEBUG
                .accessibilityValue(client.inputSummary)
                #endif
            if client.grant != nil {
                if client.desktopControl {
                    Text("Entire desktop").accessibilityIdentifier("desktopControl")
                        #if DEBUG
                        .accessibilityValue(client.history.recheck ?? "")
                        #endif
                }
                Text("Control on").foregroundStyle(.orange)
                    #if DEBUG
                    .accessibilityValue("Acknowledged \(client.applied)")
                    #endif
                if client.pendingTap != nil {
                    Text("Field skipped. Tap another item.")
                        .accessibilityIdentifier("skippedField")
                } else if client.outsideTap != nil {
                    Text(client.desktopControl ? "Tap an exposed window or an available Dock app." :
                        "Outside the selected window").accessibilityIdentifier("outsideTap")
                }
            } else {
                Text("View only")
                if case .control? = client.oneUseOffer { Text("Open Controls to start desktop control.") }
                if let loss = client.controlLoss {
                    Text(loss.explanation).font(.footnote).accessibilityIdentifier("controlLoss")
                    if case .available = client.controlAsk { Text("Tap here to request control.") }
                }
            }
            if client.nextClick != .single { Text(client.nextClick.rawValue) }
        }
        .font(.caption2.weight(.semibold))
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
        .onTapGesture { showingControls = true }
        .accessibilityElement(children: .contain)
    }

    private func closePanel() {
        editing = false
        typing = false
        showingControls = false
    }

    private var gestureHelp: String {
        if trackpad { return "Slide to aim, tap to click. Pinch to zoom. Pan with two fingers." }
        switch client.inputMode {
        case .tap: return "Tap to click. Pinch to zoom, then swipe to pan."
        case .reading: return "Tap a link or swipe to scroll. Pan with two fingers."
        case .editing: return "Tap to click, hold to drag. Swipe to pan when zoomed."
        case .full: return "Tap to click, swipe to scroll, hold to drag. Pan with two fingers when zoomed."
        }
    }

    private func controls(_ grant: UUID?) -> some View {
        VStack(spacing: 12) {
            HStack {
                Button("Disconnect", role: .destructive, action: client.restore)
                Capsule()
                    .fill(.secondary)
                    .frame(width: 38, height: 5)
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 12).onEnded { drag in
                        let travel = drag.translation
                        if travel.height >= 32 && travel.height > abs(travel.width) { closePanel() }
                    })
                    .accessibilityHidden(true)
                Button("Done", action: closePanel).bold()
            }
            if grant == nil {
                if let loss = client.controlLoss { Text(loss.explanation) }
                switch client.controlAsk {
                case .available(let id):
                    Button("Request Control") { client.requestControl(id) }
                        .buttonStyle(.borderedProminent).disabled(!client.hasPicture)
                    Text("Someone at the Mac must approve.").font(.footnote)
                case .pending:
                    Text("Request sent. Waiting for Mac approval.")
                case .closed:
                    Text("Request closed. Control must be allowed on the Mac.")
                case .unavailable:
                    if let offer = client.oneUseOffer, case .control = offer {
                        Button("Start Desktop Control") {
                            client.redeem(offer)
                            closePanel()
                        }.buttonStyle(.borderedProminent)
                        Text("Control apps and switch Spaces until this session ends.").font(.footnote)
                    } else if client.oneUseViewing {
                        Text("One-use session · Viewing only").font(.footnote)
                    } else {
                        Text("Allow control on the Mac to use Direct touch or Trackpad.").font(.footnote)
                    }
                }
            }
            if let grant {
                Picker("Input", selection: $trackpad) {
                    Text("Direct touch").tag(false)
                    Text("Trackpad").tag(true)
                }
                .pickerStyle(.segmented)
                .onChange(of: trackpad) { _, _ in client.resetClick() }
                Text(client.pendingTap != nil ? "This field can’t take remote input. Tap another item." :
                    client.needsFocus ? "Select an editable field to use the keyboard." : gestureHelp)
                    .font(.footnote).foregroundStyle(.secondary)
                if let alternate = client.alternate {
                    Button("Switch to " + alternate) {
                        guard grant == client.grant, alternate == client.alternate else { return }
                        closePanel()
                        client.switchApp()
                    }
                }
            }
            HStack {
                Button("Fit") { client.resetClick(); fitRequest += 1; closePanel() }
                    .disabled(!client.hasPicture)
                if let grant, client.inputMode.edits, client.pendingTap == nil,
                   client.target == .display || client.target == .textEdit {
                    Button("Keyboard") {
                        showingControls = false
                        typing = true
                    }
                    .disabled(client.needsFocus)
                    Menu(client.nextClick.rawValue) {
                        ForEach(ClickMode.allCases, id: \.self) { mode in
                            Button(mode.rawValue) {
                                client.selectClick(mode, for: grant)
                                closePanel()
                            }
                        }
                    }
                    .accessibilityHint("Applies to the next tap. Right-click ends control.")
                    Menu("Keys") {
                        // Six rows fit on the landscape phone. Keep Arrows
                        // visible when the desktop adds the editing submenu.
                        keys(client.desktopEditing ? [.selectAll, .enter, .tab, .escape]
                             : [.selectAll, .undo, .enter, .tab, .escape], grant: grant)
                        if client.desktopEditing {
                            Menu("Edit on Mac") { keys([.undo, .redo, .cut, .copy, .paste], grant: grant) }
                        }
                        Menu("Arrows") { keys([.left, .right, .up, .down], grant: grant) }
                    }
                    .disabled(client.needsFocus)
                }
            }
            .buttonStyle(.bordered)
        }
        .padding()
        .frame(maxWidth: 490)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
        .padding(8)
    }

    private func keyboard(_ grant: UUID) -> some View {
        HStack {
            Button("Close", systemImage: "xmark", action: closePanel).labelStyle(.iconOnly)
            TextField("Plain text", text: $draft)
                .textFieldStyle(.roundedBorder).autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .focused($editing)
                .accessibilityIdentifier("remoteDraft")
            Button {
                if client.grant == grant { client.send(.delete) }
            } label: {
                Text("Delete").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            Button {
                if client.grant == grant && client.send(.text(draft)) {
                    draft = ""
                    closePanel()
                }
            } label: {
                Text("Send").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityIdentifier("sendDraft")
            .disabled(!RemoteAction.text(draft).valid(dragging: false))
        }
        .padding(.horizontal).padding(.vertical, 6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .padding(6)
        .onAppear { editing = true }
    }
}
