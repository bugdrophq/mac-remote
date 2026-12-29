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
    @FocusState private var editing: Bool
    @State private var draft = ""
    @State private var typing = false
    @State private var fitRequest = 0
    @State private var camera = "Starting camera…"
    @Environment(\.scenePhase) private var scenePhase

    private func keys(_ list: [EditorKey], grant: UUID) -> some View {
        ForEach(list, id: \.self) { key in
            Button(key.rawValue) {
                guard client.grant == grant else { return }
                client.send(.key(key))
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            VStack(spacing: typing ? 6 : 22) {
                if client.state != .scanning && client.video == nil {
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
                    if !typing { Text("Mac connected").accessibilityIdentifier("authenticated") }
                    if let video = client.video {
                        let send = client.inputHandler
                        // Keep the visible keypad in place when the Mac grants control.
                        HStack {
                            Text(client.hasPicture ? "Live · " + (client.target?.rawValue ?? "") : "Waiting for video…")
                                .accessibilityIdentifier(client.hasPicture ? "liveView" : "waitingView")
                            if client.grant != nil {
                                Text("Control on").foregroundStyle(.red)
                                    #if DEBUG
                                    .accessibilityValue("Acknowledged \(client.applied)")
                                    #endif
                                if let alternate = client.alternate {
                                    Button("Switch to " + alternate) { [grant = client.grant] in
                                        if grant == client.grant { client.switchApp() }
                                    }
                                }
                                if client.target == .display || client.target == .textEdit {
                                    Button(typing ? "Hide Keyboard" : "Keyboard") { typing.toggle() }
                                }
                            }
                        }
                        if typing && client.grant != nil && (client.target == .display || client.target == .textEdit) {
                            HStack {
                                TextField("Plain text", text: $draft)
                                    .textFieldStyle(.roundedBorder).autocorrectionDisabled()
                                    .textInputAutocapitalization(.never)
                                    .focused($editing)
                                    .accessibilityIdentifier("remoteDraft")
                                Button("Send") {
                                    if send(.text(draft)) { draft = ""; editing = false; typing = false }
                                }.disabled(!RemoteAction.text(draft).valid(dragging: false))
                                Button("Delete") { _ = send(.delete) }
                            }
                        }
                        StreamSurface(video: video, size: client.contentSize, grant: client.grant,
                                      resetClick: client.resetClick, fitRequest: fitRequest, send: send,
                                      sendScroll: client.sendScroll)
                            .background(.black)
                            .accessibilityElement().accessibilityIdentifier("streamSurface")
                    } else if client.switching {
                        Text("Switching windows…")
                    } else {
                        Text("Sharing is off").accessibilityIdentifier("viewOff")
                    }
                    HStack {
                        if client.hasPicture {
                            Button("Fit") { client.resetClick(); fitRequest += 1 }
                        }
                        if let grant = client.grant, client.target == .display || client.target == .textEdit {
                            Menu(client.nextClick.rawValue) {
                                ForEach(ClickMode.allCases, id: \.self) { mode in
                                    Button(mode.rawValue) { client.selectClick(mode, for: grant) }
                                }
                            }
                            .accessibilityHint("Applies to the next tap. Right-click ends control.")
                            Menu("Keys") {
                                keys([.selectAll, .undo, .enter, .tab, .escape], grant: grant)
                                Menu("Arrows") {
                                    keys([.left, .right, .up, .down], grant: grant)
                                }
                            }
                        }
                        Button("Disconnect", action: client.restore)
                    }
                case .error(let message):
                    Text(message)
                    Button("Back", action: client.restore)
                }
                if client.trust != nil && client.state != .connected && client.state != .connecting {
                    Button("Forget Mac", role: .destructive, action: client.forget)
                }
            }
            .controlSize(.large).padding().multilineTextAlignment(.center)
            .onChange(of: client.grant) { _, _ in draft = ""; typing = false }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { client.resume() }
                else { client.suspend(background: phase == .background) }
            }
        }
    }
}
