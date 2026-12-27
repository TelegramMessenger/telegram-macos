import Foundation

package struct DraftSaves<Draft: Equatable> {
    package enum Step: Equatable { case save(after: TimeInterval), keep, cancel, nothing }

    package var sendWindow: () -> Draft? = { nil }
    package var isSending = false { didSet { if isSending, stored != empty { mayBeCleared = true } } }
    package var isTaken = false
    private let empty: Draft
    package private(set) var stored: Draft
    private var mayBeCleared = false
    private var due: TimeInterval?

    package init(stored: Draft) {
        empty = stored
        self.stored = stored
    }

    package func draft(field: Draft) -> Draft { sendWindow() ?? field }

    package func isUnsaved(_ draft: Draft) -> Bool { mayBeCleared || draft != stored }

    package func canTake(over field: Draft, isCleared: Bool) -> Bool { sendWindow() == nil && !isUnsaved(field) && (!isCleared || isTaken) }

    package mutating func didStore(_ draft: Draft, isTaken: Bool = false) {
        self.isTaken = isTaken
        stored = draft
        mayBeCleared = isSending && draft != empty
        due = nil
    }

    package mutating func next(_ draft: Draft, isEmpty: Bool, force: Bool, now: TimeInterval) -> Step {
        let waiting = due
        due = nil
        guard force || isUnsaved(draft) else { return waiting == nil ? .nothing : .cancel }
        guard isUnsaved(draft) else { return .keep }
        guard !force, !isEmpty else { return .save(after: 0) }
        let time = waiting ?? now + 10
        due = time
        return .save(after: max(0, time - now))
    }
}
