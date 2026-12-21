import Combine
import CryptoKit
import Foundation
import Network

enum Browser: String, Codable {
    case chrome, edge, safari, brave, other

    var bundleID: String {
        switch self {
        case .chrome: return "com.google.Chrome"
        case .edge: return "com.microsoft.edgemac"
        case .safari: return "com.apple.Safari"
        case .brave: return "com.brave.Browser"
        case .other: return "other-browser"
        }
    }

    var name: String {
        switch self {
        case .chrome: return "Chrome"
        case .edge: return "Edge"
        case .safari: return "Safari"
        case .brave: return "Brave"
        case .other: return String(localized: "Other browser")
        }
    }
}

struct MediaTab: Identifiable, Equatable {
    struct ID: Hashable {
        let connection: UUID
        let tab: Int
    }
    let id: ID
    let browser: Browser
    let title: String
    let playing: Bool
    var level: Int
}

private struct TabInfo: Decodable {
    let id: Int
    let title: String
    let playing: Bool
}

private struct Message: Decodable {
    let type: String
    let nonce: String?
    let proof: Data?
    let browser: Browser?
    let tabs: [TabInfo]?
}

private final class Peer {
    let id = UUID()
    let connection: NWConnection
    var browser: Browser?
    var challenge: String?
    var lastSeen = Date()

    init(_ connection: NWConnection) { self.connection = connection }

    func send(_ message: [String: Any]) {
        do {
            let data = try JSONSerialization.data(withJSONObject: message)
            let frame = NWProtocolWebSocket.Metadata(opcode: .text)
            let context = NWConnection.ContentContext(identifier: "mixer", metadata: [frame])
            connection.send(
                content: data, contentContext: context, isComplete: true,
                completion: .contentProcessed { [weak self] error in
                    if error != nil { self?.connection.cancel() }
                })
        } catch {
            NSLog("VolumeByApp: \(error.localizedDescription)")
            connection.cancel()
        }
    }
}

// All callbacks and UI changes are serialized on the main queue.
final class TabBridge: ObservableObject {
    @Published private(set) var tabs: [MediaTab] = []
    @Published private(set) var connected: Set<Browser> = []
    @Published private(set) var error: String?
    private var listener: NWListener?
    private(set) var port: NWEndpoint.Port?
    private var peers: [UUID: Peer] = [:]
    private var watchdog: Timer?
    private let key: SymmetricKey
    let pairingCode: String

    init(defaults: UserDefaults = .standard) {
        let code = defaults.string(forKey: "pairingCode") ?? UUID().uuidString
        defaults.set(code, forKey: "pairingCode")
        pairingCode = code
        key = SymmetricKey(data: Data(code.utf8))
    }

    func start(port: NWEndpoint.Port = 47631) {
        stop()
        error = nil
        let options = NWProtocolWebSocket.Options()
        options.maximumMessageSize = 512 * 1024
        options.autoReplyPing = true
        options.setClientRequestHandler(.main) { _, headers in
            let origin = headers.first { $0.name.lowercased() == "origin" }?.value
            let allowed =
                origin?.hasPrefix("chrome-extension://") == true || origin?.hasPrefix("safari-web-extension://") == true
            return .init(status: allowed ? .accept : .reject, subprotocol: nil)
        }
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: port)
        parameters.defaultProtocolStack.applicationProtocols.insert(options, at: 0)
        do {
            let server = try NWListener(using: parameters)
            listener = server
            server.newConnectionHandler = { [weak self] in self?.accept($0) }
            server.stateUpdateHandler = { [weak self, weak server] state in
                guard let self, self.listener === server else { return }
                if case .ready = state { self.port = server?.port }
                if case .failed(let reason) = state { self.error = reason.localizedDescription }
            }
            server.start(queue: .main)
            watchdog = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
                guard let self else { return }
                for peer in self.peers.values
                where -peer.lastSeen.timeIntervalSinceNow > (peer.browser == nil ? 10 : 65) {
                    self.drop(peer)
                }
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func accept(_ connection: NWConnection) {
        guard peers.count < 32 else {
            connection.cancel()
            return
        }
        let peer = Peer(connection)
        peers[peer.id] = peer
        connection.stateUpdateHandler = { [weak self, weak peer] state in
            guard let self, let peer else { return }
            switch state {
            case .ready: self.receive(peer)
            case .failed, .cancelled: self.drop(peer)
            default: break
            }
        }
        connection.start(queue: .main)
    }

    private func receive(_ peer: Peer) {
        peer.connection.receiveMessage { [weak self, weak peer] data, _, _, error in
            guard let self, let peer else { return }
            guard error == nil, let data,
                let message = try? JSONDecoder().decode(Message.self, from: data),
                self.handle(message, from: peer)
            else {
                self.drop(peer)
                return
            }
            peer.lastSeen = Date()
            self.receive(peer)
        }
    }

    private func handle(_ message: Message, from peer: Peer) -> Bool {
        // Verify both endpoints before the extension sends any tab titles.
        if peer.browser == nil {
            if message.type == "hello", peer.challenge == nil, let nonce = message.nonce, UUID(uuidString: nonce) != nil
            {
                let challenge = UUID().uuidString
                peer.challenge = challenge
                let mac = HMAC<SHA256>.authenticationCode(for: Data("app:\(nonce):\(challenge)".utf8), using: key)
                peer.send(["type": "proof", "nonce": challenge, "proof": Data(mac).base64EncodedString()])
                return true
            }
            guard message.type == "auth", let browser = message.browser, let challenge = peer.challenge,
                let proof = message.proof,
                HMAC<SHA256>.isValidAuthenticationCode(
                    proof, authenticating: Data("extension:\(challenge):\(browser.rawValue)".utf8), using: key)
            else { return false }
            peer.browser = browser
            connected.insert(browser)
            peer.send(["type": "ready"])
            return true
        }
        if message.type == "ping" {
            peer.send(["type": "pong"])
            return true
        }
        guard let browser = peer.browser, message.type == "tabs", let list = message.tabs,
            list.count <= 1024, Set(list.map(\.id)).count == list.count
        else { return false }
        let old = Dictionary(uniqueKeysWithValues: tabs.map { ($0.id, $0.level) })
        let rows = list.map { info in
            let id = MediaTab.ID(connection: peer.id, tab: info.id)
            return MediaTab(
                id: id, browser: browser, title: String(info.title.prefix(160)),
                playing: info.playing, level: old[id] ?? 100)
        }
        tabs = tabs.filter { $0.id.connection != peer.id } + rows
        return true
    }

    func change(_ id: MediaTab.ID, to level: Int) {
        guard let index = tabs.firstIndex(where: { $0.id == id }), let peer = peers[id.connection] else { return }
        tabs[index].level = min(100, max(0, level))
        peer.send(["type": "level", "id": id.tab, "level": tabs[index].level])
    }

    func reset() {
        for peer in peers.values where peer.browser != nil { peer.send(["type": "reset"]) }
        for index in tabs.indices { tabs[index].level = 100 }
    }

    private func drop(_ peer: Peer) {
        peers[peer.id] = nil
        peer.connection.cancel()
        tabs.removeAll { $0.id.connection == peer.id }
        connected = Set(peers.values.compactMap(\.browser))
    }

    func stop() {
        watchdog?.invalidate()
        listener?.cancel()
        listener = nil
        port = nil
        for peer in peers.values { drop(peer) }
    }
}
