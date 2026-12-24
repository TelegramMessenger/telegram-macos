import Foundation

package struct DraftSaves<Draft: Equatable> {
    package enum Step: Equatable { case save(after: TimeInterval), cancel, nothing }

    package var sendWindow: () -> Draft? = { nil }
    private var stored: Draft
    private var due: TimeInterval?

    package init(stored: Draft) { self.stored = stored }

    package func draft(field: Draft) -> Draft { sendWindow() ?? field }

    package func isUnsaved(_ draft: Draft) -> Bool { draft != stored }

    package mutating func didStore(_ draft: Draft) {
        stored = draft
        due = nil
    }

    package mutating func next(_ draft: Draft, isEmpty: Bool, force: Bool, now: TimeInterval) -> Step {
        let waiting = due
        due = nil
        guard force || isUnsaved(draft) else { return waiting == nil ? .nothing : .cancel }
        guard !force, !isEmpty else { return .save(after: 0) }
        let time = waiting ?? now + 10
        due = time
        return .save(after: max(0, time - now))
    }
}
