import Foundation
import FocusFilterCore

public protocol FocusFilterPersistence {
    func loadConfiguration() throws -> FocusFilterConfiguration
    func loadCatalog() throws -> FocusFilterCatalog
    func saveConfiguration(_ configuration: FocusFilterConfiguration) throws
    func saveCatalog(_ catalog: FocusFilterCatalog) throws
}

public final class FocusFilterFilePersistence: FocusFilterPersistence {
    private static let catalogFileName = "catalog.json"
    private let directory: URL
    private let fileManager: FileManager

    public init(directory: URL, fileManager: FileManager = .default) {
        self.directory = directory
        self.fileManager = fileManager
    }

    private enum ConfigurationStorageError: Error {
        case previouslySavedConfigurationMissing
    }

    private var configurationMarker: URL {
        directory.appendingPathComponent("configuration.saved")
    }

    public var catalogURL: URL {
        directory.appendingPathComponent(Self.catalogFileName)
    }

    public func loadConfiguration() throws -> FocusFilterConfiguration {
        let configuration: FocusFilterConfiguration
        do {
            configuration = try read("configuration.json")
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            if fileManager.fileExists(atPath: configurationMarker.path) {
                throw ConfigurationStorageError.previouslySavedConfigurationMissing
            }
            throw error
        }
        try? recordConfigurationPresence()
        return configuration
    }

    private func recordConfigurationPresence() throws {
        var isDirectory: ObjCBool = false
        if fileManager.fileExists(atPath: configurationMarker.path, isDirectory: &isDirectory) {
            guard !isDirectory.boolValue else { throw CocoaError(.fileWriteFileExists) }
            return
        }
        try Data().write(to: configurationMarker, options: .atomic)
    }

    public func loadCatalog() throws -> FocusFilterCatalog {
        try read(Self.catalogFileName)
    }

    public func saveConfiguration(_ configuration: FocusFilterConfiguration) throws {
        try write(configuration, name: "configuration.json", beforeReplacing: recordConfigurationPresence)
    }

    public func saveCatalog(_ catalog: FocusFilterCatalog) throws {
        try write(catalog, name: Self.catalogFileName)
    }

    private func read<Value: Decodable>(_ name: String) throws -> Value {
        let url = directory.appendingPathComponent(name)
        return try JSONDecoder().decode(Value.self, from: Data(contentsOf: url))
    }

    private func write<Value: Encodable>(_ value: Value, name: String, beforeReplacing: () throws -> Void = {}) throws {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let destination = directory.appendingPathComponent(name)
        let temporary = directory.appendingPathComponent(UUID().uuidString)
        try JSONEncoder().encode(value).write(to: temporary, options: .withoutOverwriting)
        defer { try? fileManager.removeItem(at: temporary) }
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temporary.path)
        try beforeReplacing()
        guard rename(temporary.path, destination.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}
