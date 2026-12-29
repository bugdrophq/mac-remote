import SwiftUI

@main
struct RemoteClient: App {
    @StateObject private var client = ClientModel()
    @State private var camera = "Starting camera…"
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            VStack(spacing: 22) {
                if client.state != .scanning {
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
                    Button("Reconnect", action: client.reconnect).buttonStyle(.borderedProminent)
                case .connected:
                    Text("Mac connected").accessibilityIdentifier("authenticated")
                    Button("Disconnect", action: client.restore)
                case .error(let message):
                    Text(message)
                    Button("Back", action: client.restore)
                }
                if client.trust != nil && client.state != .connected && client.state != .connecting {
                    Button("Forget Mac", role: .destructive, action: client.forget)
                }
            }
            .controlSize(.large).padding().multilineTextAlignment(.center)
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { client.restore() }
            }
        }
    }
}
