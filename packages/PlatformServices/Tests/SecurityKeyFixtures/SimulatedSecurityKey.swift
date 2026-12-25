#if os(Linux) && (DEBUG || TEST_SECURITY_KEY_FIXTURES)
@testable import ContentDigest
import Foundation
@testable import PlatformLinux
import PlatformServices

final class SimulatedSecurityKey: SecurityKeyConnection {
    struct Passkey {
        let relyingParty: String
        let user: CBORValue
        let id: [UInt8]
        let scalar: [UInt8]
        let needsVerification: Bool
    }

    var versions = ["U2F_V2", "FIDO_2_0", "FIDO_2_1"]
    var capabilities: UInt8 = 5
    var options: [CBORValue: CBORValue] = ["rk": true, "up": true, "pinUvAuthToken": true]
    var pinProtocols: [UInt64] = [2, 1]
    var pin: String?
    var pinTries = 8
    var fingers: [Bool]?
    var capacity = 25
    var passkeys: [Passkey] = []
    var keepalives = 2
    var isMute = false
    var busyAnswers = 0
    var alterReport: (([UInt8]) -> [[UInt8]])?
    var alterAnswer: ((_ command: UInt8, _ answer: [UInt8]) -> [UInt8])?

    private let lock = NSRecursiveLock()
    private let served = DispatchSemaphore(value: 1)
    private static let firstAgreement = P256KeyAgreement.ephemeral()
    private let channel: [UInt8] = [7, 1, 2, 3]
    private var touched = true, attached = true
    private var reports: [[UInt8]] = []
    private var request: (channel: [UInt8], command: UInt8, count: Int, bytes: [UInt8])?
    private var waiting: (work: () throws -> CBORValue?, command: UInt8, shown: Int)?
    private var received: [(command: UInt8, parameters: CBORValue)] = []
    private var cancelled = 0
    private var agreement = SimulatedSecurityKey.firstAgreement
    private var token: [UInt8] = []
    private var wrongPINs = 0
    private var remaining: [Passkey] = []
    private var lastHash: [UInt8] = []

    var requests: [(command: UInt8, parameters: CBORValue)] { lock.withLock { received } }
    var cancels: Int { lock.withLock { cancelled } }

    var isTouched: Bool {
        get { lock.withLock { touched } }
        set { lock.withLock { touched = newValue } }
    }

    var isAttached: Bool {
        get { lock.withLock { attached } }
        set { lock.withLock { (attached, reports, request, waiting, wrongPINs) = (newValue, [], nil, nil, 0) } }
    }

    func send(_ report: [UInt8]) throws {
        try lock.withLock {
            guard attached else { throw SecurityKeyFailure.removed }
            precondition(report.count == 64)
            if report[4] & 0x80 != 0 {
                request = (Array(report[..<4]), report[4], Int(report[5]) << 8 | Int(report[6]), Array(report[7...]))
            } else {
                request?.bytes += report[5...]
            }
            guard let message = request, message.bytes.count >= message.count else { return }
            request = nil
            if !isMute { handle(message.command, Array(message.bytes.prefix(message.count)), on: message.channel) }
        }
    }

    func receive(for seconds: TimeInterval) throws -> [UInt8]? {
        let report: [UInt8]? = try lock.withLock {
            guard attached else { throw SecurityKeyFailure.removed }
            if reports.isEmpty, let current = waiting {
                if touched, current.shown >= keepalives {
                    waiting = nil
                    finish(current.command, current.work)
                } else {
                    waiting?.shown += 1
                    queue(0xbb, [2])
                }
            }
            return reports.isEmpty ? nil : reports.removeFirst()
        }
        if report == nil || !isTouched { Thread.sleep(forTimeInterval: min(seconds, 0.002)) }
        return report
    }

    private func queue(_ command: UInt8, _ bytes: [UInt8], on channel: [UInt8]? = nil) {
        let channel = channel ?? self.channel
        var packets = [channel + [command, UInt8(truncatingIfNeeded: bytes.count >> 8), UInt8(truncatingIfNeeded: bytes.count)] + bytes.prefix(57)], rest = bytes.dropFirst(57), sequence: UInt8 = 0
        while !rest.isEmpty {
            packets.append(channel + [sequence] + rest.prefix(59))
            rest = rest.dropFirst(59)
            sequence &+= 1
        }
        for packet in packets {
            let report = packet + [UInt8](repeating: 0, count: 64 - packet.count)
            reports += alterReport?(report) ?? [report]
        }
    }

    private func finish(_ command: UInt8, _ work: () throws -> CBORValue?) {
        var answer: [UInt8] = [0x7f]
        do { answer = [0] + (try work()?.encoded ?? []) } catch let SecurityKeyFailure.status(status) { answer = [status] } catch {}
        queue(0x90, alterAnswer?(command, answer) ?? answer)
    }

    private func afterTouch(_ command: UInt8, _ work: @escaping () throws -> CBORValue?) {
        waiting = (work, command, 0)
    }

    private func handle(_ command: UInt8, _ bytes: [UInt8], on source: [UInt8]) {
        switch command {
        case 0x86: queue(0x86, bytes + channel + [2, 5, 4, 3, capabilities], on: source)
        case 0x91 where waiting != nil:
            cancelled += 1
            waiting = nil
            queue(0x90, [0x2d])
        case 0x91: cancelled += 1
        case 0x90 where busyAnswers > 0:
            busyAnswers -= 1
            queue(0xbf, [6])
        case 0x90:
            let parameters = bytes.count > 1 ? CBORValue(encoded: Array(bytes.dropFirst()))! : [:]
            received.append((bytes[0], parameters))
            answer(bytes[0], parameters)
        default: queue(0xbf, [1])
        }
    }

    private func answer(_ command: UInt8, _ parameters: CBORValue) {
        switch command {
        case 1 where parameters[8] == .bytes([]): afterTouch(1) { [self] in throw SecurityKeyFailure.status(pin == nil ? 0x35 : 0x31) }
        case 1: verify(1, parameters[8], parameters[9], parameters[7], parameters[1]) { [self] in try makeCredential(parameters, $0) }
        case 2: verify(2, parameters[6], parameters[7], parameters[5], parameters[2]) { [self] in try getAssertion(parameters, $0) }
        case 4: finish(4) { [self] in info }
        case 6: clientPIN(parameters)
        case 8: finish(8) { [self] in
                guard !remaining.isEmpty else { throw SecurityKeyFailure.status(0x30) }
                return assertion(true, count: 1)
            }
        case 11: afterTouch(11) { nil }
        default: finish(command) { throw SecurityKeyFailure.status(1) }
        }
    }

    private var info: CBORValue {
        var options = options
        options["clientPin"] = .flag(pin != nil)
        if let fingers = fingers { options["uv"] = .flag(!fingers.isEmpty) }
        return [1: .list(versions.map { .text($0) }), 2: .list(["credProtect"]), 3: .bytes([UInt8](repeating: 9, count: 16)), 4: .map(options), 5: 1200, 6: .list(pinProtocols.map { .unsigned($0) })]
    }

    private func clientPIN(_ parameters: CBORValue) {
        let cipher = SecurityKeyCipher(version: parameters[1]?.number ?? 0, keyAgreement: parameters[3], own: agreement)
        switch parameters[2]?.number {
        case 1: finish(6) { [self] in wrongPINs >= 3 ? [3: .unsigned(UInt64(pinTries)), 4: true] : [3: .unsigned(UInt64(pinTries))] }
        case 2: finish(6) { [self] in [1: [1: 2, 3: -25, -1: 1, -2: .bytes(agreement.x), -3: .bytes(agreement.y)]] }
        case 5, 9: finish(6) { [self] in
                guard pinTries > 0 else { throw SecurityKeyFailure.status(0x32) }
                guard wrongPINs < 3 else { throw SecurityKeyFailure.status(0x34) }
                guard cipher?.token(parameters[6])?.secret.bytes == Array(SHA256Digest.hash([UInt8]((pin ?? "").utf8)).prefix(16)) else {
                    agreement = .ephemeral()
                    pinTries -= 1
                    wrongPINs += 1
                    throw SecurityKeyFailure.status(pinTries == 0 ? 0x32 : wrongPINs == 3 ? 0x34 : 0x31)
                }
                (pinTries, wrongPINs) = (8, 0)
                return newToken(cipher)
            }
        case 6: afterTouch(6) { [self] in
                guard fingers?.isEmpty == false else { throw SecurityKeyFailure.status(0x3c) }
                guard fingers?.removeFirst() == true else { throw SecurityKeyFailure.status(0x3f) }
                return newToken(cipher)
            }
        default: finish(6) { throw SecurityKeyFailure.status(0x3e) }
        }
    }

    private func newToken(_ cipher: SecurityKeyCipher?) -> CBORValue? {
        token = Self.random(32)
        return cipher.map { [2: .bytes($0.encrypt(token))] }
    }

    private func verify(_ command: UInt8, _ proof: CBORValue?, _ version: CBORValue?, _ options: CBORValue?, _ hash: CBORValue?, _ work: @escaping (Bool) throws -> CBORValue?) {
        afterTouch(command) { [self] in
            if options?["uv"]?.isTrue == true {
                guard fingers?.isEmpty == false else { throw SecurityKeyFailure.status(0x3c) }
                guard fingers?.removeFirst() == true else { throw SecurityKeyFailure.status(0x27) }
                return try work(true)
            }
            guard let proof = proof?.data else { return try work(false) }
            guard proof == SecurityKeyToken(version: version?.number ?? 0, secret: WipedBytes(token)).authenticate(hash?.data ?? []) else { throw SecurityKeyFailure.status(0x33) }
            return try work(true)
        }
    }

    private func getAssertion(_ parameters: CBORValue, _ isVerified: Bool) throws -> CBORValue {
        remaining = passkeys.reversed().filter { .text($0.relyingParty) == parameters[1] && (isVerified || !$0.needsVerification) }
        guard !remaining.isEmpty else { throw SecurityKeyFailure.status(0x2e) }
        lastHash = parameters[2]?.data ?? []
        return assertion(isVerified, count: remaining.count)
    }

    private func makeCredential(_ parameters: CBORValue, _ isVerified: Bool) throws -> CBORValue {
        guard isVerified || pin == nil else { throw SecurityKeyFailure.status(0x36) }
        guard passkeys.count < capacity else { throw SecurityKeyFailure.status(0x28) }
        let passkey = Passkey(relyingParty: parameters[2]?["id"]?.string ?? "", user: parameters[3] ?? [:], id: Self.random(48), scalar: Self.scalar(), needsVerification: parameters[6]?["credProtect"] == 2)
        if parameters[7]?["rk"]?.isTrue == true { passkeys.append(passkey) }
        let data = authenticatorData(passkey, isVerified, isNew: true)
        return [1: "packed", 2: .bytes(data), 3: ["alg": -7, "sig": .bytes(Self.sign(data + (parameters[1]?.data ?? []), passkey.scalar))]]
    }

    private func assertion(_ isVerified: Bool, count: Int) -> CBORValue {
        let passkey = remaining.removeFirst(), data = authenticatorData(passkey, isVerified, isNew: false)
        let user: CBORValue = isVerified ? passkey.user : ["id": passkey.user["id"] ?? .null]
        var answer: [CBORValue: CBORValue] = [1: ["id": .bytes(passkey.id), "type": "public-key"], 2: .bytes(data), 3: .bytes(Self.sign(data + lastHash, passkey.scalar)), 4: user]
        if count > 1 { answer[5] = .unsigned(UInt64(count)) }
        return .map(answer)
    }

    private func authenticatorData(_ passkey: Passkey, _ isVerified: Bool, isNew: Bool) -> [UInt8] {
        let extensions: [UInt8] = isNew && passkey.needsVerification ? (["credProtect": 2] as CBORValue).encoded : []
        let flags: UInt8 = 1 | (isVerified ? 4 : 0) | (isNew ? 0x40 : 0) | (extensions.isEmpty ? 0 : 0x80)
        var bytes = SHA256Digest.hash([UInt8](passkey.relyingParty.utf8)) + [flags, 0, 0, 0, 5]
        guard isNew, let key = P256KeyAgreement(scalar: passkey.scalar) else { return bytes }
        let publicKey: CBORValue = [1: 2, 3: -7, -1: 1, -2: .bytes(key.x), -3: .bytes(key.y)]
        bytes += [UInt8](repeating: 9, count: 16) + [0, UInt8(passkey.id.count)]
        return bytes + passkey.id + publicKey.encoded + extensions
    }
}

extension SimulatedSecurityKey {
    private static let order = hexadecimal("ffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551")
    private static let baseX = hexadecimal("6b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c296")

    static func hexadecimal(_ text: String) -> [UInt8] {
        let digits = text.compactMap(\.hexDigitValue)
        return stride(from: 0, to: digits.count, by: 2).map { UInt8(digits[$0] * 16 + digits[$0 + 1]) }
    }

    static func random(_ count: Int) -> [UInt8] { (0 ..< count).map { _ in UInt8.random(in: 0 ... 255) } }

    static func scalar() -> [UInt8] { [0x7f] + random(31) }

    static func sign(_ message: [UInt8], _ scalar: [UInt8]) -> [UInt8] {
        let product = (0 ..< 256).reduce([UInt8](repeating: 0, count: 32)) { sum, bit in
            let doubled = add(sum, sum)
            return scalar[bit / 8] >> UInt8(7 - bit % 8) & 1 == 1 ? add(doubled, baseX) : doubled
        }
        let integers = [baseX, add(SHA256Digest.hash(message), product)].flatMap { number -> [UInt8] in
            let digits = Array(number.drop { $0 == 0 }), padded = digits[0] >= 0x80 ? [0] + digits : digits
            return [2, UInt8(padded.count)] + padded
        }
        return [0x30, UInt8(integers.count)] + integers
    }

    private static func add(_ left: [UInt8], _ right: [UInt8]) -> [UInt8] {
        var sum = [UInt8](repeating: 0, count: 32), difference = sum, carry = 0, borrow = 0
        for index in (0 ..< 32).reversed() {
            carry += Int(left[index]) + Int(right[index])
            sum[index] = UInt8(carry & 0xff)
            borrow += Int(sum[index]) - Int(order[index])
            difference[index] = UInt8(borrow & 0xff)
            carry >>= 8
            borrow >>= 8
        }
        return carry + borrow < 0 ? sum : difference
    }

    func connectBySocket() -> SecurityKeyConnection {
        served.wait()
        var ends: [Int32] = [0, 0]
        precondition(socketpair(AF_UNIX, Int32(SOCK_SEQPACKET.rawValue | SOCK_CLOEXEC.rawValue), 0, &ends) == 0)
        let remote = LinuxDescriptor(ends[1])
        Thread.detachNewThread { [self] in
            while (try? exchange(with: remote)) != nil || (try? exchange(with: remote)) != nil {}
            served.signal()
        }
        return SecurityKeyFile(LinuxDescriptor(ends[0]))
    }

    private func exchange(with remote: LinuxDescriptor) throws {
        if let bytes = try remote.read(upTo: 100, for: 0.002) {
            guard bytes.count == 65, bytes[0] == 0 else { throw SecurityKeyFailure.malformed }
            try send(Array(bytes.dropFirst()))
        }
        while let report = try receive(for: 0) {
            _ = Glibc.send(remote.number, report, report.count, Int32(MSG_NOSIGNAL))
            if lock.withLock({ reports.isEmpty }) { return }
        }
    }
}

final class ScriptedDialog: SecurityKeyDialog {
    enum Step { case type(String), accept, decline, cancel, wait, missing, run(() -> Void) }

    var steps: [Step] = []
    private(set) var questions: [SecurityKeyQuestion] = []

    func ask(_ question: SecurityKeyQuestion, while check: () throws -> Void) throws -> SecurityKeyReply {
        questions.append(question)
        while true {
            switch steps.isEmpty ? .cancel : steps.removeFirst() {
            case let .type(pin): return .accepted(WipedBytes([UInt8](pin.utf8)))
            case .accept: return .accepted(WipedBytes([]))
            case .decline: return .declined
            case .cancel: throw SecurityKeyFailure.cancelled
            case .missing: throw SecurityKeyFailure.noPINProgram
            case let .run(action): action()
            case .wait:
                while true {
                    try check()
                    Thread.sleep(forTimeInterval: 0.002)
                }
            }
        }
    }
}
#endif
