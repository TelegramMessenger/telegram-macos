import Foundation
@_exported import LoomCompilerContract

@objc public protocol LoomCompileModulesXPC {
    func resolve(_ path: String, importer: String?, reply: @escaping (String?, Data?, String?) -> Void)
}

@objc public protocol LoomCompileServiceXPC {
    func editSource(_ source: Data, edit: Data, reply: @escaping (Data?, String?) -> Void)
    func editSkin(_ source: Data, edit: Data, reply: @escaping (Data?, String?) -> Void)
    func compileSkin(_ source: Data, build: Int, reply: @escaping (Data?, String?) -> Void)
    func compileWidget(_ source: Data, reply: @escaping (Data?, Data?, Data?, String?, Int32, Int32) -> Void)
    func compileWidgetPackage(_ source: Data, modules: LoomCompileModulesXPC, sourceID: String, reply: @escaping (Data?, Data?, Data?, String?, Int32, Int32) -> Void)
    func compilePlugin(_ source: Data, modules: LoomCompileModulesXPC, sourceID: String, reply: @escaping (Data?, Data?, Data?, String?, Int32, Int32) -> Void)
    func diagnoseDeveloperPlugin(_ source: Data, modules: LoomCompileModulesXPC, sourceID: String, reply: @escaping ([[String: String]]?) -> Void)
    func parseDeveloperRequest(_ data: Data, reply: @escaping (String?, String?, String?, [String: String]?) -> Void)
    func ping(reply: @escaping (Bool) -> Void)
    func compile(_ source: Data, prelude: Data?, trust: Int32, includeTelegramReads: Bool, reply: @escaping (Data?, Data?, Data?, String?, Int32, Int32) -> Void)
    func compileWithModules(_ source: Data, prelude: Data?, trust: Int32, includeTelegramReads: Bool, modules: LoomCompileModulesXPC, sourceID: String?, reply: @escaping (Data?, Data?, Data?, String?, Int32, Int32) -> Void)
}

extension LoomCompilerXPCInterface {
    public static let serviceName = "ru.keepcoder.Telegram.LoomCompile"
    public static let bundleName = "LoomCompileService.xpc"

    public static func service() -> NSXPCInterface {
        let interface = NSXPCInterface(with: LoomCompileServiceXPC.self)
        #if !APP_STORE
        let fields = NSSet(array: [NSDictionary.self, NSString.self]) as! Set<AnyHashable>
        interface.setClasses(fields, for: #selector(LoomCompileServiceXPC.parseDeveloperRequest(_:reply:)), argumentIndex: 3, ofReply: true)
        let reports = NSSet(array: [NSArray.self, NSDictionary.self, NSString.self]) as! Set<AnyHashable>
        interface.setClasses(reports, for: #selector(LoomCompileServiceXPC.diagnoseDeveloperPlugin(_:modules:sourceID:reply:)), argumentIndex: 0, ofReply: true)
        interface.setInterface(NSXPCInterface(with: LoomCompileModulesXPC.self),
                               for: #selector(LoomCompileServiceXPC.diagnoseDeveloperPlugin(_:modules:sourceID:reply:)),
                               argumentIndex: 1, ofReply: false)
        #endif
        interface.setInterface(NSXPCInterface(with: LoomCompileModulesXPC.self),
                               for: #selector(LoomCompileServiceXPC.compileWithModules(_:prelude:trust:includeTelegramReads:modules:sourceID:reply:)),
                               argumentIndex: 4, ofReply: false)
        interface.setInterface(NSXPCInterface(with: LoomCompileModulesXPC.self),
                               for: #selector(LoomCompileServiceXPC.compilePlugin(_:modules:sourceID:reply:)),
                               argumentIndex: 1, ofReply: false)
        interface.setInterface(NSXPCInterface(with: LoomCompileModulesXPC.self),
                               for: #selector(LoomCompileServiceXPC.compileWidgetPackage(_:modules:sourceID:reply:)),
                               argumentIndex: 1, ofReply: false)
        return interface
    }
}

@_spi(CompilerService) public final class LoomCompilerReply<Value> {
    private let lock = NSLock()
    private let ready = DispatchSemaphore(value: 0)
    private var result: Value?

    public init() {}

    public func resolve(_ value: Value) {
        lock.lock()
        guard result == nil else {
            lock.unlock()
            return
        }
        result = value
        lock.unlock()
        ready.signal()
    }

    public func wait(timeout: TimeInterval) -> Value? {
        guard ready.wait(timeout: .now() + timeout) == .success else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return result
    }
}
