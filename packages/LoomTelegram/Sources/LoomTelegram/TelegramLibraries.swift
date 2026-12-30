import Foundation
import LoomCore
import TelegramRust

public enum LoomTelegramLibraries {
    public static func mediaPicker(peek: @escaping (LoomCall) -> Void, commit: @escaping (String, String, Bool, Bool, LoomCall) -> Bool) -> LoomLibraries {
        let libraries = LoomLibraries([ui, app])
        libraries.bindAction("ui.peekMedia", peek)
        libraries.bindAction("ui.commitMedia") { (event: String, id: String, kind: String, silent: Bool, schedule: Bool, call: LoomCall) in
            call.send(event, [.bool(commit(id, kind, silent, schedule, call))])
        }
        return libraries
    }

    public static func requests(_ handle: @escaping (String, [Value], LoomCall) -> Void) -> LoomLibraries {
        let libraries = LoomLibraries([ui])
        libraries.implementAsync("ui.request") { input, call in
            guard case let .list(command) = input.first, let name = command.first?.asString else { return call.fail(.string("invalid")) }
            handle(name, Array(command.dropFirst()), call)
        }
        return libraries
    }

    public static func sectionControls(tabs: @escaping (@escaping (Value) -> Void) -> () -> Void,
                                       position: @escaping (@escaping (Value) -> Void) -> () -> Void,
                                       select: @escaping (Int) -> Void, setMain: @escaping (Int32) -> Void) -> LoomLibraries {
        let libraries = LoomLibraries([sectionsBar])
        libraries.implementSource("sectionsBar.tabs") { _, _, update in tabs(update) }
        libraries.implementSource("sectionsBar.position") { _, _, update in position(update) }
        libraries.implementAction("sectionsBar.select") { args, _ in args.first?.asInt.map(select) }
        libraries.implementAction("sectionsBar.setMain") { args, _ in
            guard case let .int(raw)? = args.first, let id = Int32(exactly: raw) else { return }
            setMain(id)
        }
        return libraries
    }

    public static func windowControls(pointer: @escaping (String) -> Value, hasScreencastPicker: @escaping () -> Bool) -> LoomLibraries {
        let libraries = LoomLibraries([ui])
        libraries.implement("ui.pointerState") { pointer($0.first?.asString ?? "") }
        libraries.implement("ui.hasScreencastPicker") { _ in .bool(hasScreencastPicker()) }
        return libraries
    }

    public static func library(_ name: String) -> LoomLibrary {
        guard let library = bundledCatalog.byName[name] else { preconditionFailure("Unknown Telegram Loom library: \(name)") }
        return library
    }

    public static func binding(_ name: String) -> String? { bundledCatalog.byName[name]?.binding }

    public static let declarations = bundledCatalog.declarations
    public static let shared: Set<String> = ["ui", "navigate", "format", "time", "text", "peers", "motion", "account"]

    public static func registry() -> LoomLibraries { bundledCatalog.registry() }

    #if DEBUG
    public static func compileCheckout(_ request: [UInt8]) -> [UInt8]? { telegram_compile_checkout(0, request, request.count).bytes }
    public static let repositoryPath = "packages/LoomTelegram/Sources/LoomTelegram/Resources/TelegramLibraries.json"
    public static func registry(catalog data: Data) throws -> LoomLibraries { try TelegramLibraryCatalog(data: data).registry() }
    #endif

    package static var bundledCatalogURL: URL {
        if let url = LoomTelegramResources.layoutResources?.appendingPathComponent("TelegramLibraries.json") ?? LoomTelegramResources.bundle.url(forResource: "TelegramLibraries", withExtension: "json") { return url }
        preconditionFailure("Missing bundled TelegramLibraries.json")
    }

    private static let bundledCatalog: TelegramLibraryCatalog = {
        do { return try TelegramLibraryCatalog(data: Data(contentsOf: bundledCatalogURL)) }
        catch { preconditionFailure("Invalid bundled TelegramLibraries.json: \(error)") }
    }()
}

package struct TelegramLibraryCatalog {
    private struct InvalidCatalog: Error, CustomStringConvertible { let description: String }

    private static let kinds: [String: LoomFunction.Kind] = ["action": .action, "async": .async, "pure": .pure, "source": .source]
    private static let sensitivities = Dictionary(uniqueKeysWithValues: LoomSensitivity.allCases.map { (String(describing: $0), $0) })

    private struct Fields {
        let record: LoomRecord

        init(_ value: Value) throws {
            guard case let .record(record) = value else { throw InvalidCatalog(description: "Expected a declaration") }
            self.record = record
        }

        func string(_ key: String) throws -> String? {
            guard let value = record[key], !value.isNull else { return nil }
            guard let text = value.asString else { throw InvalidCatalog(description: "Expected a string for \(key)") }
            return text
        }

        func strings(_ key: String) throws -> [String] {
            guard let value = record[key], !value.isNull else { return [] }
            guard let items = value.asList else { throw InvalidCatalog(description: "Expected a list for \(key)") }
            return try items.map {
                guard let text = $0.asString else { throw InvalidCatalog(description: "Expected strings in \(key)") }
                return text
            }
        }

        func sensitivity() throws -> LoomSensitivity? {
            guard let name = try string("sensitive") else { return nil }
            guard let value = sensitivities[name] else { throw InvalidCatalog(description: "Unknown sensitivity \(name)") }
            return value
        }

        func function(prefix: String, sensitive: LoomSensitivity?) throws -> LoomFunction {
            guard let name = record["name"]?.asString, let summary = record["summary"]?.asString,
                  let raw = record["kind"]?.asString, let kind = kinds[raw],
                  let access = LoomAccess.allCases.first(where: { $0.name == record["access"]?.asString }) else {
                throw InvalidCatalog(description: "Invalid function declaration in \(prefix)")
            }
            let parameters = try strings("parameters")
            let count = record["optional"] ?? .null
            guard case let .int(optional) = count.isNull ? .int(0) : count, (0...parameters.count).contains(optional) else {
                throw InvalidCatalog(description: "Invalid optional parameter count for \(prefix)\(name)")
            }
            return try LoomFunction(name.hasPrefix(prefix) ? name : prefix + name, parameters, parameterTypes: strings("parameterTypes"),
                                    optional: optional, kind: kind, access: access, returnType: string("returnType"), permission: string("permission"),
                                    example: string("example"), sensitive: sensitivity() ?? sensitive, summary: summary)
        }
    }

    private(set) var byName: [String: LoomLibrary] = [:]
    private(set) var declarations: [LoomLibrary] = []
    private let declared = LoomLibraries()

    package init(data: Data) throws {
        guard let entries = LoomJSON.decodeUTF8(data, maxBytes: 8 << 20, maxNodes: 500_000, maxDepth: 48, strict: true)?.asList else {
            throw InvalidCatalog(description: "Expected a JSON array of library declarations")
        }
        var registryOnly: [LoomLibrary] = []
        for entry in entries {
            let fields = try Fields(entry)
            guard let name = try fields.string("name"), let summary = try fields.string("summary"),
                  let functions = fields.record["functions"]?.asList else { throw InvalidCatalog(description: "Missing required library fields") }
            guard byName[name] == nil else { throw InvalidCatalog(description: "Duplicate library \(name)") }
            let sensitive = try fields.sensitivity()
            let prefix = name + "."
            let built = try functions.map { try Fields($0).function(prefix: prefix, sensitive: sensitive) }
            var seen = Set<String>()
            for function in built {
                let key = (function.kind == .async ? "async " : "sync ") + function.name
                guard seen.insert(key).inserted else { throw InvalidCatalog(description: "Duplicate function \(function.name)") }
            }
            let library = LoomLibrary(name: name, summary: summary, binding: try fields.string("binding"), functions: built)
            byName[name] = library
            switch try fields.string("scope") {
            case nil: declarations.append(library)
            case "registry": registryOnly.append(library)
            case "host": break
            case let scope?: throw InvalidCatalog(description: "Unknown scope \(scope)")
            }
        }
        for library in LoomLibraries.standard.libraries.values { declared.declare(library) }
        for library in declarations + registryOnly { declared.declare(library) }
    }

    package func registry() -> LoomLibraries { LoomLibraries.standard.merged(with: declared) }
}
