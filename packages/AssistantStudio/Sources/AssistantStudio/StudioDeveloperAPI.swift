import Foundation
import LoomCore
import LoomPlugins

public enum StudioEvent {
    case toolStarted(name: String, params: [String: Any])
    case toolFinished(name: String, params: [String: Any], reply: [String: Any])
    case draftChanged(id: String, actor: String)
}

public final class StudioObservation {
    private var cancel: (() -> Void)?

    init(_ cancel: @escaping () -> Void) {
        self.cancel = cancel
    }

    public func invalidate() {
        cancel?()
        cancel = nil
    }

    deinit { invalidate() }
}

public struct StudioBuild {
    public let id: String
    public let name: String
    public let version: String
    public let digest: String
    public let permissions: [String]
    public let places: [String]
    public let budgets: [String: String]
    public let files: [String]
}

extension AssistantStudio {
    public func addObserver(_ handler: @escaping (StudioEvent) -> Void) -> StudioObservation {
        let key = UUID()
        observers[key] = handler
        return StudioObservation { [weak self] in self?.observers[key] = nil }
    }

    func notify(_ event: StudioEvent) {
        if case let .draftChanged(id, _) = event { prepareMetadata(id) }
        for handler in Array(observers.values) { handler(event) }
    }

    public var isDraftAvailable: Bool { environment.isDraftAvailable() }

    public var draftIDs: [String] { isDraftAvailable ? drafts.ids() : [] }

    public func hasDraft(_ id: String) -> Bool { isDraftAvailable && drafts.exists(id) }

    public func draftFiles(_ id: String) throws -> [String: Data] {
        try requireDraftAccess()
        guard DraftStore.validPluginID(id) else { throw StudioError("id must look like assistant.<lowercase-name>") }
        return try drafts.files(id)
    }

    public func draftText(_ id: String, path: String) -> String? {
        (try? draftFiles(id))?[path].map { String(decoding: $0, as: UTF8.self) }
    }

    public func isTested(_ id: String) -> Bool {
        guard let files = try? draftFiles(id) else { return false }
        return tested[id] == LoomPluginPackage.hash(files)
    }

    @discardableResult
    public func writeByUser(_ id: String, files changes: [String: String?], summary: String = "Edited by hand") throws -> StudioEdit? {
        try requireDraftAccess()
        guard DraftStore.validPluginID(id) else { throw StudioError("id must look like assistant.<lowercase-name>") }
        try ensureForeignFree(id)
        let before = drafts.exists(id) ? try drafts.files(id) : [:]
        let current = before.mapValues { String(decoding: $0, as: UTF8.self) }
        let effective = changes.filter { current[$0.key] != $0.value }
        guard !effective.isEmpty else { return nil }
        let after = try drafts.updated(id, files: before, changes: effective.mapValues { $0.map { Data($0.utf8) } })
        let edit = try edits.record(id, actor: "user", summary: summary, before: before, after: after, coalesce: true) {
            try drafts.replace(id, files: after)
        }
        notify(.draftChanged(id: id, actor: "user"))
        return edit
    }

    @discardableResult
    public func importAsset(_ id: String, name: String, data: Data) throws -> String {
        try requireDraftAccess()
        guard !name.contains("/") else { throw StudioError.denied("Invalid image name") }
        let path = "assets/" + name
        guard DraftStore.allowedPath(path) else { throw StudioError.denied("Images go to assets/<name>.png or .jpg") }
        try ensureForeignFree(id)
        let before = try drafts.files(id)
        let after = try drafts.updated(id, files: before, changes: [path: data])
        try edits.record(id, actor: "user", summary: "Added \(path)", before: before, after: after) {
            try drafts.replace(id, files: after)
        }
        notify(.draftChanged(id: id, actor: "user"))
        return path
    }

    public func editHistory(_ id: String) -> [StudioEdit] {
        isDraftAvailable ? edits.entries(id) : []
    }

    @discardableResult
    public func undoEdit(_ id: String, seq: Int) throws -> [String: Data] {
        try requireDraftAccess()
        guard let entry = edits.entries(id).first(where: { $0.seq == seq }) else { throw StudioError("no change \(seq) in \(id)", kind: "missing") }
        guard let restored = edits.before(id, seq: seq) else { throw StudioError("change \(seq) is no longer stored", kind: "missing") }
        try ensureForeignFree(id)
        let before = drafts.exists(id) ? try drafts.files(id) : [:]
        try edits.record(id, actor: "undo", summary: "Undid: " + entry.summary, before: before, after: restored, undoFrom: seq) {
            if restored.isEmpty {
                try drafts.remove(id)
            } else {
                try drafts.replace(id, files: restored)
            }
        }
        tested[id] = nil
        notify(.draftChanged(id: id, actor: "undo"))
        return restored
    }

    public func build(_ id: String) throws -> StudioBuild {
        let (package, stamped) = try self.package(id, files: try draftFiles(id))
        let files = DraftStore.packageFiles(stamped)
        return StudioBuild(id: id, name: package.manifest.name, version: package.manifest.version.description, digest: LoomPluginPackage.hash(files),
                           permissions: package.manifest.requestedGrants.sorted(),
                           places: package.manifest.places(localize: environment.localize),
                           budgets: package.budgetSummary, files: files.keys.sorted())
    }

    public func exportPackage(_ id: String, sign: LoomPluginArchive.Sign? = nil, verifier: LoomPluginPackage.VerifySignature? = nil) throws -> LoomPluginExport {
        let (_, stamped) = try self.package(id, files: try draftFiles(id))
        return try LoomPluginArchive.export(files: DraftStore.packageFiles(stamped), sign: sign, verifier: verifier, compile: environment.compile)
    }

    public func compilePackage(_ id: String) throws -> LoomPluginPackage {
        try self.package(id, files: try draftFiles(id)).0
    }

    public static func starters() -> [(kind: String, summary: String)] {
        StudioTemplates.kinds.map { ($0.kind, $0.summary) }
    }

    private func requireDraftAccess() throws {
        guard isDraftAvailable else { throw StudioError.unavailable("The developer project is unavailable") }
    }

    private func ensureForeignFree(_ id: String) throws {
        if let record = environment.registry()?.record(id), origin(of: id) == nil, ledger.item(id) == nil {
            throw StudioError.denied("an add-on \"\(record.manifest.name)\" with id \(id) is installed and wasn't made by the assistant; use another id")
        }
    }
}
