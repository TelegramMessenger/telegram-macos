import Foundation
import LoomCore
import LoomUI
import LoomCompilerXPC

public final class LoomWidgetCompiler {
    public enum Outcome {
        case ready(Document)
        case failed(String)
    }

    public static let sourceID = "widget"
    public static let shared = LoomWidgetCompiler(compilePackage: { package in
        guard LoomCompilerClient.isServiceBundled else {
            throw LoomCompilation.Failure(message: "the Loom compiler service is unavailable")
        }
        return try LoomWidgetCompiler.compile(package, client: .shared)
    })

    public static func compile(_ package: LoomWidgetPackage, client: LoomCompilerClient) throws -> Document {
        if package.isSingleFile { return try client.compileWidget(package.source).document }
        return try client.compileWidget(package.source, sourceID: package.entry, modules: { try package.module($0, importer: $1) }).document
    }

    public static let cacheLimit = 32

    public static func validate(_ document: Document) throws {
        try LoomWidgetProfile.validate(document)
    }

    private let compile: (LoomWidgetPackage) throws -> Document
    private let queue = DispatchQueue(label: "loom-widget-compiler", qos: .userInitiated)
    private var cache: [String: Outcome] = [:]
    private var order: [String] = []
    private var waiting: [String: [(Outcome) -> Void]] = [:]

    public init(compilePackage: @escaping (LoomWidgetPackage) throws -> Document) {
        self.compile = compilePackage
    }

    public convenience init(compile: @escaping (String) throws -> Document) {
        self.init(compilePackage: { package in
            guard package.isSingleFile else { throw LoomCompilation.Failure(message: "this compiler takes single-file widgets") }
            return try compile(package.source)
        })
    }

    private let lock = NSLock()

    #if LOOM_BENCH
    public func seed(_ source: String, document: Document) {
        lock.lock()
        store(source, .ready(document))
        lock.unlock()
    }
    #endif

    public func cached(_ key: String) -> Outcome? {
        lock.lock()
        defer { lock.unlock() }
        return cache[key]
    }

    public func document(_ source: String, completion: @escaping (Outcome) -> Void) {
        document(.single(source), completion: completion)
    }

    public func document(_ package: LoomWidgetPackage, completion: @escaping (Outcome) -> Void) {
        let key = package.key
        lock.lock()
        if let outcome = cache[key] {
            lock.unlock()
            DispatchQueue.main.async { completion(outcome) }
            return
        }
        if waiting[key] != nil {
            waiting[key]?.append(completion)
            lock.unlock()
            return
        }
        waiting[key] = [completion]
        lock.unlock()
        let compile = self.compile
        queue.async { [weak self] in
            var transient = false
            let outcome: Outcome
            do {
                let document = try compile(package)
                try LoomWidgetCompiler.validate(document)
                outcome = .ready(document)
            } catch let failure as LoomCompilation.Failure {
                outcome = .failed(failure.message)
                transient = failure.transient
            } catch {
                outcome = .failed(String(describing: error))
            }
            guard let self else { return }
            self.lock.lock()
            if !transient { self.store(key, outcome) }
            let callbacks = self.waiting.removeValue(forKey: key) ?? []
            self.lock.unlock()
            DispatchQueue.main.async {
                for callback in callbacks { callback(outcome) }
            }
        }
    }

    private func store(_ key: String, _ outcome: Outcome) {
        cache[key] = outcome
        order.append(key)
        if order.count > LoomWidgetCompiler.cacheLimit {
            cache.removeValue(forKey: order.removeFirst())
        }
    }
}
