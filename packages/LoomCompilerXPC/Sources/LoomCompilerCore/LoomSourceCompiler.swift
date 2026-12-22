import Foundation
import LoomCompiler
import LoomCompilerContract
import LoomCore
import LoomTelegram
import LoomTelegramAddons
import LoomTelegramAPI

public enum LoomCompileProfile {
    case screen
    case plugin
    case widget

    public var trustCeiling: LoomTrust {
        switch self {
        case .screen: return .app
        case .plugin: return .user
        case .widget: return .untrusted
        }
    }
}

private struct LoomModuleRefusal: Error, CustomStringConvertible {
    let description: String
}

public enum LoomSourceCompiler {
    private static let preludeCache = LoomCompiler.PreludeCache(capacity: 2)
    private static let addonPreludeCache = LoomCompiler.PreludeCache()

    public static func widgetModules(_ resolve: @escaping LoomModuleResolver) -> LoomModuleResolver {
        let lock = NSLock()
        var documents = Set<String>()
        var bytes = 0
        return { path, importer in
            let module = try resolve(path, importer)
            lock.lock()
            defer { lock.unlock() }
            if documents.insert(module.id).inserted { bytes += module.text.utf8.count }
            guard module.text.utf8.count <= LoomWidgetProfile.maximumSourceBytes, !module.text.utf8.contains(0),
                  !module.text.utf8.starts(with: Document.magic) else {
                throw LoomModuleRefusal(description: "widget modules are Loom source of at most 64 KiB each")
            }
            guard documents.count < LoomWidgetProfile.maximumPackageDocuments, bytes <= LoomWidgetProfile.maximumPackageBytes else {
                throw LoomModuleRefusal(description: "a widget package has at most \(LoomWidgetProfile.maximumPackageDocuments) documents and 256 KiB of source")
            }
            return module
        }
    }

    public static func compile(_ source: Data, profile: LoomCompileProfile, prelude: Data? = nil, trust: Int32, modules: LoomModuleResolver? = nil, sourceID: String? = nil, includeTelegramReads: Bool = false, shaderError: ((Document) -> (message: String, line: Int, column: Int)?)? = nil, report: ((String, String?, Int, Int, String) -> Void)? = nil) -> (bytes: Data?, map: Data?, warnings: Data?, message: String?, line: Int32, column: Int32) {
        guard source.count <= LoomCompilerXPCInterface.maximumSourceBytes, (prelude?.count ?? 0) <= LoomCompilerXPCInterface.maximumPreludeBytes else {
            return (nil, nil, nil, "input too large", 0, 0)
        }
        guard let text = String(data: source, encoding: .utf8), let rawTrust = UInt8(exactly: trust), let level = LoomTrust(rawValue: rawTrust), level <= profile.trustCeiling else {
            return (nil, nil, nil, "bad request", 0, 0)
        }
        guard LoomPlatform.allows(level) else { return (nil, nil, nil, LoomPlatform.untrustedContentUnavailable, 0, 0) }
        if profile == .widget, source.count > LoomWidgetProfile.maximumSourceBytes || source.starts(with: Document.magic) || source.contains(0) {
            return (nil, nil, nil, "widgets require at most 64 KiB of Loom source", 0, 0)
        }
        let preludeText = prelude.flatMap { String(data: $0, encoding: .utf8) }
        do {
            let libraries: LoomLibraries
            switch profile {
            case .widget: libraries = LoomWidgetProfile.libraries
            case .plugin: libraries = LoomPluginLibraries.declarations()
            case .screen:
                libraries = LoomTelegramLibraries.registry()
                if level == .app && includeTelegramReads { libraries.declare(TelegramReadLibrary.declaration) }
                if level == .app && libraries.libraries["finder"] == nil && text.contains("import finder") { libraries.declare(LoomTelegramLibraries.messageFinder) }
                if libraries.libraries["mock"] == nil && text.contains("import mock") { libraries.declare(LoomTelegramLibraries.mockups) }
            }
            var warnings: [(message: String, line: Int, column: Int)] = []
            let addon = profile != .screen
            let (document, map) = try LoomCompiler.compileWithSourceMap(text, prelude: addon ? LoomAddonPrelude.source : preludeText, preludeCache: addon ? addonPreludeCache : preludeCache, libraries: libraries, trust: level, modules: modules, sourceID: sourceID, warnings: {
                if warnings.count < LoomCompilerXPCInterface.maximumWarnings {
                    warnings.append(($0.message, $0.line, $0.column))
                    report?("warning", $0.file, $0.line, $0.column, $0.message)
                }
            })
            if level == .app, let failure = shaderError?(document) { return (nil, nil, nil, LoomCompilerXPCInterface.boundedDiagnostic(failure.message), Int32(clamping: failure.line), Int32(clamping: failure.column)) }
            if profile == .widget, let violation = LoomWidgetProfile.violation(document) { return (nil, nil, nil, LoomCompilerXPCInterface.boundedDiagnostic(violation), 0, 0) }
            let bytes = document.encoded()
            guard bytes.count <= LoomCompilerXPCInterface.maximumDocumentBytes else { return (nil, nil, nil, "the compiled screen is too large", 0, 0) }
            let ranges = LoomCompilerXPCInterface.encodeSourceMap(map)
            return (bytes, document.symbols?.attaching(to: ranges) ?? ranges, LoomCompilerXPCInterface.encodeWarnings(warnings), nil, 0, 0)
        } catch let e as CompileError {
            report?("error", e.file, e.line, e.column, e.message)
            return (nil, nil, nil, LoomCompilerXPCInterface.boundedDiagnostic(e.message), Int32(clamping: e.line), Int32(clamping: e.column))
        } catch {
            return (nil, nil, nil, LoomCompilerXPCInterface.boundedDiagnostic(String(describing: error)), 0, 0)
        }
    }
}
