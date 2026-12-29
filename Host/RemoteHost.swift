import SwiftUI

@main
struct RemoteHost: App {
    @StateObject private var host = HostModel()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("Mac Remote", id: "pair") {
            PairingView(host: host)
                .onAppear { NSApp.activate(ignoringOtherApps: true) }
                .onDisappear { if host.trust == nil { host.cancel() } }
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        MenuBarExtra("Mac Remote", systemImage: "display") {
            Button("Mac Remote…") {
                openWindow(id: "pair")
                NSApp.activate(ignoringOtherApps: true)
            }
            Button("Quit Mac Remote") { NSApp.terminate(nil) }
        }
    }
}

struct PairingView: View {
    @ObservedObject var host: HostModel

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
            case .preparing, .saving:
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
                Text("Screen sharing and control are off.")
            case .error(let error):
                Text(error)
                Button("Retry", action: host.restore)
            }
            if host.trust != nil {
                Button("Revoke pairing", role: .destructive, action: host.revoke)
            }
        }
        .controlSize(.large)
        .frame(width: 580, height: 700)
    }
}
