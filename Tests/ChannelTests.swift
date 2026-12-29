import XCTest
import Network
@testable import RemotePair

final class ChannelTests: XCTestCase {
    func testAuthenticatedRoundTripAndWrongKey() throws {
        let key = Invitation.randomKey()
        let listening = expectation(description: "listening")
        let parameters = Channel.parameters(key: key)
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        var accepted = [Channel]()
        var requests = 0
        listener.stateUpdateHandler = { state in
            if case .ready = state { listening.fulfill() }
        }
        listener.newConnectionHandler = { connection in
            let channel = Channel(connection)
            accepted.append(channel)
            channel.onMessage = { [weak channel] message in
                XCTAssertEqual(message, .ping)
                requests += 1
                channel?.send(.pong)
            }
            channel.start()
        }
        listener.start(queue: .main)
        defer {
            listener.cancel()
            for channel in accepted { channel.close() }
        }
        wait(for: [listening], timeout: 3)
        let port = try XCTUnwrap(listener.port)
        func client(_ secret: Data) -> Channel {
            let channel = Channel(NWConnection(host: "127.0.0.1", port: port, using: Channel.parameters(key: secret)))
            channel.onReady = { [weak channel] in channel?.send(.ping) }
            return channel
        }

        let denied = expectation(description: "reject stale key")
        let wrong = client(Invitation.randomKey())
        wrong.onClose = { denied.fulfill() }
        wrong.start()
        wait(for: [denied], timeout: 10)
        XCTAssertEqual(requests, 0)
        let success = expectation(description: "accepted")
        let valid = client(key)
        valid.onMessage = { message in
            XCTAssertEqual(message, .pong)
            success.fulfill()
        }
        valid.start()
        wait(for: [success], timeout: 5)
        valid.close()
        XCTAssertEqual(requests, 1)
    }
}
