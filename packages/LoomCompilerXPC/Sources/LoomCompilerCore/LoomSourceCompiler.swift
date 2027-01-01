import Foundation
import LoomCompiler
import LoomCompilerContract
import LoomApp
import LoomTelegram
import LoomTelegramAddons
import LoomTelegramAPI

public struct LoomCompileOutput {
    public var bytes: Data?, map: Data?, warnings: [LoomCompileDiagnostic] = [], failure: LoomCompileDiagnostic?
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
                throw LoomCompileRefusal("widget modules are Loom source of at most 64 KiB each")
            }
            guard documents.count < LoomWidgetProfile.maximumPackageDocuments, bytes <= LoomWidgetProfile.maximumPackageBytes else {
                throw LoomCompileRefusal("a widget package has at most \(LoomWidgetProfile.maximumPackageDocuments) documents and 256 KiB of source")
            }
            return module
        }
    }

    public static func compile(_ source: Data, profile: LoomCompileProfile, prelude: Data? = nil, trust: Int32, modules: LoomModuleResolver? = nil, sourceID: String? = nil, includeTelegramReads: Bool = false, shaderError: ((Document) -> (message: String, line: Int, column: Int)?)? = nil, checks: Bool = false) -> LoomCompileOutput {
        func diagnostic(_ message: String, line: Int = 0, column: Int = 0, file: String? = nil, fix: LoomSourceFix? = nil, isError: Bool = true) -> LoomCompileDiagnostic {
            let file = file.flatMap { $0.utf8.count <= LoomCompileRequest.maximumPathBytes ? $0 : nil }
            return LoomCompileDiagnostic(isError: isError, file: file ?? sourceID ?? "", line: line, column: column, message: message, fix: file == nil ? fix : nil)
        }
        func refused(_ message: String) -> LoomCompileOutput { LoomCompileOutput(failure: diagnostic(message)) }
        guard source.count <= LoomCompilerXPCInterface.maximumSourceBytes, (prelude?.count ?? 0) <= LoomCompilerXPCInterface.maximumPreludeBytes else {
            return refused("input too large")
        }
        guard let text = String(data: source, encoding: .utf8), let rawTrust = UInt8(exactly: trust), let level = LoomTrust(rawValue: rawTrust), level <= profile.trustCeiling else {
            return refused("bad request")
        }
        guard LoomPlatform.allows(level) else { return refused(LoomPlatform.untrustedContentUnavailable) }
        if profile == .widget, source.count > LoomWidgetProfile.maximumSourceBytes || source.starts(with: Document.magic) || source.contains(0) {
            return refused("widgets require at most 64 KiB of Loom source")
        }
        let preludeText = prelude.flatMap { String(data: $0, encoding: .utf8) }
        do {
            let libraries: LoomLibraries
            switch profile {
            case .widget: libraries = LoomWidgetProfile.libraries
            case .plugin: libraries = LoomPluginLibraries.declarations()
            case .screen, .page:
                libraries = LoomTelegramLibraries.registry()
                if level == .app && includeTelegramReads { libraries.declare(TelegramReadLibrary.declaration) }
                if level == .app && libraries.libraries["finder"] == nil && text.contains("import finder") { libraries.declare(LoomTelegramLibraries.messageFinder) }
                if libraries.libraries["mock"] == nil && text.contains("import mock") { libraries.declare(LoomTelegramLibraries.mockups) }
            }
            var warnings: [LoomCompileDiagnostic] = []
            let addon = profile == .plugin || profile == .widget, prelude = addon ? LoomAddonPrelude.source : preludeText, preludeCache = addon ? addonPreludeCache : self.preludeCache
            let (document, map) = profile == .page ? (try LoomCompiler.compile(text, prelude: prelude, preludeCache: preludeCache, libraries: libraries, trust: level, modules: modules, sourceID: sourceID, prune: true), [:]) : try LoomCompiler.compileWithSourceMap(text, prelude: prelude, preludeCache: preludeCache, libraries: libraries, trust: level, modules: modules, sourceID: sourceID, performanceChecks: checks, warnings: {
                if warnings.count < LoomCompilerXPCInterface.maximumWarnings {
                    warnings.append(diagnostic($0.message, line: $0.line, column: $0.column, file: $0.file, fix: $0.fix, isError: false))
                }
            })
            if level == .app, let failure = shaderError?(document) { return LoomCompileOutput(failure: diagnostic(failure.message, line: failure.line, column: failure.column)) }
            if profile == .widget, let violation = LoomWidgetProfile.violation(document) { return refused(violation) }
            let bytes = document.encoded()
            guard bytes.count <= LoomCompilerXPCInterface.maximumDocumentBytes else { return refused("the compiled screen is too large") }
            let ranges = LoomCompilerXPCInterface.encodeSourceMap(map)
            return LoomCompileOutput(bytes: bytes, map: document.symbols?.attaching(to: ranges) ?? ranges, warnings: warnings)
        } catch let e as CompileError {
            return LoomCompileOutput(failure: diagnostic(e.message, line: e.line, column: e.column, file: e.file))
        } catch {
            return refused(String(describing: error))
        }
    }
}
