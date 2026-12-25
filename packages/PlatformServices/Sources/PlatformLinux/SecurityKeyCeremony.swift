import ContentDigest
import Foundation
import PlatformServices

final class SecurityKeyCeremony {
    struct Limits {
        var step: TimeInterval = 60
        var total: TimeInterval = 300
        var silence: TimeInterval = 3
        var rescan: TimeInterval = 0.25
    }

    private struct Key {
        let channel: SecurityKeyChannel
        let info: SecurityKeyInfo
        var isAsked = false
    }

    private enum Verification {
        case sensorToken, sensor, pin, touch
    }

    private static let maximumKeys = 8
    private static let maximumAccounts = 64
    private static let maximumName = 64
    private static let hidden = CharacterSet.controlCharacters.union(.newlines)
    private static let sensorTries = 3
    private static let publicKeyES256: CBORValue = ["alg": -7, "type": "public-key"]

    private let devices: SecurityKeyDevices
    private let dialog: SecurityKeyDialog
    private let limits: Limits
    private let parentWindow: String?
    private let text: (LinuxPasskeyText) -> String
    private let show: (LinuxPasskeyText) -> Void
    private let end: TimeInterval
    private let lock = NSLock()
    private var isCancelled = false
    private var shown: LinuxPasskeyText?

    init(devices: SecurityKeyDevices, dialog: SecurityKeyDialog, limits: Limits, parentWindow: String?, text: @escaping (LinuxPasskeyText) -> String, show: @escaping (LinuxPasskeyText) -> Void) {
        self.devices = devices
        self.dialog = dialog
        self.limits = limits
        self.parentWindow = parentWindow
        self.text = text
        self.show = show
        end = PlatformClock.now + limits.total
    }

    func cancel() {
        lock.withLock { isCancelled = true }
    }

    func signIn(_ clientData: PlatformPasskeyClientData) throws -> PlatformPasskeyAssertion {
        let relyingParty = clientData.relyingParty, hash = SHA256Digest.hash([UInt8](clientData.json))
        return try withKey { key in
            let request: [CBORValue: CBORValue] = [1: .text(relyingParty), 2: .bytes(hash)]
            var answers = [try perform(.getAssertion, request, options: [:], firstField: 5, permission: 2, relyingParty, hash, on: key)]
            let count = Int(clamping: answers[0][5]?.number ?? 1)
            while answers.count < min(count, Self.maximumAccounts) {
                answers.append(try perform(.getNextAssertion, on: key.channel))
            }
            let assertions = try answers.map { try assertion($0, clientData) }
            return assertions[try chooseAccount(answers.map { Self.shortened($0[4]?["name"]?.string ?? "") })]
        }
    }

    func register(_ request: PlatformPasskeyRegistrationRequest, _ clientData: PlatformPasskeyClientData) throws -> PlatformPasskeyRegistration {
        let relyingParty = clientData.relyingParty, hash = SHA256Digest.hash([UInt8](clientData.json))
        let name = CBORValue.text(Self.shortened(request.userName))
        return try withKey { key in
            let answer = try perform(.makeCredential, [
                1: .bytes(hash),
                2: ["id": .text(relyingParty), "name": .text(relyingParty)],
                3: ["id": .bytes([UInt8](request.userID)), "name": name, "displayName": name],
                4: .list([Self.publicKeyES256]),
            ], options: ["rk": true], firstField: 7, permission: 1, relyingParty, hash, on: key)
            guard let data = SecurityKeyAuthenticatorData(answer[2], relyingParty: relyingParty), let credentialID = data.newCredentialID else { throw SecurityKeyFailure.malformed }
            let attestation: CBORValue = ["fmt": "none", "attStmt": [:], "authData": .bytes(data.bytes)]
            return PlatformPasskeyRegistration(credentialID: Data(credentialID), clientDataJSON: clientData.json, attestation: Data(attestation.encoded))
        }
    }

    private func assertion(_ answer: CBORValue, _ clientData: PlatformPasskeyClientData) throws -> PlatformPasskeyAssertion {
        guard let data = SecurityKeyAuthenticatorData(answer[2], relyingParty: clientData.relyingParty),
              let credentialID = answer[1]?["id"]?.data, let signature = SecurityKeySignature(answer[3]), let userID = answer[4]?["id"]?.data,
              !credentialID.isEmpty, (1 ... 64).contains(userID.count) else { throw SecurityKeyFailure.malformed }
        return PlatformPasskeyAssertion(credentialID: Data(credentialID), clientDataJSON: clientData.json, authenticatorData: Data(data.bytes), signature: Data(signature.bytes), userID: Data(userID))
    }

    private func chooseAccount(_ names: [String]) throws -> Int {
        guard names.count > 1, !names.contains("") else { return 0 }
        for (index, name) in names.enumerated() {
            let settings = question(.chooseAccount(name: name), ["SETOK": .logIn, "SETNOTOK": .otherAccount])
            if case .accepted = try ask("CONFIRM", settings) { return index }
        }
        throw SecurityKeyFailure.cancelled
    }

    private static func shortened(_ name: String) -> String {
        var short = ""
        for scalar in name.unicodeScalars where !hidden.contains(scalar) {
            guard short.utf8.count + UTF8.width(scalar) <= maximumName else { break }
            short.unicodeScalars.append(scalar)
        }
        return short
    }

    private func question(_ description: LinuxPasskeyText, _ texts: [String: LinuxPasskeyText]) -> [String: String] {
        var settings = texts.merging(["SETTITLE": .title, "SETDESC": description]) { $1 }.mapValues(text)
        if let window = parentWindow, window.hasPrefix("x11:"), let number = UInt32(window.dropFirst(4), radix: 16) { settings["OPTION"] = "parent-wid=\(number)" }
        return settings
    }

    private func ask(_ command: String, _ settings: [String: String]) throws -> SecurityKeyReply {
        let limit = nextLimit()
        return try dialog.ask(SecurityKeyQuestion(command: command, settings: settings)) { try check(limit) }
    }

    private func notify(_ notice: LinuxPasskeyText) {
        guard shown != notice else { return }
        shown = notice
        show(notice)
    }

    private func nextLimit() -> TimeInterval { min(PlatformClock.now + limits.step, end) }

    private func check(_ limit: TimeInterval) throws {
        if lock.withLock({ isCancelled }) { throw SecurityKeyFailure.cancelled }
        if PlatformClock.now >= limit { throw SecurityKeyFailure.timedOut }
    }
}

extension SecurityKeyCeremony {
    private func withKey<Answer>(_ work: (Key) throws -> Answer) throws -> Answer {
        while true {
            let key = try findKey()
            do {
                return try work(key)
            } catch SecurityKeyFailure.removed {}
        }
    }

    private func findKey() throws -> Key {
        let limit = nextLimit()
        var keys: [String: Key] = [:], pauses: [String: TimeInterval] = [:], nextScan = PlatformClock.now, isDenied = false
        while true {
            do {
                try check(limit)
            } catch SecurityKeyFailure.timedOut where isDenied {
                throw SecurityKeyFailure.noAccess
            }
            if PlatformClock.now >= nextScan {
                let names = devices.names()
                keys = keys.filter { names.contains($0.key) }
                pauses = pauses.filter { names.contains($0.key) }
                isDenied = isDenied && !names.isEmpty
                for name in names where keys[name] == nil && keys.count < Self.maximumKeys && PlatformClock.now >= pauses[name] ?? 0 {
                    do {
                        keys[name] = try open(name, until: limit)
                    } catch {
                        pauses[name] = pause(after: error)
                        isDenied = isDenied || error as? SecurityKeyFailure == .noAccess
                    }
                }
                nextScan = PlatformClock.now + limits.rescan
            }
            if keys.count > 1 {
                notify(.touchChosenKey)
                for (name, key) in keys {
                    do {
                        if !key.isAsked { try askForTouch(key) }
                        keys[name]?.isAsked = true
                        switch try key.channel.next(for: 0.02) {
                        case let .answer(bytes)?:
                            keys[name]?.isAsked = false
                            if [0x00, 0x31, 0x33, 0x35].contains(bytes.first) {
                                keys.values.filter(\.isAsked).forEach { $0.channel.cancel() }
                                return key
                            }
                            if bytes.first != 0x2f, bytes.first != 0x3a { throw SecurityKeyFailure.unsupported }
                        case .busy?: keys[name]?.isAsked = false
                        default: break
                        }
                    } catch {
                        keys[name] = nil
                        pauses[name] = pause(after: error)
                    }
                }
            } else if let key = keys.values.first {
                guard key.isAsked else { return key }
                key.channel.cancel()
                (keys, nextScan) = ([:], PlatformClock.now)
            } else {
                notify(isDenied ? .noAccess : .insertKey)
                Thread.sleep(forTimeInterval: limits.rescan / 5)
            }
        }
    }

    private func pause(after error: Error) -> TimeInterval {
        switch error as? SecurityKeyFailure {
        case .noAccess?, .removed?: return PlatformClock.now + limits.rescan
        case .silent?, .timedOut?: return PlatformClock.now + limits.silence
        default: return .infinity
        }
    }

    private func open(_ name: String, until limit: TimeInterval) throws -> Key {
        let channel = try SecurityKeyChannel(devices.connect(name), silenceLimit: limits.silence) { try check(limit) }
        guard let info = SecurityKeyInfo(try perform(.getInfo, on: channel, until: min(limit, PlatformClock.now + limits.silence))) else { throw SecurityKeyFailure.unsupported }
        return Key(channel: channel, info: info)
    }

    private func askForTouch(_ key: Key) throws {
        if key.info.versions.contains("FIDO_2_1") { return try send(.selection, [:], to: key.channel) }
        var request: [CBORValue: CBORValue] = [
            1: .bytes([UInt8](repeating: 0, count: 32)),
            2: ["id": ".dummy", "name": ".dummy"],
            3: ["id": .bytes([0]), "name": "dummy", "displayName": "dummy"],
            4: .list([Self.publicKeyES256]),
        ]
        if key.info.options["clientPin"] != nil {
            request[8] = .bytes([])
            request[9] = .unsigned(key.info.pinProtocol)
        }
        try send(.makeCredential, request, to: key.channel)
    }

    private func send(_ command: SecurityKeyCommand, _ request: [CBORValue: CBORValue], to channel: SecurityKeyChannel) throws {
        try channel.send(.message, [command.rawValue] + (request.isEmpty ? [] : CBORValue.map(request).encoded))
    }

    private func perform(_ command: SecurityKeyCommand, _ request: [CBORValue: CBORValue] = [:], on channel: SecurityKeyChannel, waiting notice: LinuxPasskeyText = .touchKey, until end: TimeInterval? = nil) throws -> CBORValue {
        let limit = end ?? nextLimit()
        var silence = PlatformClock.now + limits.silence
        try send(command, request, to: channel)
        while true {
            do {
                try check(limit)
            } catch {
                channel.cancel()
                throw error
            }
            switch try channel.next(for: 0.1) {
            case let .answer(bytes)?:
                guard let status = bytes.first else { throw SecurityKeyFailure.malformed }
                guard status == 0 else { throw SecurityKeyFailure.status(status) }
                guard bytes.count > 1 else { return [:] }
                guard let answer = CBORValue(encoded: Array(bytes.dropFirst())) else { throw SecurityKeyFailure.malformed }
                return answer
            case let .waiting(forTouch)?:
                if forTouch { notify(notice) }
                silence = PlatformClock.now + limits.silence
            case .busy?:
                Thread.sleep(forTimeInterval: 0.1)
                try send(command, request, to: channel)
                silence = PlatformClock.now + limits.silence
            case nil:
                if PlatformClock.now >= silence { throw SecurityKeyFailure.silent }
            }
        }
    }

    private func perform(_ command: SecurityKeyCommand, _ request: [CBORValue: CBORValue], options: [CBORValue: CBORValue], firstField: Int64, permission: UInt64,
                         _ relyingParty: String, _ hash: [UInt8], on key: Key) throws -> CBORValue {
        let settings = key.info.options
        var methods: [Verification] = settings["uv"] == true ? [settings["pinUvAuthToken"] == true ? .sensorToken : .sensor] : []
        if settings["clientPin"] == true { methods.append(.pin) }
        if methods.isEmpty { methods = [.touch] }
        while true {
            let method = methods.removeFirst()
            var request = request, options = options
            do {
                if method == .sensor { options["uv"] = true }
                if method == .sensorToken || method == .pin {
                    let token = try method == .pin ? tokenByPIN(permission, relyingParty, on: key) : tokenBySensor(permission, relyingParty, on: key)
                    request[CBORValue(integerLiteral: firstField + 1)] = .bytes(token.authenticate(hash))
                    request[CBORValue(integerLiteral: firstField + 2)] = .unsigned(token.version)
                }
                if command == .makeCredential, method != .touch, key.info.extensions.contains("credProtect") { request[6] = ["credProtect": 2] }
                if !options.isEmpty { request[CBORValue(integerLiteral: firstField)] = .map(options) }
                return try perform(command, request, on: key.channel, waiting: method == .sensor ? .scanFinger : .touchKey)
            } catch let SecurityKeyFailure.status(status) where !methods.isEmpty && [0x27, 0x36, 0x3c, 0x3f].contains(status) {}
        }
    }

    private func cipher(for key: Key) throws -> SecurityKeyCipher {
        let answer = try perform(.clientPIN, [1: .unsigned(key.info.pinProtocol), 2: 2], on: key.channel)
        guard let cipher = SecurityKeyCipher(version: key.info.pinProtocol, keyAgreement: answer[1]) else { throw SecurityKeyFailure.malformed }
        return cipher
    }

    private func tokenBySensor(_ permission: UInt64, _ relyingParty: String, on key: Key) throws -> SecurityKeyToken {
        for attempt in 0 ..< Self.sensorTries {
            let cipher = try self.cipher(for: key)
            let request: [CBORValue: CBORValue] = [1: .unsigned(cipher.version), 2: 6, 3: cipher.platformKey, 9: .unsigned(permission), 10: .text(relyingParty)]
            do {
                guard let token = cipher.token(try perform(.clientPIN, request, on: key.channel, waiting: attempt == 0 ? .scanFinger : .wrongFinger)[2]) else { throw SecurityKeyFailure.malformed }
                return token
            } catch SecurityKeyFailure.status(0x3f) {}
        }
        throw SecurityKeyFailure.status(0x3c)
    }

    private func tokenByPIN(_ permission: UInt64, _ relyingParty: String, on key: Key) throws -> SecurityKeyToken {
        var problem: LinuxPasskeyText?
        while true {
            let state = try perform(.clientPIN, [1: .unsigned(key.info.pinProtocol), 2: 1], on: key.channel)
            guard let triesLeft = state[3]?.number else { throw SecurityKeyFailure.malformed }
            guard triesLeft > 0 else { throw SecurityKeyFailure.status(0x32) }
            guard state[4]?.isTrue != true else { throw SecurityKeyFailure.status(0x34) }
            if problem != nil { problem = .wrongPIN(triesLeft: Int(clamping: triesLeft)) }
            let pin = try askPIN(relyingParty, minimum: key.info.minimumPIN, problem)
            let cipher = try self.cipher(for: key), hash = WipedBytes(Array(WipedBytes(hashOf: pin).bytes.prefix(16)))
            var request: [CBORValue: CBORValue] = [1: .unsigned(cipher.version), 2: 5, 3: cipher.platformKey, 6: .bytes(cipher.encrypt(hash.bytes))]
            if key.info.options["pinUvAuthToken"] == true {
                request[2] = 9
                request[9] = .unsigned(permission)
                request[10] = .text(relyingParty)
            }
            do {
                guard let token = cipher.token(try perform(.clientPIN, request, on: key.channel)[2]) else { throw SecurityKeyFailure.malformed }
                return token
            } catch SecurityKeyFailure.status(0x31) {
                problem = .wrongPIN(triesLeft: 0)
            }
        }
    }

    private func askPIN(_ relyingParty: String, minimum: Int, _ problem: LinuxPasskeyText?) throws -> WipedBytes {
        var problem = problem
        while true {
            var settings = question(.enterPIN(relyingParty: relyingParty), ["SETPROMPT": .pinLabel])
            settings["SETERROR"] = problem.map(text)
            guard case let .accepted(answer) = try ask("GETPIN", settings) else { throw SecurityKeyFailure.cancelled }
            let isPlain = answer.bytes.allSatisfy { $0 < 0x80 }
            let pin = isPlain ? answer : WipedBytes([UInt8](String(decoding: answer.bytes, as: UTF8.self).precomposedStringWithCanonicalMapping.utf8))
            if pin.bytes.filter({ $0 & 0xc0 != 0x80 }).count >= minimum, pin.bytes.count <= 63 { return pin }
            problem = .unusualPIN(minimum: minimum)
        }
    }
}
