import Foundation
import LoomAssetClient
import LoomAssetWire
import LoomCore
import LoomUI

public struct LoomPluginMetadataPending: Error, LocalizedError {
    public let inputs: [Data]

    public var errorDescription: String? { "Plugin metadata is still being prepared" }
}

public enum LoomPluginMetadata {
    public typealias Service = (Data) throws -> LoomAssetValue

    private static let lock = NSLock()
    private static var service: Service?
    private static var fixtureObject: ((Data) throws -> [String: Any])?
    private static let queue = DispatchQueue(label: "LoomPlugins.metadata", qos: .userInitiated)
    private static let prepared = PreparedValues(maximumEntries: 192, maximumBytes: 12 << 20)

    package static var usesService: Bool {
        currentService() != nil
    }

    static func installAssetService() {
        install { try LoomAssetClient.shared.value($0, operation: .pluginMetadata) }
    }

    @_spi(LoomPluginTools)
    public static func installService(_ parse: Service?) {
        install(parse)
    }

    private static func install(_ parse: Service?) {
        lock.lock()
        service = parse
        lock.unlock()
        prepared.removeAll()
    }

    private static func currentService() -> Service? {
        lock.lock()
        defer { lock.unlock() }
        return service
    }

    public static func decode<T: Decodable>(_ type: T.Type, from bytes: Data, installed: Bool = false) throws -> T {
        let userInfo = installed ? [LoomPluginManifest.installedIndex: true] : [:]
        guard let service = currentService() else {
            return try checked(type, from: bytes, userInfo: userInfo)
        }
        let value: LoomAssetValue
        if Thread.isMainThread {
            guard let outcome = prepared.value(bytes) else { throw LoomPluginMetadataPending(inputs: [bytes]) }
            value = try outcome.get()
        } else {
            value = try request(bytes, service: service)
        }
        return try LoomAssetMetadataDecoder.decode(type, from: value, userInfo: userInfo)
    }

    @_spi(LoomPluginTools)
    public static func installDeveloperFixtureParser(_ parse: ((Data) throws -> [String: Any])?) {
        lock.lock()
        fixtureObject = parse
        lock.unlock()
    }

    public static func developerObject(_ bytes: Data) throws -> [String: Any] {
        let invalid = LoomPluginError.invalid("Expected a JSON object within \(LoomPluginPackage.maxSource >> 10) KiB")
        guard bytes.count <= LoomPluginPackage.maxSource else { throw invalid }
        lock.lock()
        let parse = service
        let fixture = fixtureObject
        lock.unlock()
        guard let parse else {
            guard let fixture else { throw LoomPluginError.unavailable("The plugin metadata service is unavailable") }
            return try fixture(bytes)
        }
        let value: LoomAssetValue
        if let outcome = prepared.value(bytes) {
            guard case let .success(parsed) = outcome else { throw invalid }
            value = parsed
        } else {
            guard !Thread.isMainThread else { throw LoomPluginMetadataPending(inputs: [bytes]) }
            do {
                value = try request(bytes, service: parse)
                prepared.store(.success(value), for: bytes)
            } catch let error as LoomCompilation.Failure where error.transient {
                throw error
            } catch {
                prepared.store(.failure(.malformed), for: bytes)
                throw invalid
            }
        }
        guard let object = value.foundationObject as? [String: Any] else { throw invalid }
        return object
    }

    public static func decode<T: Decodable>(_ type: T.Type, from value: Value) throws -> T {
        guard let converted = LoomAssetValue(value, limits: .pluginMetadata) else { throw LoomAssetValuePayload.Failure.malformed }
        return try LoomAssetMetadataDecoder.decode(type, from: converted)
    }

    static func remember(_ input: Data, value: LoomAssetValue) {
        guard currentService() != nil else { return }
        prepared.store(.success(value), for: input)
    }

    public static func require(_ inputs: [Data]) throws {
        guard Thread.isMainThread, currentService() != nil else { return }
        let missing = inputs.filter { prepared.value($0) == nil }
        guard missing.isEmpty else { throw LoomPluginMetadataPending(inputs: missing) }
    }

    public static func prepare(_ inputs: [Data], completion: @escaping (Error?) -> Void) {
        guard let service = currentService() else { completion(nil); return }
        var seen = Set<Data>()
        let missing = inputs.filter { prepared.value($0) == nil && seen.insert($0).inserted }
        guard !missing.isEmpty else { completion(nil); return }
        guard missing.count <= prepared.maximumEntries,
              missing.reduce(0, { $0 + $1.count }) <= prepared.maximumBytes else {
            completion(LoomPluginError.budget("Plugin metadata exceeds its preparation limit"))
            return
        }
        queue.async {
            var failure: Error?
            for input in missing {
                do {
                    prepared.store(.success(try request(input, service: service)), for: input)
                } catch let error as LoomCompilation.Failure where error.transient {
                    failure = error
                    break
                } catch {
                    prepared.store(.failure(.malformed), for: input)
                }
            }
            DispatchQueue.main.async { completion(failure) }
        }
    }

    private static func request(_ bytes: Data, service: Service) throws -> LoomAssetValue {
        do {
            return try service(bytes)
        } catch let error as LoomAssetClient.Failure where error != .malformed {
            throw LoomCompilation.Failure(message: "Loom asset service is temporarily unavailable", transient: true)
        }
    }

    public static func checked<T: Decodable>(
        _ type: T.Type, from bytes: Data, maximumBytes: Int = 2 << 20, userInfo: [CodingUserInfoKey: Any] = [:]
    ) throws -> T {
        let limits = LoomAssetValuePayload.Limits.pluginMetadata
        guard let json = LoomJSON.decodeUTF8(bytes, maxBytes: maximumBytes, maxNodes: limits.nodes, maxDepth: limits.depth, uniqueKeys: true),
              let value = LoomAssetValue(json, limits: limits) else { throw LoomAssetValuePayload.Failure.malformed }
        return try LoomAssetMetadataDecoder.decode(type, from: value, userInfo: userInfo)
    }

    package static func readOptional<T: Decodable>(_ type: T.Type, at url: URL, upTo limit: Int) throws -> T? {
        guard let data = try? read(url, upTo: limit) else { return nil }
        do {
            return try decode(type, from: data)
        } catch let error as LoomCompilation.Failure where error.transient {
            throw error
        } catch {
            return nil
        }
    }

    package static func read(_ url: URL, upTo limit: Int) throws -> Data {
        let descriptor = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { file.closeFile() }
        var details = stat()
        guard fstat(descriptor, &details) == 0, details.st_mode & S_IFMT == S_IFREG,
              details.st_size >= 0, details.st_size <= limit else {
            throw LoomPluginError.invalid("Invalid metadata file or size")
        }
        let data = file.readData(ofLength: limit + 1)
        guard data.count <= limit else { throw LoomPluginError.invalid("Metadata exceeds its size limit") }
        return data
    }

    private final class PreparedValues {
        typealias Outcome = Result<LoomAssetValue, LoomAssetValuePayload.Failure>

        let maximumEntries: Int
        let maximumBytes: Int
        private let lock = NSLock()
        private var values: [Data: Outcome] = [:]
        private var order: [Data] = []
        private var bytes = 0

        init(maximumEntries: Int, maximumBytes: Int) {
            self.maximumEntries = maximumEntries
            self.maximumBytes = maximumBytes
        }

        func value(_ input: Data) -> Outcome? {
            lock.lock()
            defer { lock.unlock() }
            guard let outcome = values[input] else { return nil }
            if let index = order.firstIndex(of: input) {
                order.remove(at: index)
                order.append(input)
            }
            return outcome
        }

        func store(_ outcome: Outcome, for input: Data) {
            guard input.count <= maximumBytes else { return }
            lock.lock()
            defer { lock.unlock() }
            if values.updateValue(outcome, forKey: input) == nil {
                order.append(input)
                bytes += input.count
            }
            while order.count > maximumEntries || bytes > maximumBytes, !order.isEmpty {
                let oldest = order.removeFirst()
                values[oldest] = nil
                bytes -= oldest.count
            }
        }

        func removeAll() {
            lock.lock()
            values.removeAll()
            order.removeAll()
            bytes = 0
            lock.unlock()
        }
    }
}
