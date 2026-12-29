// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "RemotePair",
    platforms: [.macOS(.v14)],
    targets: [
        .target(
            name: "RemotePair", path: ".",
            exclude: ["AGENTS.md", "README.md", "ClientUITests", "MacRemote.xcodeproj",
                      "Tests", "docs", "project.yml", "Client/Scanner.swift", "Client/TouchSurface.swift",
                      "Client/RemoteClient.swift", "Host/RemoteHost.swift"],
            sources: ["Shared", "Host/HostModel.swift", "Host/DisplayStream.swift", "Host/ControlSession.swift", "Host/DesktopInput.swift", "Host/ReadingTrial.swift", "Host/VideoEncoder.swift", "Host/PairingCode.swift", "Client/ClientModel.swift"]
        ),
        .testTarget(name: "RemotePairTests", dependencies: ["RemotePair"], path: "Tests")
    ]
)
