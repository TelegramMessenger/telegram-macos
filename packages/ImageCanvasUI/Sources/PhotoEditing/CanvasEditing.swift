import Foundation

public protocol CanvasElement: Equatable {
    var id: Int64 { get }
    var typedText: String? { get }
    var color: CanvasColor? { get }
    var sizeValue: CGFloat? { get }
    mutating func setColor(_ color: CanvasColor)
    mutating func setSizeValue(_ size: CGFloat)
}

public struct CanvasEditing<Stroke: Equatable, Element: CanvasElement> {
    public struct Snapshot: Equatable {
        public let touches: [Stroke]
        public let entities: [Element]

        public init(touches: [Stroke], entities: [Element]) {
            self.touches = touches
            self.entities = entities
        }
    }

    public enum HistoryDirection { case undo, redo }
    public enum SettingTarget { case element, tool }

    public private(set) var settings: CanvasToolSettings
    public var touches: [Stroke]
    public var entities: [Element]
    public var selectedEntityId: Int64?
    public private(set) var editingEntityId: Int64?
    public private(set) var undo: [Snapshot] = []
    public private(set) var redo: [Snapshot] = []
    private var originalTextEntity: Element?
    private var isContinuousChange = false

    public init(settings: CanvasToolSettings, touches: [Stroke], entities: [Element]) {
        self.settings = settings
        self.touches = touches
        self.entities = entities
    }

    public var tool: CanvasTool { settings.tool }
    public var toolState: CanvasToolState { settings[tool] }
    public var drawingColor: CanvasColor { settings[tool.hasColor ? tool : .pen].color }
    public var currentColor: CanvasColor { selectedEntity?.color ?? drawingColor }
    public var currentSizeValue: CGFloat? { selectedEntity == nil ? toolState.size : selectedEntity?.sizeValue }
    public var canUndo: Bool { !undo.isEmpty }
    public var canRedo: Bool { !redo.isEmpty }
    public var canClear: Bool { !touches.isEmpty || !entities.isEmpty }
    public var snapshot: Snapshot { Snapshot(touches: touches, entities: entities) }
    public var selectedEntity: Element? { (editingEntityId ?? selectedEntityId).flatMap(entity) }

    public func entity(_ id: Int64) -> Element? { entities.first(where: { $0.id == id }) }

    public mutating func updateEntity(_ id: Int64, _ change: (inout Element) -> Void) {
        if let index = entities.firstIndex(where: { $0.id == id }) { change(&entities[index]) }
    }

    private var snapshotWithoutTyping: Snapshot {
        guard let id = editingEntityId else { return snapshot }
        var committed = self
        if let originalTextEntity {
            committed.updateEntity(id) { $0 = originalTextEntity }
        } else {
            committed.entities.removeAll { $0.id == id }
        }
        return committed.snapshot
    }

    public mutating func beginStep() {
        undo.append(snapshotWithoutTyping)
        undo.removeFirst(max(0, undo.count - 100))
        redo.removeAll()
    }

    public mutating func update(undoable: Bool, _ change: (inout Self) -> Void) {
        if undoable { beginStep() }
        change(&self)
        if let id = selectedEntityId, entity(id) == nil { selectedEntityId = nil }
    }

    public mutating func restore(_ direction: HistoryDirection) -> Bool {
        guard editingEntityId == nil, let restored = direction == .undo ? undo.popLast() : redo.popLast() else { return false }
        if direction == .undo { redo.append(snapshot) } else { undo.append(snapshot) }
        update(undoable: false) { ($0.touches, $0.entities) = (restored.touches, restored.entities) }
        return true
    }

    private mutating func updateContinuously(_ id: Int64, final: Bool, _ change: (inout Element) -> Void) {
        update(undoable: !isContinuousChange && editingEntityId == nil) { $0.updateEntity(id, change) }
        isContinuousChange = !final
    }

    public mutating func endContinuousChange() { isContinuousChange = false }

    public mutating func startDrawing(with tool: CanvasTool?) {
        update(undoable: false) { state in
            if let tool { state.settings.tool = tool }
            state.selectedEntityId = nil
        }
    }

    public mutating func setSize(_ size: CGFloat, final: Bool) -> SettingTarget {
        let size = max(0, min(1, size))
        if let id = selectedEntity?.id {
            updateContinuously(id, final: final) { $0.setSizeValue(size) }
            return .element
        }
        settings[tool].size = size
        return .tool
    }

    public mutating func setColor(_ color: CanvasColor, final: Bool) -> SettingTarget {
        if let entity = selectedEntity, entity.color != nil {
            updateContinuously(entity.id, final: final) { $0.setColor(color) }
            return .element
        }
        startDrawing(with: tool.hasColor ? tool : .pen)
        settings[tool].color = color
        return .tool
    }

    public mutating func add(_ entity: Element) {
        update(undoable: true) { state in
            state.entities.append(entity)
            state.selectedEntityId = entity.id
        }
    }

    public mutating func delete(_ id: Int64) {
        update(undoable: true) { state in state.entities.removeAll { $0.id == id } }
    }

    public mutating func deleteSelected() -> Bool {
        guard editingEntityId == nil, let id = selectedEntityId else { return false }
        delete(id)
        return true
    }

    public mutating func clear() -> Bool {
        guard canClear else { return false }
        update(undoable: true) { ($0.touches, $0.entities) = ([], []) }
        return true
    }

    public mutating func moveToFront(_ id: Int64) {
        update(undoable: true) { state in
            if let index = state.entities.firstIndex(where: { $0.id == id }) {
                state.entities.append(state.entities.remove(at: index))
            }
        }
    }

    public mutating func changeSelected(_ change: (inout Element) -> Void) -> Bool {
        guard let id = selectedEntity?.id else { return false }
        update(undoable: true) { $0.updateEntity(id, change) }
        return true
    }

    public mutating func changeSelectedText(_ change: (inout Element) -> Void) -> Bool {
        guard let entity = selectedEntity, entity.typedText != nil else { return false }
        update(undoable: editingEntityId == nil) { $0.updateEntity(entity.id, change) }
        return true
    }

    public mutating func startText(_ entity: Element) {
        entities.append(entity)
        selectedEntityId = entity.id
        editingEntityId = entity.id
    }

    public mutating func editText(_ id: Int64) -> Bool {
        guard editingEntityId == nil, let entity = entity(id), entity.typedText != nil else { return false }
        originalTextEntity = entity
        selectedEntityId = id
        editingEntityId = id
        return true
    }

    public mutating func finishText(commit: Bool) -> Bool {
        guard let id = editingEntityId else { return false }
        if commit, let entity = entity(id) {
            let isEmpty = entity.typedText?.isEmpty == true
            if (isEmpty ? nil : entity) != originalTextEntity { beginStep() }
            if isEmpty { entities.removeAll { $0.id == id } }
        } else {
            entities = snapshotWithoutTyping.entities
        }
        originalTextEntity = nil
        editingEntityId = nil
        selectedEntityId = entity(id)?.id
        return true
    }
}
