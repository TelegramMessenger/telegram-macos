import Foundation
import LoomCompiler
@_spi(CompilerService) import LoomCompilerXPC
import LoomCore
import LoomTelegram
import LoomTelegramAddons
import LoomTelegramAPI
import LoomUI

public final class LoomCompileSession: NSObject, LoomCompileServiceXPC {
    private static let preludeCache = LoomCompiler.PreludeCache(capacity: 2)
    private static let addonPreludeCache = LoomCompiler.PreludeCache()
    public static let stackSize = 64 * 1024 * 1024

    public override init() {
        LoomTelegramModules.register()
        super.init()
    }

    public func editSource(_ source: Data, edit: Data, reply: @escaping (Data?, String?) -> Void) {
        guard source.count <= LoomCompilerXPCInterface.maximumSourceBytes, edit.count <= 1 << 20,
              let text = String(data: source, encoding: .utf8), let fields = try? JSONDecoder().decode([String: String].self, from: edit) else {
            return reply(nil, "Invalid structural edit")
        }
        let thread = Thread {
            do { reply(Data(try LoomElementSource.edit(text, fields).utf8), nil) }
            catch { reply(nil, LoomCompilerXPCInterface.boundedDiagnostic(String(describing: error))) }
        }
        start(thread)
    }

    public func parseDeveloperRequest(_ data: Data, reply: @escaping (String?, String?, String?, [String: String]?) -> Void) {
        #if !APP_STORE
        struct Request: Decodable {
            let v: Int
            let id, method: String
            let token: String?
            let params: [String: String]
        }
        guard data.count <= 8 << 20, let request = try? JSONDecoder().decode(Request.self, from: data),
              request.v == 1, (1...64).contains(request.id.utf8.count), request.method.utf8.count <= 32,
              (request.token?.utf8.count ?? 0) <= 64, request.params.count <= 4,
              request.params.keys.allSatisfy({ $0.utf8.count <= 16 }) else {
            return reply(nil, nil, nil, nil)
        }
        reply(request.id, request.method, request.token, request.params)
        #else
        reply(nil, nil, nil, nil)
        #endif
    }

    public func ping(reply: @escaping (Bool) -> Void) { reply(true) }

    public func compile(_ source: Data, prelude: Data?, trust: Int32, includeTelegramReads: Bool, reply: @escaping (Data?, Data?, Data?, String?, Int32, Int32) -> Void) {
        compileOnWorker(source, prelude: prelude, trust: trust, includeTelegramReads: includeTelegramReads, modules: nil, sourceID: nil, reply: reply)
    }

    public func compileWithModules(_ source: Data, prelude: Data?, trust: Int32, includeTelegramReads: Bool, modules: LoomCompileModulesXPC, sourceID: String?, reply: @escaping (Data?, Data?, Data?, String?, Int32, Int32) -> Void) {
        compileOnWorker(source, prelude: prelude, trust: trust, includeTelegramReads: includeTelegramReads,
                        modules: Self.resolve(modules), sourceID: sourceID, reply: reply)
    }

    public func compileWidget(_ source: Data, reply: @escaping (Data?, Data?, Data?, String?, Int32, Int32) -> Void) {
        compileOnWorker(source, prelude: nil, trust: Int32(LoomTrust.untrusted.rawValue), includeTelegramReads: false,
                        modules: nil, sourceID: "widget", widget: true, reply: reply)
    }

    public func compileWidgetPackage(_ source: Data, modules: LoomCompileModulesXPC, sourceID: String, reply: @escaping (Data?, Data?, Data?, String?, Int32, Int32) -> Void) {
        compileOnWorker(source, prelude: nil, trust: Int32(LoomTrust.untrusted.rawValue), includeTelegramReads: false,
                        modules: Self.widgetModules(Self.resolve(modules)), sourceID: sourceID, widget: true, reply: reply)
    }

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
                throw LoomCompilation.Failure(message: "widget modules are Loom source of at most 64 KiB each")
            }
            guard documents.count < LoomWidgetProfile.maximumPackageDocuments, bytes <= LoomWidgetProfile.maximumPackageBytes else {
                throw LoomCompilation.Failure(message: "a widget package has at most \(LoomWidgetProfile.maximumPackageDocuments) documents and 256 KiB of source")
            }
            return module
        }
    }

    public func compilePlugin(_ source: Data, modules: LoomCompileModulesXPC, sourceID: String, reply: @escaping (Data?, Data?, Data?, String?, Int32, Int32) -> Void) {
        compileOnWorker(source, prelude: nil, trust: Int32(LoomTrust.user.rawValue), includeTelegramReads: false,
                        modules: Self.resolve(modules), sourceID: sourceID, plugin: true, reply: reply)
    }

    public func diagnoseDeveloperPlugin(_ source: Data, modules: LoomCompileModulesXPC, sourceID: String, reply: @escaping ([[String: String]]?) -> Void) {
        #if !APP_STORE
        guard sourceID.utf8.count <= 4096 else { reply(nil); return }
        var reports: [[String: String]] = []
        func report(_ severity: String, _ file: String?, _ line: Int, _ column: Int, _ message: String) {
            reports.append(["severity": severity, "file": file.flatMap { $0.utf8.count <= 4096 ? $0 : nil } ?? sourceID,
                            "line": String(line), "column": String(column), "message": LoomCompilerXPCInterface.boundedDiagnostic(message)])
        }
        compileOnWorker(source, prelude: nil, trust: Int32(LoomTrust.user.rawValue), includeTelegramReads: false,
                        modules: Self.resolve(modules), sourceID: sourceID, plugin: true, report: report) { _, _, _, message, line, column in
            if let message, reports.last?["severity"] != "error" { report("error", sourceID, Int(line), Int(column), message) }
            reply(reports)
        }
        #else
        reply(nil)
        #endif
    }

    private static func resolve(_ modules: LoomCompileModulesXPC) -> LoomModuleResolver {
        { path, importer in
            let response = LoomCompilerReply<Result<LoomModuleSource, LoomCompilation.Failure>>()
            modules.resolve(path, importer: importer) { id, data, message in
                if let id, let data, data.count <= LoomCompilerXPCInterface.maximumModuleBytes,
                   let text = String(data: data, encoding: .utf8) {
                    response.resolve(.success(LoomModuleSource(id: id, text: text)))
                } else {
                    response.resolve(.failure(LoomCompilation.Failure(message: message ?? "invalid module response")))
                }
            }
            guard let result = response.wait(timeout: LoomCompilerXPCInterface.moduleTimeout) else {
                throw LoomCompilation.Failure(message: "the module resolver timed out")
            }
            return try result.get()
        }
    }

    private func compileOnWorker(_ source: Data, prelude: Data?, trust: Int32, includeTelegramReads: Bool, modules: LoomModuleResolver?, sourceID: String?, plugin: Bool = false, widget: Bool = false, report: ((String, String?, Int, Int, String) -> Void)? = nil, reply: @escaping (Data?, Data?, Data?, String?, Int32, Int32) -> Void) {
        let thread = Thread {
            let result = LoomCompileSession.run(source, prelude: prelude, trust: trust, modules: modules, sourceID: sourceID, includeTelegramReads: includeTelegramReads, plugin: plugin, widget: widget, report: report)
            reply(result.bytes, result.map, result.warnings, result.message, result.line, result.column)
        }
        start(thread, priority: .userInitiated)
    }

    func start(_ thread: Thread, priority: QualityOfService = .default) {
        thread.stackSize = Self.stackSize
        thread.qualityOfService = priority
        thread.start()
    }

    public static func run(_ source: Data, prelude: Data?, trust: Int32, modules: LoomModuleResolver? = nil, sourceID: String? = nil, includeTelegramReads: Bool = false, plugin: Bool = false, widget: Bool = false, report: ((String, String?, Int, Int, String) -> Void)? = nil) -> (bytes: Data?, map: Data?, warnings: Data?, message: String?, line: Int32, column: Int32) {
        guard source.count <= LoomCompilerXPCInterface.maximumSourceBytes, (prelude?.count ?? 0) <= LoomCompilerXPCInterface.maximumPreludeBytes else {
            return (nil, nil, nil, "input too large", 0, 0)
        }
        guard let text = String(data: source, encoding: .utf8), let rawTrust = UInt8(exactly: trust), let level = LoomTrust(rawValue: rawTrust) else {
            return (nil, nil, nil, "bad request", 0, 0)
        }
        guard LoomPlatform.allows(plugin ? .user : level) else { return (nil, nil, nil, LoomPlatform.untrustedContentUnavailable, 0, 0) }
        if widget, source.count > LoomWidgetProfile.maximumSourceBytes || source.starts(with: Document.magic) || source.contains(0) {
            return (nil, nil, nil, "widgets require at most 64 KiB of Loom source", 0, 0)
        }
        let preludeText = prelude.flatMap { String(data: $0, encoding: .utf8) }
        let watchdog = DispatchWorkItem { _exit(3) }
        DispatchQueue.global().asyncAfter(deadline: .now() + LoomCompilerXPCInterface.requestWatchdog, execute: watchdog)
        defer { watchdog.cancel() }
        do {
            let libraries = widget ? LoomWidgetProfile.libraries : plugin ? LoomPluginLibraries.declarations() : LoomTelegramLibraries.registry()
            if level == .app && includeTelegramReads { libraries.declare(TelegramReadLibrary.declaration) }
            if level == .app && !plugin && libraries.libraries["finder"] == nil && text.contains("import finder") { libraries.declare(LoomTelegramLibraries.messageFinder) }
            if !widget && !plugin && libraries.libraries["mock"] == nil && text.contains("import mock") { libraries.declare(LoomTelegramLibraries.mockups) }
            var warnings: [(message: String, line: Int, column: Int)] = []
            let addon = plugin || widget
            let (document, map) = try LoomCompiler.compileWithSourceMap(text, prelude: addon ? LoomAddonPrelude.source : preludeText, preludeCache: addon ? addonPreludeCache : preludeCache, libraries: libraries, trust: level, modules: modules, sourceID: sourceID, warnings: {
                if warnings.count < LoomCompilerXPCInterface.maximumWarnings {
                    warnings.append(($0.message, $0.line, $0.column))
                    report?("warning", $0.file, $0.line, $0.column, $0.message)
                }
            })
            if !plugin, level == .app, let failure = LoomShaders.compileError(document) { return (nil, nil, nil, LoomCompilerXPCInterface.boundedDiagnostic(failure.message), Int32(clamping: failure.line), Int32(clamping: failure.column)) }
            if widget { try LoomWidgetProfile.validate(document) }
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

public final class LoomCompileService: NSObject, NSXPCListenerDelegate {
    private static var retained: LoomCompileService?

    public static func run() -> Never {
        guard ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil else {
            NSLog("LoomCompileService refuses to run outside the app sandbox")
            exit(2)
        }
        let delegate = LoomCompileService()
        retained = delegate
        let listener = NSXPCListener.service()
        listener.delegate = delegate
        listener.resume()
        exit(0)
    }

    public func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = LoomCompilerXPCInterface.service()
        connection.exportedObject = LoomCompileSession()
        connection.resume()
        return true
    }
}
