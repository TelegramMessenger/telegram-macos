public struct PhotoEditSession<Edit: Equatable> {
    public struct Choice: Equatable {
        public let number: Int
    }

    public struct Save {
        public let edit: Edit
        fileprivate let number: Int
        fileprivate let choice: Choice
    }

    public enum Outcome { case saved, failed, overtaken, ignored }

    private enum Phase: Equatable { case editing, saving(Int), closed }

    private var phase = Phase.editing
    private var choice = Choice(number: 0)
    private var saves = 0

    public init() {}

    public var isEditing: Bool { phase == .editing }
    public var isClosed: Bool { phase == .closed }
    public var isSaving: Bool { !isEditing && !isClosed }

    public mutating func choose() -> Choice {
        choice = Choice(number: choice.number + 1)
        return choice
    }

    public func isCurrent(_ choice: Choice) -> Bool { !isClosed && choice == self.choice }

    public mutating func save(_ edit: Edit) -> Save {
        saves += 1
        if !isClosed { phase = .saving(saves) }
        return Save(edit: edit, number: saves, choice: choice)
    }

    public func isRunning(_ save: Save) -> Bool { phase == .saving(save.number) }

    public func isCurrent(_ save: Save, with edit: Edit) -> Bool {
        isRunning(save) && save.choice == choice && save.edit == edit
    }

    public mutating func finish(_ save: Save, succeeded: Bool, with edit: Edit) -> Outcome {
        guard isRunning(save) else { return .ignored }
        let isCurrent = succeeded && isCurrent(save, with: edit)
        phase = .editing
        return isCurrent ? .saved : succeeded ? .overtaken : .failed
    }

    public mutating func cancelSave() {
        if isSaving { phase = .editing }
    }

    public mutating func close() -> Bool {
        guard !isClosed else { return false }
        phase = .closed
        return true
    }
}
