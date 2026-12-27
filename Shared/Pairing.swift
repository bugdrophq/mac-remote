import Foundation
import CryptoKit
import Network

struct Invitation: Equatable {
    let address: String
    let secret: Data
    let expires: Date
    private var claimed = false

    func canApprove(now: Date = Date()) -> Bool { claimed && now < expires }

    init(address: String, now: Date = Date()) {
        self.address = address
        secret = Self.randomKey()
        expires = Date(timeIntervalSince1970: floor(now.timeIntervalSince1970) + 90)
    }

    static func randomKey() -> Data {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    private init(address: String, secret: Data, expires: Date) {
        self.address = address
        self.secret = secret
        self.expires = expires
    }

    var payload: String {
        "mr1|\(address)|\(Int(expires.timeIntervalSince1970))|\(secret.base64EncodedString())"
    }

    static func parse(_ value: String, now: Date = Date()) -> Invitation? {
        let fields = value.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard fields.count == 4, fields[0] == "mr1", LAN.isPrivate(fields[1]),
              let timestamp = Int(fields[2]), let secret = Data(base64Encoded: fields[3]),
              secret.count == 32 else { return nil }
        let expires = Date(timeIntervalSince1970: Double(timestamp))
        guard expires > now, expires.timeIntervalSince(now) <= 95 else { return nil }
        return Invitation(address: fields[1], secret: secret, expires: expires)
    }

    mutating func claim(now: Date = Date()) -> Bool {
        guard !claimed, now < expires else { return false }
        claimed = true
        return true
    }
}

enum LAN {
    static let port: NWEndpoint.Port = 49171

    static func isPrivate(_ host: String) -> Bool {
        guard let ip = IPv4Address(host), !host.contains("%") else { return false }
        let bytes = ip.rawValue
        return bytes[0] == 10 || (bytes[0] == 192 && bytes[1] == 168)
            || (bytes[0] == 172 && (16...31).contains(bytes[1]))
    }

    struct Link {
        let address: String
        let mask: UInt32
        let local: UInt32

        func contains(_ host: String) -> Bool {
            var ip = in_addr()
            return LAN.isPrivate(host) && inet_pton(AF_INET, host, &ip) == 1
                && ip.s_addr != local && (ip.s_addr & mask) == (local & mask)
        }
    }

    static var links: [Link] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [] }
        defer { freeifaddrs(first) }
        var result = [Link]()
        var next = first
        while let entry = next?.pointee {
            next = entry.ifa_next
            guard String(cString: entry.ifa_name).hasPrefix("en"),
                  let addr = entry.ifa_addr, addr.pointee.sa_family == AF_INET,
                  let netmask = entry.ifa_netmask else { continue }
            let ip = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            let mask = netmask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
            let name = String(cString: inet_ntoa(ip))
            if mask != 0 && isPrivate(name) {
                result.append(Link(address: name, mask: mask, local: ip.s_addr))
            }
        }
        return result
    }
}

struct PairingNetwork {
    var links: () -> [LAN.Link] = { LAN.links }
    var listener: (String, Data) throws -> NWListener = { address, key in
        let params = Channel.parameters(key: key)
        params.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(address), port: LAN.port)
        return try NWListener(using: params)
    }
    var connect: (String, Data) -> NWConnection = { address, key in
        let params = Channel.parameters(key: key)
        params.requiredInterfaceType = .wifi
        return NWConnection(host: NWEndpoint.Host(address), port: LAN.port, using: params)
    }
}
