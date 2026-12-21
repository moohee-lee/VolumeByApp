import CryptoKit
import XCTest

@testable import VolumeByApp

final class BridgeTests: XCTestCase {
    func testUnpackedExtensionUpdatesNestedTranslationsInPlace() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let source = root.appendingPathComponent("bundled")
        let installed = root.appendingPathComponent("installed")
        let translations = "_locales/ja/messages.json"
        try manager.createDirectory(at: source.appendingPathComponent("_locales/ja"), withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }

        for title in ["接続", "ブラウザを接続"] {
            let messages = try JSONEncoder().encode(["title": ["message": title]])
            try messages.write(to: source.appendingPathComponent(translations))
            try installExtension(from: source, to: installed)
            XCTAssertEqual(try Data(contentsOf: installed.appendingPathComponent(translations)), messages)
        }
    }

    @MainActor
    func testMediaSessionAndReset() async throws {
        let suite = "MixerTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let bridge = TabBridge(defaults: defaults)
        bridge.start(port: .any)
        defer { bridge.stop() }
        for _ in 0..<100 where bridge.port == nil && bridge.error == nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        let port = try XCTUnwrap(bridge.port, bridge.error ?? "No listener")
        var request = URLRequest(url: try XCTUnwrap(URL(string: "ws://127.0.0.1:\(port.rawValue)")))
        request.setValue("chrome-extension://abcdefghijklmnopabcdefghijklmnop", forHTTPHeaderField: "Origin")
        request.timeoutInterval = 5
        let socket = URLSession.shared.webSocketTask(with: request)
        socket.resume()
        defer { socket.cancel(with: .normalClosure, reason: nil) }

        func receive() async throws -> [String: Any] {
            let message = try await socket.receive()
            guard case .string(let text) = message else { throw CocoaError(.coderInvalidValue) }
            return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        }

        let nonce = UUID().uuidString
        try await socket.send(.string(#"{"type":"hello","nonce":"\#(nonce)"}"#))
        let response = try await receive()
        let challenge = try XCTUnwrap(response["nonce"] as? String)
        let key = SymmetricKey(data: Data(bridge.pairingCode.utf8))
        func sign(_ text: String) -> String {
            Data(HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: key)).base64EncodedString()
        }
        XCTAssertEqual(response["proof"] as? String, sign("app:\(nonce):\(challenge)"))
        let proof = sign("extension:\(challenge):edge")
        try await socket.send(.string(#"{"type":"auth","browser":"edge","proof":"\#(proof)"}"#))
        let ready = try await receive()
        XCTAssertEqual(ready["type"] as? String, "ready")
        let rows =
            #"{"type":"tabs","tabs":[{"id":5,"title":"Media","playing":true},{"id":6,"title":"Media","playing":false}]}"#
        try await socket.send(.string(rows))
        try await socket.send(.string(#"{"type":"ping"}"#))
        _ = try await receive()
        let first = try XCTUnwrap(bridge.tabs.first)
        XCTAssertEqual(first.browser, .edge)
        bridge.change(first.id, to: 30)
        let change = try await receive()
        XCTAssertEqual(change["level"] as? Int, 30)
        XCTAssertEqual(change["id"] as? Int, 5)
        try await socket.send(.string(rows))
        try await socket.send(.string(#"{"type":"ping"}"#))
        _ = try await receive()
        XCTAssertEqual(bridge.tabs.map(\.level), [30, 100])
        bridge.reset()
        let reset = try await receive()
        XCTAssertEqual(reset["type"] as? String, "reset")
        XCTAssertEqual(bridge.tabs.map(\.level), [100, 100])
    }
}
