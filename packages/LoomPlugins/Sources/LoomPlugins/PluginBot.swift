import Foundation
import LoomAssetClient
import LoomAssetWire
import LoomCore
#if canImport(CryptoKit)
import CryptoKit
#endif

public struct LoomPluginBotFailure: Error, Equatable {
    public enum Kind: String {
        case endpoint = "ENDPOINT_ERROR"
        case unauthorized = "UNAUTHORIZED"
        case network = "NETWORK"
        case denied = "DENIED"
        case limit = "LIMIT"
        case invalid = "INVALID"
    }

    public let kind: Kind
    public let message: String
    public let parameters: Value

    public init(_ kind: Kind, _ message: String, parameters: Value = .record([:])) {
        self.kind = kind
        self.message = message
        self.parameters = parameters
    }

    public var value: Value {
        .record(["type": .string(kind.rawValue), "message": .string(message), "parameters": parameters])
    }
}

public struct LoomPluginBotRequest {
    public let plugin: String
    public let version: String
    public let bot: LoomPluginManifest.Bot
    public let name: String
    public let input: LoomAssetValue
    public let payload: String
    public var timeout: TimeInterval { bot.holdsOpen(name) ? LoomPluginBot.longPollTimeout : LoomPluginBot.timeout }
}

public protocol LoomPluginBotTransport: AnyObject {
    func call(_ request: LoomPluginBotRequest, complete: @escaping (Result<Value, LoomPluginBotFailure>) -> Void) -> () -> Void
}

public enum LoomPluginBot {
    public static let concurrentCalls = 4
    public static let callsPerWindow = 20
    public static let window: TimeInterval = 10
    public static let requestBytes = 64 << 10
    public static let responseBytes = 512 << 10
    public static let timeout: TimeInterval = 15
    public static let longPollTimeout: TimeInterval = 30
    public static let longPollEndpoints = 4
    public static let initDataLifetime: TimeInterval = 50 * 60

    public static func validName(_ name: String) -> Bool {
        let bytes = Array(name.utf8)
        guard (1...64).contains(bytes.count), let first = bytes.first, !(48...57).contains(first) else { return false }
        return bytes.allSatisfy { (97...122).contains($0) || (65...90).contains($0) || (48...57).contains($0) || $0 == 95 }
    }

    public static func request(manifest: LoomPluginManifest, name: Value?, input: Value?) -> Result<LoomPluginBotRequest, LoomPluginBotFailure> {
        guard let bot = manifest.bot else { return .failure(.init(.denied, "Declare a bot in the manifest to call bot.call")) }
        guard let name = name?.asString, validName(name) else {
            return .failure(.init(.invalid, "The endpoint name is 1 to 64 letters, digits or underscores and doesn't start with a digit"))
        }
        let record: Value
        switch input ?? .null {
        case .null: record = .record([:])
        case .record: record = input ?? .record([:])
        default: return .failure(.init(.invalid, "The input of bot.call is a record"))
        }
        guard let converted = LoomAssetValue(record, limits: .json), let payload = json(converted) else {
            return .failure(.init(.invalid, "The input holds values that can't be sent as JSON"))
        }
        guard payload.utf8.count <= requestBytes - 512 else {
            return .failure(.init(.limit, "The input is larger than \(requestBytes >> 10) KiB"))
        }
        return .success(LoomPluginBotRequest(plugin: manifest.id, version: manifest.version.description, bot: bot,
                                             name: name, input: converted, payload: payload))
    }

    public static func signature(key: String, name: String, timestamp: Int, payload: String) -> String {
        let message = Array((name + "\n" + String(timestamp) + "\n" + payload).utf8)
        return hex(hmacSHA256(key: Array(key.utf8), message: message))
    }

    public static func body(_ request: LoomPluginBotRequest, timestamp: Int) -> Data? {
        let fields: [String: Any] = [
            "payload": request.payload,
            "ts": timestamp,
            "plugin": request.plugin,
            "version": request.version,
            "sig": signature(key: request.bot.key, name: request.name, timestamp: timestamp, payload: request.payload)
        ]
        guard JSONSerialization.isValidJSONObject(fields),
              let data = try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]),
              data.count <= requestBytes else { return nil }
        return data
    }

    public static func urlRequest(_ request: LoomPluginBotRequest, initData: String, timestamp: Int) -> URLRequest? {
        guard let url = URL(string: request.bot.origin + "/api/" + request.name), let body = body(request, timestamp: timestamp) else { return nil }
        var result = URLRequest(url: url)
        result.httpMethod = "POST"
        result.httpBody = body
        result.setValue("application/json", forHTTPHeaderField: "Content-Type")
        result.setValue("TMA " + Data(initData.utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        result.httpShouldHandleCookies = false
        result.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        return result
    }

    public static func initData(fromWebAppURL text: String) -> String? {
        guard let hash = text.firstIndex(of: "#") else { return nil }
        let fragment = text[text.index(after: hash)...]
        for pair in fragment.split(separator: "&") {
            guard pair.hasPrefix("tgWebAppData=") else { continue }
            let encoded = String(pair.dropFirst("tgWebAppData=".count))
            guard let decoded = encoded.removingPercentEncoding, !decoded.isEmpty, decoded.utf8.count <= 8192,
                  decoded.contains("auth_date="), decoded.contains("hash=") else { return nil }
            return decoded
        }
        return nil
    }

    public static func envelope(_ parsed: Result<LoomAssetValue, Error>, status: Int) -> Result<Value, LoomPluginBotFailure> {
        guard case let .success(.record(fields)) = parsed, case let .bool(ok)? = fields["ok"] else {
            if status == 401 { return .failure(.init(.unauthorized, "The bot refused the Telegram sign-in")) }
            return .failure(.init(.network, "The bot answered with an unexpected response (HTTP \(status))"))
        }
        if ok { return .success(fields["result"]?.loomValue ?? .null) }
        var message = "The bot couldn't complete the call"
        if case let .string(description)? = fields["description"], !description.isEmpty {
            message = String(description.prefix(400))
        }
        var parameters: Value = .record([:])
        if case .record? = fields["parameters"], let value = fields["parameters"]?.loomValue { parameters = value }
        var code: Int?
        if case let .int(value)? = fields["error_code"] { code = value }
        var type: String?
        if case let .string(value)? = fields["error_type"] { type = value }
        let unauthorized = type == "UNAUTHORIZED" || (type == nil && (code == 401 || status == 401))
        return .failure(.init(unauthorized ? .unauthorized : .endpoint, message, parameters: parameters))
    }

    static func json(_ value: LoomAssetValue) -> String? {
        let object = value.foundationObject
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func hex(_ bytes: [UInt8]) -> String {
        let digits = Array("0123456789abcdef")
        var result = ""
        result.reserveCapacity(bytes.count * 2)
        for byte in bytes {
            result.append(digits[Int(byte >> 4)])
            result.append(digits[Int(byte & 0x0f)])
        }
        return result
    }

    static func hmacSHA256(key: [UInt8], message: [UInt8]) -> [UInt8] {
        #if canImport(CryptoKit)
        if #available(macOS 10.15, *) {
            let code = HMAC<SHA256>.authenticationCode(for: Data(message), using: SymmetricKey(data: Data(key)))
            return Array(code)
        }
        #endif
        return portableHMACSHA256(key: key, message: message)
    }

    static func portableHMACSHA256(key: [UInt8], message: [UInt8]) -> [UInt8] {
        var block = key.count > 64 ? PortableSHA256.hash(key) : key
        block += [UInt8](repeating: 0, count: 64 - block.count)
        let inner = PortableSHA256.hash(block.map { $0 ^ 0x36 } + message)
        return PortableSHA256.hash(block.map { $0 ^ 0x5c } + inner)
    }
}

enum PortableSHA256 {
    private static let rounds: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
    ]

    static func hash(_ message: [UInt8]) -> [UInt8] {
        var state: [UInt32] = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]
        var data = message
        let bits = UInt64(message.count) &* 8
        data.append(0x80)
        while data.count % 64 != 56 { data.append(0) }
        for shift in stride(from: 56, through: 0, by: -8) { data.append(UInt8(truncatingIfNeeded: bits >> UInt64(shift))) }
        var words = [UInt32](repeating: 0, count: 64)
        for start in stride(from: 0, to: data.count, by: 64) {
            for index in 0..<16 {
                let offset = start + index * 4
                words[index] = UInt32(data[offset]) << 24 | UInt32(data[offset + 1]) << 16 | UInt32(data[offset + 2]) << 8 | UInt32(data[offset + 3])
            }
            for index in 16..<64 {
                let low = words[index - 15], high = words[index - 2]
                let s0 = rotate(low, 7) ^ rotate(low, 18) ^ (low >> 3)
                let s1 = rotate(high, 17) ^ rotate(high, 19) ^ (high >> 10)
                words[index] = words[index - 16] &+ s0 &+ words[index - 7] &+ s1
            }
            var a = state[0], b = state[1], c = state[2], d = state[3]
            var e = state[4], f = state[5], g = state[6], h = state[7]
            for index in 0..<64 {
                let t1 = h &+ (rotate(e, 6) ^ rotate(e, 11) ^ rotate(e, 25)) &+ ((e & f) ^ (~e & g)) &+ rounds[index] &+ words[index]
                let t2 = (rotate(a, 2) ^ rotate(a, 13) ^ rotate(a, 22)) &+ ((a & b) ^ (a & c) ^ (b & c))
                h = g; g = f; f = e; e = d &+ t1
                d = c; c = b; b = a; a = t1 &+ t2
            }
            state[0] = state[0] &+ a; state[1] = state[1] &+ b; state[2] = state[2] &+ c; state[3] = state[3] &+ d
            state[4] = state[4] &+ e; state[5] = state[5] &+ f; state[6] = state[6] &+ g; state[7] = state[7] &+ h
        }
        return state.flatMap { word in (0..<4).map { UInt8(truncatingIfNeeded: word >> UInt32(24 - $0 * 8)) } }
    }

    private static func rotate(_ value: UInt32, _ count: UInt32) -> UInt32 {
        (value >> count) | (value << (32 - count))
    }
}

struct LoomPluginBotLimiter {
    private var running: [String: Int] = [:]
    private var starts: [String: [TimeInterval]] = [:]

    mutating func admit(_ plugin: String, now: TimeInterval) -> LoomPluginBotFailure? {
        let recent = (starts[plugin] ?? []).filter { now - $0 < LoomPluginBot.window }
        starts[plugin] = recent
        guard running[plugin, default: 0] < LoomPluginBot.concurrentCalls else {
            return .init(.limit, "Wait for a bot call to finish: at most \(LoomPluginBot.concurrentCalls) run at a time")
        }
        guard recent.count < LoomPluginBot.callsPerWindow else {
            return .init(.limit, "Too many bot calls: at most \(LoomPluginBot.callsPerWindow) in \(Int(LoomPluginBot.window)) seconds")
        }
        running[plugin, default: 0] += 1
        starts[plugin] = recent + [now]
        return nil
    }

    mutating func finish(_ plugin: String) {
        let left = running[plugin, default: 0] - 1
        running[plugin] = left > 0 ? left : nil
    }
}

public final class LoomPluginBotHTTP: LoomPluginBotTransport {
    public typealias InitData = (LoomPluginManifest.Bot, @escaping (String?) -> Void) -> () -> Void

    private let initData: InitData
    private let parse: (Data) throws -> LoomAssetValue
    private let uptime: () -> TimeInterval
    private let clock: () -> Date
    private var cache: [String: (value: String, fetched: TimeInterval)] = [:]
    private var waiting: [String: [(String?) -> Void]] = [:]
    private var fetches: [String: () -> Void] = [:]
    private let parseQueue = DispatchQueue(label: "LoomPlugins.bot", qos: .userInitiated)

    public init(initData: @escaping InitData,
                parse: @escaping (Data) throws -> LoomAssetValue = { try LoomAssetClient.shared.value($0, operation: .pluginMetadata) },
                uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
                clock: @escaping () -> Date = Date.init) {
        self.initData = initData
        self.parse = parse
        self.uptime = uptime
        self.clock = clock
    }

    private final class Attempt {
        var cancelled = false
        var cancelTransfer: (() -> Void)?
    }

    public func call(_ request: LoomPluginBotRequest, complete: @escaping (Result<Value, LoomPluginBotFailure>) -> Void) -> () -> Void {
        let attempt = Attempt()
        send(request, attempt: attempt, refreshed: false, complete: complete)
        return {
            DispatchQueue.main.async {
                attempt.cancelled = true
                attempt.cancelTransfer?()
                attempt.cancelTransfer = nil
            }
        }
    }

    private func send(_ request: LoomPluginBotRequest, attempt: Attempt, refreshed: Bool, complete: @escaping (Result<Value, LoomPluginBotFailure>) -> Void) {
        token(for: request.bot, refresh: refreshed) { [weak self] initData in
            guard let self, !attempt.cancelled else { return }
            guard let initData else {
                complete(.failure(.init(.unauthorized, "Telegram couldn't sign you in to \(request.bot.mention)")))
                return
            }
            let timestamp = Int(self.clock().timeIntervalSince1970)
            guard let urlRequest = LoomPluginBot.urlRequest(request, initData: initData, timestamp: timestamp) else {
                complete(.failure(.init(.limit, "The request is larger than \(LoomPluginBot.requestBytes >> 10) KiB")))
                return
            }
            attempt.cancelTransfer = LoomPluginNetwork.send(urlRequest, limit: LoomPluginBot.responseBytes, timeout: request.timeout) { [weak self] result in
                guard let self, !attempt.cancelled else { return }
                attempt.cancelTransfer = nil
                switch result {
                case let .failure(error):
                    let budget = (error as? LoomPluginError).map { if case .budget = $0 { return true } else { return false } } ?? false
                    complete(.failure(.init(budget ? .limit : .network, budget ? "The bot's answer is larger than \(LoomPluginBot.responseBytes >> 10) KiB" : "The bot can't be reached right now")))
                case let .success((status, data)):
                    self.parseQueue.async { [weak self] in
                        guard let self else { return }
                        let parsed: Result<LoomAssetValue, Error> = data.isEmpty ? .failure(LoomAssetValuePayload.Failure.malformed) : Result { try self.parse(data) }
                        DispatchQueue.main.async { [weak self] in
                            guard let self, !attempt.cancelled else { return }
                            let outcome = LoomPluginBot.envelope(parsed, status: status)
                            if case let .failure(failure) = outcome, failure.kind == .unauthorized, !refreshed {
                                self.cache[request.bot.username.lowercased()] = nil
                                self.send(request, attempt: attempt, refreshed: true, complete: complete)
                                return
                            }
                            complete(outcome)
                        }
                    }
                }
            }
        }
    }

    private func token(for bot: LoomPluginManifest.Bot, refresh: Bool, complete: @escaping (String?) -> Void) {
        let key = bot.username.lowercased()
        if refresh { cache[key] = nil }
        if let cached = cache[key], uptime() - cached.fetched < LoomPluginBot.initDataLifetime {
            complete(cached.value)
            return
        }
        cache[key] = nil
        if waiting[key] != nil {
            waiting[key]?.append(complete)
            return
        }
        waiting[key] = [complete]
        var finished = false
        let deliver: (String?) -> Void = { [weak self] value in
            guard let self, !finished else { return }
            finished = true
            self.fetches.removeValue(forKey: key)?()
            if let value { self.cache[key] = (value, self.uptime()) }
            let callbacks = self.waiting.removeValue(forKey: key) ?? []
            for callback in callbacks { callback(value) }
        }
        let cancel = initData(bot) { value in
            DispatchQueue.main.async { deliver(value) }
        }
        fetches[key] = cancel
        DispatchQueue.main.asyncAfter(deadline: .now() + LoomPluginBot.timeout) { deliver(nil) }
    }

    deinit {
        for cancel in fetches.values { cancel() }
    }
}

public final class LoomPluginBotFixtures: LoomPluginBotTransport {
    private let directory: URL
    private let parse: (Data) throws -> LoomAssetValue

    public init(directory: URL, parse: @escaping (Data) throws -> LoomAssetValue) {
        self.directory = directory
        self.parse = parse
    }

    public func files(for request: LoomPluginBotRequest) -> [String] {
        var names: [String] = []
        if case let .record(fields) = request.input, case let .string(action)? = fields["action"], LoomPluginBot.validName(action) {
            names.append(request.name + "." + action + ".json")
        }
        names.append(request.name + ".json")
        return names
    }

    public func call(_ request: LoomPluginBotRequest, complete: @escaping (Result<Value, LoomPluginBotFailure>) -> Void) -> () -> Void {
        let names = files(for: request)
        let outcome: Result<Value, LoomPluginBotFailure>
        if let file = names.lazy.map({ self.directory.appendingPathComponent($0) }).first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
            do {
                let data = try Data(contentsOf: file)
                guard data.count <= LoomPluginBot.responseBytes else {
                    throw LoomPluginError.budget("Fixture is larger than \(LoomPluginBot.responseBytes >> 10) KiB")
                }
                let value = try parse(data)
                if case let .record(fields) = value, case .bool? = fields["ok"] {
                    outcome = LoomPluginBot.envelope(.success(value), status: 200)
                } else {
                    outcome = .success(value.loomValue)
                }
            } catch {
                outcome = .failure(.init(.network, "Fixture \(file.lastPathComponent) isn't valid JSON within \(LoomPluginBot.responseBytes >> 10) KiB"))
            }
        } else {
            outcome = .failure(.init(.endpoint, "No fixture for \(request.name): add " + names.joined(separator: " or "),
                                     parameters: .record(["code": .string("NO_FIXTURE")])))
        }
        DispatchQueue.main.async { complete(outcome) }
        return {}
    }
}
