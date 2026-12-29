import SwiftUI
import AVFoundation

@main
struct RemoteClient: App {
    @StateObject private var client = ClientModel()
    @State private var camera = "Starting camera…"
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            VStack(spacing: 22) {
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
                    Button("Reconnect · Window Only") { client.reconnect(windowOnly: true) }
                        .accessibilityIdentifier("windowOnly")
                case .connected:
                    Text("Mac connected").accessibilityIdentifier("authenticated")
                    if let video = client.video {
                        Text(client.hasPicture ? "Live · " + (client.target?.rawValue ?? "") : "Waiting for video…")
                            .accessibilityIdentifier(client.hasPicture ? "liveView" : "waitingView")
                        StreamSurface(video: video)
                            .background(.black)
                            .accessibilityElement().accessibilityIdentifier("streamSurface")
                    } else {
                        Text("Sharing is off").accessibilityIdentifier("viewOff")
                    }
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

private struct StreamSurface: UIViewRepresentable {
    let video: AVSampleBufferDisplayLayer

    final class Surface: UIView {
        var video: AVSampleBufferDisplayLayer? {
            didSet {
                if oldValue === video { return }
                oldValue?.removeFromSuperlayer()
                if let video { layer.addSublayer(video) }
                setNeedsLayout()
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            video?.frame = bounds
            CATransaction.commit()
        }
    }

    func makeUIView(context: Context) -> Surface { Surface() }
    func updateUIView(_ view: Surface, context: Context) { view.video = video }
}
