import Foundation
import LoomCompiler
@_spi(CompilerService) import LoomCompilerContract
import LoomCompilerCore
import LoomCompilerXPC
import LoomCore
import LoomTelegram
import LoomUI

public final class LoomCompileSession: NSObject, LoomCompileServiceXPC {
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
                        modules: LoomSourceCompiler.widgetModules(Self.resolve(modules)), sourceID: sourceID, widget: true, reply: reply)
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
        let watchdog = DispatchWorkItem { _exit(3) }
        DispatchQueue.global().asyncAfter(deadline: .now() + LoomCompilerXPCInterface.requestWatchdog, execute: watchdog)
        defer { watchdog.cancel() }
        return LoomSourceCompiler.compile(source, profile: widget ? .widget : plugin ? .plugin : .screen, prelude: prelude, trust: trust, modules: modules, sourceID: sourceID,
                                          includeTelegramReads: includeTelegramReads, shaderError: { LoomShaders.compileError($0) }, report: report)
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
