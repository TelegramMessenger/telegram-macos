import Foundation
import LoomCompiler
import LoomCore
import LoomUI

public struct LoomDeveloperScreen: Equatable {
    public let id: String
    public let group: String
    public let note: String?
    public let overridden: Bool
    public let refusal: String?

    public init(id: String, group: String, note: String? = nil, overridden: Bool, refusal: String?) {
        self.id = id
        self.group = group
        self.note = note
        self.overridden = overridden
        self.refusal = refusal
    }

    public var file: String { id + ".loom" }
}

public protocol LoomDeveloperScreenHost: AnyObject {
    var canApply: Bool { get }
    func screens() -> [LoomDeveloperScreen]
    func screen(_ id: String) -> LoomDeveloperScreen?
    func source(of id: String) -> String?
    func check(id: String, source: String) -> [LoomDeveloperDiagnostic]
    func apply(id: String, source: String) throws
    func revert(id: String) throws
}

public final class LoomDeveloperResolverScreens: LoomDeveloperScreenHost {
    private let resolver: () -> LoomScreenResolver
    private let bundled: () -> [String: URL]
    private let notes: () -> [String: String]
    private var lastDocument: (id: String, document: Document)?

    public init(resolver: @escaping () -> LoomScreenResolver, bundled: @escaping () -> [String: URL], notes: @escaping () -> [String: String] = { [:] }) {
        self.resolver = resolver
        self.bundled = bundled
        self.notes = notes
    }

    public var canApply: Bool { resolver().directory != nil }

    public func screens() -> [LoomDeveloperScreen] {
        let resolver = self.resolver()
        let notes = self.notes()
        let overrides = Set(((resolver.directory.flatMap { try? FileManager.default.contentsOfDirectory(atPath: $0.path) }) ?? [])
            .filter { $0.hasSuffix(".loom") }.map { ($0 as NSString).deletingPathExtension })
        return bundled().filter { $0.value.pathExtension == "loom" }.sorted { $0.key < $1.key }.map { id, url in
            LoomDeveloperScreen(id: id, group: Self.group(url), note: notes[id], overridden: overrides.contains(id) && resolver.activeOverrideSource(id: id) != nil,
                                refusal: resolver.directory == nil ? Self.noFolder : (resolver.isLocked(id) ? Self.locked(id) : nil))
        }
    }

    public func screen(_ id: String) -> LoomDeveloperScreen? {
        guard let url = bundled()[id], url.pathExtension == "loom" else { return nil }
        let resolver = self.resolver()
        return LoomDeveloperScreen(id: id, group: Self.group(url), note: notes()[id], overridden: resolver.activeOverrideSource(id: id) != nil,
                                   refusal: refusal(id, resolver: resolver))
    }

    static func group(_ url: URL) -> String {
        if let bundle = url.pathComponents.last(where: { $0.hasSuffix(".bundle") }) {
            return bundle.components(separatedBy: "_").first ?? bundle
        }
        let parts = url.pathComponents
        if let sources = parts.lastIndex(of: "Sources"), sources + 1 < parts.count { return parts[sources + 1] }
        return ""
    }

    static let noFolder = "This build has no override folder, so screens are read-only here."

    static func locked(_ id: String) -> String { "\(id) is a locked screen and can't be changed" }

    private func refusal(_ id: String, resolver: LoomScreenResolver) -> String? {
        if resolver.directory == nil { return Self.noFolder }
        return resolver.changeRefusal(id: id, bundled: bundledDocument(of: id))
    }

    public func source(of id: String) -> String? {
        if let active = resolver().activeOverrideSource(id: id) { return active }
        guard let url = bundled()[id], url.pathExtension == "loom" else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    func bundledDocument(of id: String) -> Document? {
        if let cached = lastDocument, cached.id == id { return cached.document }
        guard let url = bundled()[id] else { return nil }
        let binary = url.deletingPathExtension().appendingPathExtension("loomb")
        let resolver = self.resolver()
        let file = url.standardizedFileURL.resolvingSymlinksInPath()
        let document = (try? Document(data: Data(contentsOf: binary), limits: .bundled))
            ?? (try? String(contentsOf: file, encoding: .utf8)).flatMap {
                try? LoomCompilation.document($0, prelude: resolver.prelude, libraries: resolver.libraries, trust: .app,
                                              modules: LoomModules.fileResolver(root: file.deletingLastPathComponent()), sourceID: file.path)
            }
        lastDocument = document.map { (id, $0) }
        return document
    }

    public func check(id: String, source: String) -> [LoomDeveloperDiagnostic] {
        let file = id + ".loom"
        let resolver = self.resolver()
        guard let bundled = bundledDocument(of: id) else {
            return [LoomDeveloperDiagnostic(file: file, line: 0, column: 0, message: "\(id) is not a bundled screen")]
        }
        if let refusal = refusal(id, resolver: resolver) {
            return [LoomDeveloperDiagnostic(file: file, line: 0, column: 0, message: refusal)]
        }
        let libraries = resolver.overrideLibraries
        let sourceID = resolver.directory?.appendingPathComponent(file).standardizedFileURL.resolvingSymlinksInPath().path
        do {
            let candidate = try LoomCompilation.document(source, prelude: resolver.effectivePrelude, libraries: libraries, trust: resolver.documentTrust,
                                                         modules: screenModules(id, resolver: resolver), sourceID: sourceID)
            if let problem = libraries.violation(candidate, trust: resolver.documentTrust) ?? LoomScreenResolver.contractViolation(candidate, against: bundled) {
                return [LoomDeveloperDiagnostic(file: file, line: 0, column: 0, message: problem)]
            }
            return []
        } catch let error as CompileError {
            return [LoomDeveloperDiagnostic(file: file, line: error.line, column: error.column, message: error.message)]
        } catch let error as LoomCompilation.Failure {
            return [LoomDeveloperDiagnostic(file: file, line: error.line, column: error.column, message: error.message)]
        } catch {
            return [LoomDeveloperDiagnostic(file: file, line: 0, column: 0, message: (error as? LocalizedError)?.errorDescription ?? "\(error)")]
        }
    }

    public func apply(id: String, source: String) throws {
        let resolver = self.resolver()
        let base = bundled()[id].flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        let served = ServedModules()
        let sourceID = resolver.directory?.appendingPathComponent(id + ".loom").standardizedFileURL.resolvingSymlinksInPath().path
        _ = try? LoomCompilation.document(source, prelude: resolver.effectivePrelude, libraries: resolver.overrideLibraries, trust: resolver.documentTrust,
                                          modules: screenModules(id, resolver: resolver, served: served), sourceID: sourceID)
        for (name, text) in served.files.sorted(by: { $0.key < $1.key }) {
            try writeModule(name, text: text, resolver: resolver)
        }
        try resolver.writeOverride(id: id, source: source, request: "", baseSource: base)
    }

    private final class ServedModules {
        var files: [String: String] = [:]
    }

    private func screenModules(_ id: String, resolver: LoomScreenResolver, served: ServedModules? = nil) -> LoomModuleResolver? {
        let bundledModules = bundled()[id].map { LoomModules.fileResolver(root: $0.deletingLastPathComponent()) }
        let overrideModules = resolver.overrideModuleResolver
        guard bundledModules != nil || overrideModules != nil else { return nil }
        return { path, _ in
            if let bundledModules, let module = try? bundledModules(path, nil) {
                served?.files[(module.id as NSString).lastPathComponent] = module.text
                return module
            }
            guard let overrideModules else { throw LoomOverrideError("module \(path) is not next to this screen") }
            return try overrideModules(path, nil)
        }
    }

    private func writeModule(_ name: String, text: String, resolver: LoomScreenResolver) throws {
        guard let directory = resolver.directory, name.hasSuffix(".loom"), !name.hasPrefix("."), !name.contains("/") else {
            throw LoomOverrideError("bad module name \(name)")
        }
        guard bundled()[String(name.dropLast(".loom".count))] == nil else { return }
        let data = Data(text.utf8)
        let signature = resolver.signer?.signature(fileName: name, data: data)
        if signature == nil && resolver.requireSignatures { throw LoomOverrideError("no signing key") }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        let signatureURL = LoomScreenResolver.signatureURL(url)
        if let signature {
            try LoomOverrideSigner.encode(signature).write(to: signatureURL, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: signatureURL)
        }
    }

    public func revert(id: String) throws {
        try resolver().removeOverride(id: id)
    }
}

public final class LoomDeveloperScreenRunner: LoomDeveloperKindRunner {
    public let kind = LoomDeveloperKind.screen
    public private(set) var phase: LoomDeveloperRunner.Phase = .stopped
    public private(set) var runningKey: String?
    public private(set) var diagnostics: [LoomDeveloperDiagnostic] = []
    public var onChange: (() -> Void)?
    public let host: LoomDeveloperScreenHost
    public let drafts: URL
    private var journal = LoomDeveloperLog()

    public init(host: LoomDeveloperScreenHost, drafts: URL) {
        self.host = host
        self.drafts = drafts
    }

    public var log: [LoomDeveloperLogLine] { journal.lines }

    public static func key(_ id: String) -> String { LoomDeveloperKind.screen.key(id) }

    private func draftURL(_ id: String) -> URL? {
        guard LoomScreenResolver.isValidScreenId(id) else { return nil }
        return drafts.appendingPathComponent(id + ".loom")
    }

    public func hasDraft(_ key: String) -> Bool {
        draftURL(LoomDeveloperKind.id(key)).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
    }

    public func draftText(_ key: String) -> String? {
        guard let url = draftURL(LoomDeveloperKind.id(key)), let data = try? LoomDeveloperProjects.readBounded(url, limit: LoomRuntimeLimits.sourceBytes) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    public func restoreDraft(_ key: String, text: String?) throws {
        let id = LoomDeveloperKind.id(key)
        guard let url = draftURL(id) else { throw StudioError("\(id) is not a bundled screen") }
        if let text {
            try FileManager.default.createDirectory(at: drafts, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url, options: .atomic)
        } else if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        check(key)
    }

    public func text(_ key: String) -> String {
        let id = LoomDeveloperKind.id(key)
        if let url = draftURL(id), let draft = try? LoomDeveloperProjects.readBounded(url, limit: LoomRuntimeLimits.sourceBytes) {
            return String(decoding: draft, as: UTF8.self)
        }
        return host.source(of: id) ?? ""
    }

    public func save(_ key: String, text: String, byAssistant: Bool = false) throws {
        let id = LoomDeveloperKind.id(key)
        guard let url = draftURL(id), host.screen(id) != nil else { throw StudioError("\(id) is not a bundled screen") }
        if let refusal = host.screen(id)?.refusal { throw StudioError.denied(refusal) }
        let data = Data(text.utf8)
        guard data.count <= LoomRuntimeLimits.sourceBytes else { throw StudioError.budget("\(id).loom is over \(LoomRuntimeLimits.sourceBytes / 1024) KB") }
        try FileManager.default.createDirectory(at: drafts, withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        if byAssistant {
            journal.append("The assistant changed \(id); the change is not applied yet")
        }
        if runningKey == key && !byAssistant {
            apply(key, reason: "Applied the saved change")
        } else {
            check(key)
        }
    }

    public func discardDraft(_ key: String) {
        let id = LoomDeveloperKind.id(key)
        guard let url = draftURL(id), FileManager.default.fileExists(atPath: url.path) else { return }
        try? FileManager.default.removeItem(at: url)
        journal.append("Discarded the change that was not applied to \(id)")
        check(key)
    }

    public func history(_ key: String) -> [URL] {
        let folder = historyFolder(LoomDeveloperKind.id(key))
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "loom" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    private func historyFolder(_ id: String) -> URL {
        drafts.appendingPathComponent("History", isDirectory: true).appendingPathComponent(id, isDirectory: true)
    }

    private static let historyLimit = 20

    private func remember(_ id: String, source: String) {
        let folder = historyFolder(id)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = String(format: "%013.0f", Date().timeIntervalSince1970 * 1000)
        try? Data(source.utf8).write(to: folder.appendingPathComponent(stamp + ".loom"), options: .atomic)
        for old in history(LoomDeveloperKind.screen.key(id)).dropFirst(Self.historyLimit) {
            try? FileManager.default.removeItem(at: old)
        }
    }

    public func check(_ key: String) {
        diagnostics = host.check(id: LoomDeveloperKind.id(key), source: text(key))
        onChange?()
    }

    public func run(_ key: String) {
        if let runningKey, runningKey != key { stop() }
        runningKey = key
        apply(key, reason: nil)
    }

    private func apply(_ key: String, reason: String?) {
        let id = LoomDeveloperKind.id(key)
        let source = text(key)
        diagnostics = host.check(id: id, source: source)
        if let first = diagnostics.first {
            phase = .failed
            journal.append("\(first.location): \(first.message)", error: true)
            onChange?()
            return
        }
        do {
            try host.apply(id: id, source: source)
            if let url = draftURL(id) { try? FileManager.default.removeItem(at: url) }
            remember(id, source: source)
            phase = .running
            journal.append((reason ?? "Applied") + " · \(id)")
        } catch {
            phase = .failed
            journal.append(LoomDeveloperRunner.describe(error), error: true)
        }
        onChange?()
    }

    public func stop() {
        guard let key = runningKey else { return }
        runningKey = nil
        phase = .stopped
        journal.append("Stopped applying changes to \(LoomDeveloperKind.id(key))")
        onChange?()
    }

    public func revert(_ key: String) throws {
        let id = LoomDeveloperKind.id(key)
        if runningKey == key { stop() }
        if let refusal = host.screen(id)?.refusal { throw StudioError.denied(refusal) }
        try host.revert(id: id)
        if let url = draftURL(id) { try? FileManager.default.removeItem(at: url) }
        diagnostics = []
        journal.append("Reverted \(id) to the bundled screen")
        onChange?()
    }

    public func clearLog() {
        journal.clear()
        onChange?()
    }

    public func assistantContext(_ key: String, file: String, dirty: Bool) -> String? {
        let id = LoomDeveloperKind.id(key)
        guard let screen = host.screen(id) else { return nil }
        var lines = [
            "[The user is working in Loom Developer on Telegram's own screen “\(id)”: the file \(file) is the screen's override, and Run applies it to the running app.",
            "Open file: \(file)\(dirty ? " (unsaved edits in the editor)" : "")\(hasDraft(key) ? ", a saved change not applied yet, at \(draftURL(id)?.path ?? "")" : "")",
            "Override: \(screen.overridden ? "applied" : "none, the bundled screen is shown"). Run state: \(phase(of: key).rawValue).",
        ]
        if let refusal = screen.refusal { lines.append("This screen can't be changed: \(refusal)") }
        if hasDraft(key), let applied = host.source(of: id), let diff = LoomTextMerge.unifiedDiff(from: applied, to: text(key), name: file) {
            lines.append("Change not applied yet:\n" + String(diff.prefix(4000)))
        }
        lines += LoomDeveloperRunner.errorLines(diagnostics, log: log)
        lines.append("Requests are about this screen: read it with loom_read_screen (id \(id)) and change it with loom_edit_screen for small edits or loom_write_screen for the whole source. While Loom Developer has the screen open, those writes become the editor's draft and are not applied: the user applies them with Run, or asks you to, and then you call loom_write_screen or loom_edit_screen again with apply set to true, which asks the user to confirm. Every change must keep the bundled screen's state slots. Don't use the add-on tools for screens.]")
        return lines.joined(separator: "\n")
    }
}
