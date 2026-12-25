import Foundation
import PlatformServices

public protocol WindowsDataProtection: AnyObject {
    func protect(_ data: Data, entropy: Data) -> Data?
    func unprotect(_ data: Data, entropy: Data) -> Data?
}

public final class WindowsSecrets: PlatformSecrets {
    private struct Record: Codable {
        let service: String
        let account: String
        let secret: Data

        func belongs(to service: String, _ account: String? = nil) -> Bool {
            self.service.utf8.elementsEqual(service.utf8) && account.map { self.account.utf8.elementsEqual($0.utf8) } ?? true
        }
    }

    private static let fileExtension = "secret"

    private let folder: URL
    private let protection: WindowsDataProtection
    private let lock = NSLock()

    public init(folder: URL, protection: WindowsDataProtection) {
        self.folder = folder
        self.protection = protection
    }

    public func services(prefix: String) throws -> [String] {
        try lock.withLock {
            Set(try records().map(\.record.service).filter { $0.utf8.starts(with: prefix.utf8) }).sorted()
        }
    }

    public func accounts(service: String) throws -> [String] {
        try lock.withLock { try records().filter { $0.record.belongs(to: service) }.map(\.record.account).sorted() }
    }

    public func read(service: String, account: String) throws -> Data? {
        try lock.withLock {
            guard let record = try find(service, account)?.record else { return nil }
            guard let secret = protection.unprotect(record.secret, entropy: Self.entropy(service, account)) else { throw PlatformSecretsError.failed }
            return secret
        }
    }

    public func add(_ secret: Data, service: String, account: String) throws {
        try lock.withLock {
            guard try find(service, account) == nil else { throw PlatformSecretsError.duplicate }
            let name = UUID().uuidString.lowercased()
            try write(secret, service, account, to: folder.appendingPathComponent(name).appendingPathExtension(Self.fileExtension))
        }
    }

    public func replace(_ secret: Data, service: String, account: String) throws -> Bool {
        try lock.withLock {
            guard let file = try find(service, account)?.file else { return false }
            try write(secret, service, account, to: file)
            return true
        }
    }

    public func remove(service: String, account: String) throws {
        try lock.withLock {
            while let file = try matches(service, account).first?.file {
                do { try FileManager.default.removeItem(at: file) } catch { throw PlatformSecretsError.failed }
            }
        }
    }

    private static func entropy(_ service: String, _ account: String) -> Data {
        Data("\(service.utf8.count):\(service)\(account)".utf8)
    }

    private func find(_ service: String, _ account: String) throws -> (file: URL, record: Record)? {
        let found = try matches(service, account)
        guard found.count < 2 else { throw PlatformSecretsError.failed }
        return found.first
    }

    private func matches(_ service: String, _ account: String) throws -> [(file: URL, record: Record)] {
        let files = try files()
        let found = files.compactMap { found in found.record.map { (file: found.file, record: $0) } }.filter { $0.record.belongs(to: service, account) }
        guard !found.isEmpty || files.allSatisfy({ $0.record != nil }) else { throw PlatformSecretsError.failed }
        return found
    }

    private func records() throws -> [(file: URL, record: Record)] {
        try files().map { found in
            guard let record = found.record else { throw PlatformSecretsError.failed }
            return (found.file, record)
        }
    }

    private func files() throws -> [(file: URL, record: Record?)] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        do {
            return try FileManager.default.contentsOfDirectory(atPath: folder.path)
                .map { folder.appendingPathComponent($0, isDirectory: false) }
                .filter { $0.pathExtension == Self.fileExtension }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
                .compactMap { file in
                    try Platform.current.regularFiles.withContents(of: file) { data in
                        data.map { (file, try? PropertyListDecoder().decode(Record.self, from: $0)) }
                    }
                }
        } catch {
            throw PlatformSecretsError.failed
        }
    }

    private func write(_ secret: Data, _ service: String, _ account: String, to file: URL) throws {
        guard let protected = protection.protect(secret, entropy: Self.entropy(service, account)) else { throw PlatformSecretsError.failed }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try encoder.encode(Record(service: service, account: account, secret: protected)).write(to: file, options: .atomic)
        } catch {
            throw PlatformSecretsError.failed
        }
    }
}
