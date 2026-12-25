import Foundation

public final class PortableUndoManager {
    private struct Group {
        var name = ""
        var actions: [() -> Void] = []
    }

    private typealias Groups = ReferenceWritableKeyPath<PortableUndoManager, [Group]>

    public var groupsByEvent = true
    public var levelsOfUndo = 0 {
        didSet {
            keepLevels(\.undoGroups)
            keepLevels(\.redoGroups)
        }
    }

    public private(set) var groupingLevel = 0
    public private(set) var isUndoing = false
    public private(set) var isRedoing = false
    private var open = Group()
    private var openedByEvent = false
    private var eventEnded = false
    private var undoGroups: [Group] = []
    private var redoGroups: [Group] = []

    public init() {}

    private var isRecording: Bool { !isUndoing && !isRedoing }
    private var hasOpenActions: Bool { isRecording && !open.actions.isEmpty }

    public var canUndo: Bool { hasOpenActions || !undoGroups.isEmpty }
    public var canRedo: Bool { !redoGroups.isEmpty }
    public var undoActionName: String { hasOpenActions ? open.name : undoGroups.last?.name ?? "" }
    public var redoActionName: String { redoGroups.last?.name ?? "" }

    public func setActionName(_ name: String) {
        if groupingLevel > 0 { open.name = name }
    }

    public func registerUndo<Target: AnyObject>(withTarget target: Target, handler: @escaping (Target) -> Void) {
        if groupingLevel == 0 {
            guard groupsByEvent else { return assertionFailure("An undo action needs an open group when groupsByEvent is off") }
            beginEventGroup()
        }
        if isRecording { redoGroups.removeAll() }
        open.actions.append { [weak target] in target.map(handler) }
    }

    public func beginUndoGrouping() {
        if groupingLevel == 0, groupsByEvent { beginEventGroup() }
        groupingLevel += 1
    }

    public func endUndoGrouping() {
        guard groupingLevel > 0 else { return assertionFailure("No undo group is open") }
        groupingLevel -= 1
        if groupingLevel == 1, eventEnded { groupingLevel = 0 }
        if groupingLevel == 0 { close(onto: \.undoGroups) }
    }

    public func undo() { replay(\.undoGroups, onto: \.redoGroups, marking: \.isUndoing) }
    public func redo() { replay(\.redoGroups, onto: \.undoGroups, marking: \.isRedoing) }

    public func removeAllActions() {
        undoGroups.removeAll()
        redoGroups.removeAll()
        open.actions.removeAll()
    }

    private func beginEventGroup() {
        groupingLevel = 1
        openedByEvent = true
        RunLoop.current.perform { [weak self] in self?.endEvent() }
    }

    private func endEvent() {
        guard openedByEvent else { return }
        if groupingLevel == 1 { endUndoGrouping() } else { eventEnded = true }
    }

    private func replay(_ source: Groups, onto target: Groups, marking flag: ReferenceWritableKeyPath<PortableUndoManager, Bool>) {
        if groupingLevel == 1, isRecording { endUndoGrouping() }
        guard groupingLevel == 0 else { return assertionFailure("Undo and redo need every group closed") }
        guard let group = self[keyPath: source].popLast() else { return }
        open.name = group.name
        groupingLevel = 1
        self[keyPath: flag] = true
        for action in group.actions.reversed() { action() }
        self[keyPath: flag] = false
        groupingLevel = 0
        close(onto: target)
    }

    private func close(onto target: Groups) {
        if !open.actions.isEmpty {
            self[keyPath: target].append(open)
            keepLevels(target)
        }
        open = Group()
        openedByEvent = false
        eventEnded = false
    }

    private func keepLevels(_ groups: Groups) {
        guard levelsOfUndo > 0 else { return }
        self[keyPath: groups].removeFirst(max(0, self[keyPath: groups].count - levelsOfUndo))
    }
}
