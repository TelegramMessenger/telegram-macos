import LockdownMode
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTMLBubblePolicy
import LoomAssetClient
import PlatformServices

protocol HTMLMultiplayerDemoSession: AnyObject {
    func start(state: HTMLBubbleState)
    func receive(_ action: [String: Any], state: HTMLBubbleState)
    func openLink(_ text: String, forceWatch: Bool)
}

@available(macOS 10.15, *)
final class HTMLMultiplayerDemoClient: HTMLMultiplayerDemoSession {
    private let name: String
    private let openExternalLink: (String) -> Void
    private let endpoint = URL(string: "https://voxel-clash-production.up.railway.app")!
    private let storageKey: String
    private let clientId: String
    private let session: URLSession
    private var credential: [String: String]?
    private var latest: [String: Any]?
    private weak var state: HTMLBubbleState?
    private var timer: Timer?
    private var socket: URLSessionWebSocketTask?
    private var socketGeneration = 0
    private var connection = HTMLMultiplayerConnection()
    private var loading = false
    private var pendingLink: (text: String, forceWatch: Bool)?

    init(name: String, accountKey: String, openExternalLink: @escaping (String) -> Void) {
        self.openExternalLink = openExternalLink
        self.name = HTMLMultiplayerConnection.playerName(name)
        self.storageKey = "voxelClash.v2." + accountKey
        let identityKey = "voxelClash.client." + accountKey
        let identity = UserDefaults.settings.string(forKey: identityKey) ?? UUID().uuidString
        UserDefaults.settings.set(identity, forKey: identityKey)
        self.clientId = identity
        self.credential = UserDefaults.settings.dictionary(forKey: storageKey) as? [String: String]
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        self.session = URLSession(configuration: configuration)
    }

    deinit {
        timer?.invalidate()
        socket?.cancel(with: .goingAway, reason: nil)
        session.invalidateAndCancel()
    }

    func start(state: HTMLBubbleState) {
        self.state = state
        timer?.invalidate()
        let timer = PlatformTimer.runLoop(after: 1, repeats: true) { [weak self] _ in self?.maintain() }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func maintain() {
        guard let state = state else { return }
        guard state.twidgetHost != nil else { return }
        let now = Date().timeIntervalSince1970
        if credential == nil, !loading, connection.canRetry(at: now), state.visibility?.isHTMLBubbleVisible == true {
            load("api/games", body: ["name": name, "clientId": clientId]) { [weak self] result in self?.adopt(result) }
        } else if credential != nil, socket == nil, !loading, connection.canRetry(at: now) {
            connect()
        }
        if connection.takePing(at: now) {
            write(["type": "ping"])
        }
    }

    func receive(_ input: [String: Any], state: HTMLBubbleState) {
        self.state = state
        guard let type = input["type"] as? String else { return }
        switch type {
        case "sync":
            maintain()
        case "create", "demo":
            load("api/games", body: ["name": name, "clientId": clientId, "title": "\(name)’s sky kingdom"]) { [weak self] result in self?.adopt(result) }
        case "join", "watch":
            if let link = input["url"] as? String { openLink(link, forceWatch: type == "watch") }
        case "joinClipboard":
            if let link = Platform.current.pasteboard.string(forType: .string) { openLink(link) }
        case "copyInvite", "copyWatch":
            let key = type == "copyInvite" ? "invite" : "watch"
            if let links = latest?["links"] as? [String: String], let link = links[key] {
                Platform.current.pasteboard.copy(link)
            }
        case "openWatch":
            if let links = latest?["links"] as? [String: String], let text = links["watch"], let host = endpoint.host, HTMLMultiplayerLink(text, host: host, forceWatch: true) != nil, let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                if LockdownMode.effectiveRule(for: .links, scope: .extended) == .allow {
                    Platform.current.workspace.open(url)
                } else {
                    openExternalLink(url.absoluteString)
                }
            }
        default:
            guard credential?["role"] != "spectator", socket != nil, let action = connection.send(input, id: UUID().uuidString) else { return }
            write(action)
        }
    }

    func openLink(_ text: String, forceWatch: Bool = false) {
        if loading {
            pendingLink = (text, forceWatch)
            return
        }
        guard let host = endpoint.host, let link = HTMLMultiplayerLink(text, host: host, forceWatch: forceWatch) else { return }
        if link.watching {
            load(link.path, body: nil) { [weak self] result in self?.adopt(result, watchKey: link.key) }
        } else {
            load(link.path, body: ["name": name, "clientId": clientId, "key": link.key]) { [weak self] result in self?.adopt(result) }
        }
    }

    private func load(_ path: String, body: [String: Any]?, completion: @escaping ([String: Any]) -> Void) {
        guard !loading, let url = URL(string: path, relativeTo: endpoint.appendingPathComponent("/"))?.absoluteURL else { return }
        loading = true
        var request = URLRequest(url: url)
        request.httpMethod = body == nil ? "GET" : "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body.flatMap { try? JSONSerialization.data(withJSONObject: $0) }
        session.dataTask(with: request) { [weak self] data, response, error in
            let result = error == nil ? data.flatMap(Self.readObject) : nil
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.loading = false
                defer {
                    if let link = self.pendingLink {
                        self.pendingLink = nil
                        self.openLink(link.text, forceWatch: link.forceWatch)
                    }
                }
                guard let result = result else {
                    self.connection.loadFailed(at: Date().timeIntervalSince1970)
                    return
                }
                guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                    return
                }
                completion(result)
            }
        }.resume()
    }

    private func adopt(_ result: [String: Any], watchKey: String? = nil) {
        guard let game = result["game"] as? [String: Any], let id = game["id"] as? String else { return }
        disconnect()
        var credential: [String: String] = ["id": id, "role": watchKey == nil ? "player" : "spectator"]
        if let token = result["token"] as? String { credential["token"] = token }
        if let watchKey = watchKey { credential["watch"] = watchKey }
        self.credential = credential
        UserDefaults.settings.set(credential, forKey: storageKey)
        latest = result
        latest?.removeValue(forKey: "token")
        connect()
    }

    private func connect() {
        guard socket == nil, let credential = credential, let id = credential["id"] else { return }
        var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
        components.scheme = "wss"
        components.path = "/live"
        components.queryItems = [URLQueryItem(name: "game", value: id)]
        if let watch = credential["watch"] { components.queryItems?.append(URLQueryItem(name: "watch", value: watch)) }
        guard let url = components.url else { return }
        var request = URLRequest(url: url)
        if let token = credential["token"] { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        let socket = session.webSocketTask(with: request)
        socket.maximumMessageSize = 256 * 1024
        self.socket = socket
        let generation = socketGeneration
        socket.resume()
        read(socket, generation: generation)
    }

    private func read(_ task: URLSessionWebSocketTask, generation: Int) {
        task.receive { [weak self, weak task] result in
            let value: [String: Any]?
            switch result {
            case .success(.string(let text)):
                value = Self.readObject(Data(text.utf8))
            case .success(.data(let bytes)):
                value = Self.readObject(bytes)
            default:
                value = nil
            }
            DispatchQueue.main.async {
                guard let self = self, let task = task, generation == self.socketGeneration, self.socket === task else { return }
                switch result {
                case .success:
                    if let value = value { self.handle(value) }
                    self.read(task, generation: generation)
                case .failure:
                    self.socket = nil
                    self.connection.readFailed(at: Date().timeIntervalSince1970)
                }
            }
        }
    }

    private static func readObject(_ data: Data) -> [String: Any]? {
        let value = try? LoomAssetClient.shared.value(data, operation: .widgetCallback)
        return value?.foundationObject as? [String: Any]
    }

    private func handle(_ value: [String: Any]) {
        if value["type"] as? String == "state" { latest = value }
        for action in connection.receive(value) { write(action) }
    }

    private func write(_ object: [String: Any]) {
        guard let socket = socket, let data = try? JSONSerialization.data(withJSONObject: object), let text = String(data: data, encoding: .utf8) else { return }
        let generation = socketGeneration
        socket.send(.string(text)) { [weak self] error in
            guard error != nil else { return }
            DispatchQueue.main.async {
                guard let self = self, generation == self.socketGeneration else { return }
                self.socket?.cancel(with: .goingAway, reason: nil)
                self.socket = nil
                self.connection.writeFailed(at: Date().timeIntervalSince1970)
            }
        }
    }

    private func disconnect() {
        socketGeneration += 1
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        connection.reset()
    }
}
