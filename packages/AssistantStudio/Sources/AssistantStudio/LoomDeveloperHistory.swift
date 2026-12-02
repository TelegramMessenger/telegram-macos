import Foundation

public final class LoomDeveloperHistory {
    public enum Change {
        case files(key: String, before: [String: Data?], after: [String: Data?])
        case settings(key: String, before: LoomDeveloperProjects.RunSettings, after: LoomDeveloperProjects.RunSettings)
        case project(key: String, folder: URL, trashed: URL?, existsAfter: Bool)
        case linked(folder: URL, linkedAfter: Bool)
        case screenDraft(key: String, before: String?, after: String?)

        var key: String {
            switch self {
            case let .files(key, _, _), let .settings(key, _, _), let .project(key, _, _, _), let .screenDraft(key, _, _): return key
            case let .linked(folder, _): return folder.standardizedFileURL.path
            }
        }
    }

    public struct Step {
        public let title: String
        public let change: Change
        public let isUndo: Bool
    }

    public static let maxSteps = 100
    public static let maxSnapshotBytes = 4 << 20

    public let undoManager = UndoManager()
    public var onApplied: ((Step) -> Void)?
    public var onFailure: ((String) -> Void)?
    public weak var screens: LoomDeveloperScreenRunner?
    private let projects: LoomDeveloperProjects
    private let runner: LoomDeveloperRunner

    public init(projects: LoomDeveloperProjects, runner: LoomDeveloperRunner) {
        self.projects = projects
        self.runner = runner
        undoManager.levelsOfUndo = Self.maxSteps
        undoManager.groupsByEvent = false
    }

    public var canUndo: Bool { undoManager.canUndo }
    public var canRedo: Bool { undoManager.canRedo }
    public var undoTitle: String { undoManager.undoActionName }
    public var redoTitle: String { undoManager.redoActionName }

    public func undo() {
        guard undoManager.canUndo else { return }
        undoManager.undo()
    }

    public func redo() {
        guard undoManager.canRedo else { return }
        undoManager.redo()
    }

    @discardableResult
    public func files<T>(_ title: String, key: String, paths: [String], _ body: () throws -> T) throws -> T {
        let before = projects.snapshot(key, paths: paths)
        let result = try body()
        let after = projects.snapshot(key, paths: paths)
        record(title, .files(key: key, before: before, after: after))
        return result
    }

    public func recordFiles(_ title: String, key: String, before: [String: Data?], after: [String: Data?]) {
        record(title, .files(key: key, before: before, after: after))
    }

    public func settings(_ title: String, key: String, _ body: () -> Void) {
        let before = projects.runSettings(key)
        body()
        record(title, .settings(key: key, before: before, after: projects.runSettings(key)))
    }

    public func deleteProject(_ title: String, key: String) throws {
        guard let project = projects.project(key) else { return }
        runner.uninstall(key)
        let trashed = try projects.delete(key)
        if project.linked {
            record(title, .linked(folder: project.folder, linkedAfter: false))
        } else {
            record(title, .project(key: key, folder: project.folder, trashed: trashed, existsAfter: false))
        }
    }

    public func recordScreenDraft(_ title: String, key: String, before: String?, after: String?) {
        guard before != after else { return }
        record(title, .screenDraft(key: key, before: before, after: after))
    }

    public func createdProject(_ title: String, project: LoomDeveloperProject) {
        if project.linked {
            record(title, .linked(folder: project.folder, linkedAfter: true))
        } else {
            record(title, .project(key: project.key, folder: project.folder, trashed: nil, existsAfter: true))
        }
    }

    private func record(_ title: String, _ change: Change) {
        if case let .files(_, before, after) = change {
            guard before.keys.contains(where: { before[$0] != after[$0] }) else { return }
            let size = before.values.reduce(0) { $0 + ($1?.count ?? 0) } + after.values.reduce(0) { $0 + ($1?.count ?? 0) }
            guard size <= Self.maxSnapshotBytes else {
                undoManager.removeAllActions()
                return
            }
        }
        register(title, change, undoing: true)
    }

    private func register(_ title: String, _ change: Change, undoing: Bool) {
        let grouping = !undoManager.isUndoing && !undoManager.isRedoing
        if grouping { undoManager.beginUndoGrouping() }
        undoManager.registerUndo(withTarget: self) { history in
            history.apply(title, change, toBefore: undoing)
        }
        undoManager.setActionName(title)
        if grouping { undoManager.endUndoGrouping() }
    }

    private func apply(_ title: String, _ change: Change, toBefore: Bool) {
        var applied = change
        do {
            switch change {
            case let .files(key, before, after):
                try projects.restore(key, snapshot: toBefore ? before : after)
            case let .settings(key, before, after):
                runner.apply(toBefore ? before : after, for: key)
            case let .project(key, folder, trashed, existsAfter):
                let shouldExist = toBefore ? !existsAfter : existsAfter
                if shouldExist {
                    guard let trashed else { throw StudioError("\(folder.lastPathComponent) is no longer in the Trash") }
                    try projects.restore(trashed: trashed, to: folder)
                    applied = .project(key: key, folder: folder, trashed: nil, existsAfter: existsAfter)
                } else {
                    runner.uninstall(key)
                    let moved = try projects.delete(key)
                    applied = .project(key: key, folder: folder, trashed: moved, existsAfter: existsAfter)
                }
            case let .screenDraft(key, before, after):
                guard let screens else { throw StudioError("Telegram screens are unavailable") }
                try screens.restoreDraft(key, text: toBefore ? before : after)
            case let .linked(folder, linkedAfter):
                let shouldLink = toBefore ? !linkedAfter : linkedAfter
                if shouldLink { _ = try projects.link(folder) } else { try projects.delete(folder.standardizedFileURL.path) }
            }
        } catch {
            onFailure?((error as? StudioError)?.description ?? (error as? LocalizedError)?.errorDescription ?? "\(error)")
            return
        }
        register(title, applied, undoing: !toBefore)
        onApplied?(Step(title: title, change: applied, isUndo: toBefore))
    }
}
