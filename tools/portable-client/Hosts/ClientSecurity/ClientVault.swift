import Foundation

public struct ClientStorageKey: Codable, Equatable {
    public let key: Data
    public let salt: Data
}

public final class ClientVault {
    public enum Answer: Equatable {
        case accepted
        case rejected
        case waiting(Int)
    }

    private struct Stored: Codable {
        var key: Data?
        var salt: Data?
        var id: String?
        var sealed: Data?
    }

    public static let rounds: UInt32 = 500_000
    static let keyName = "storage.key"
    static let attemptsName = "passcode.attempts"

    public let root: String
    private let rounds: UInt32
    private let uptime: () -> TimeInterval
    private let working = NSLock()
    private let reading = NSLock()
    private var stored: Stored
    private var opened: ClientStorageKey?
    private var attempts = ClientAttempts()

    public init(root: String, rounds: UInt32 = ClientVault.rounds, uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) throws {
        (self.root, self.rounds, self.uptime) = (root, rounds, uptime)
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        let path = root + "/" + Self.keyName
        guard ClientFile.exists(path) else {
            let made = ClientStorageKey(key: ClientFile.random(32), salt: ClientFile.random(16))
            (stored, opened) = (Stored(key: made.key, salt: made.salt), made)
            try save(stored)
            return
        }
        stored = try JSONDecoder().decode(Stored.self, from: ClientFile.opened(Data(contentsOf: URL(fileURLWithPath: path))))
        if let record = stored.sealed {
            guard stored.id != nil, record.count == 48 + ClientSeal.overhead, record.first == ClientSeal.passcodeKind else { throw ClientVaultError("the storage key in \(root) is damaged") }
        } else {
            guard let key = stored.key, let salt = stored.salt, key.count == 32, salt.count == 16 else { throw ClientVaultError("the storage key in \(root) is damaged") }
            opened = ClientStorageKey(key: key, salt: salt)
        }
        let saved = (try? Data(contentsOf: URL(fileURLWithPath: root + "/" + Self.attemptsName))).flatMap { try? JSONDecoder().decode(ClientAttempts.self, from: $0) }
        attempts = saved ?? ClientAttempts()
    }

    public var passcode: String? { reading.withLock { stored.sealed == nil ? nil : stored.id } }

    public var key: ClientStorageKey? { reading.withLock { opened } }

    public var wait: Int { reading.withLock { Int(attempts.wait(at: uptime()).rounded(.up)) } }

    public func unlock(_ passcode: String) -> Answer { working.withLock { check(passcode).answer } }

    public func enable(_ passcode: String) throws {
        try working.withLock {
            guard self.passcode == nil, let key else { throw ClientVaultError("a passcode is already set") }
            try seal(key, passcode)
        }
    }

    public func change(_ current: String, to passcode: String) throws -> Answer {
        try working.withLock {
            let (answer, key) = check(current)
            if let key { try seal(key, passcode) }
            return answer
        }
    }

    public func disable(_ current: String) throws -> Answer {
        try working.withLock {
            let (answer, key) = check(current)
            if let key { try save(Stored(key: key.key, salt: key.salt)) }
            return answer
        }
    }

    private func check(_ passcode: String) -> (answer: Answer, key: ClientStorageKey?) {
        let (record, wait) = (reading.withLock { stored.sealed }, wait)
        guard let record else { return (.rejected, nil) }
        guard wait == 0 else { return (.waiting(wait), nil) }
        note { $0.start(at: uptime()) }
        guard let secret = ClientSeal.open(record, passcode: passcode) else { return (.rejected, nil) }
        let key = ClientStorageKey(key: secret.prefix(32), salt: Data(secret.dropFirst(32)))
        reading.withLock { opened = key }
        note { $0 = ClientAttempts() }
        return (.accepted, key)
    }

    private func note(_ change: (inout ClientAttempts) -> Void) {
        let next = reading.withLock {
            change(&attempts)
            return attempts
        }
        if let data = try? JSONEncoder().encode(next) { try? ClientFile.replace(root + "/" + Self.attemptsName, with: data) }
    }

    private func seal(_ key: ClientStorageKey, _ passcode: String) throws {
        guard !passcode.isEmpty, let record = ClientSeal.seal(key.key + key.salt, passcode: passcode, rounds: rounds) else { throw ClientVaultError("the storage key could not be sealed") }
        try save(Stored(id: UUID().uuidString, sealed: record))
    }

    private func save(_ next: Stored) throws {
        try ClientFile.replace(root + "/" + Self.keyName, with: ClientFile.protected(JSONEncoder().encode(next)))
        reading.withLock { stored = next }
    }
}
