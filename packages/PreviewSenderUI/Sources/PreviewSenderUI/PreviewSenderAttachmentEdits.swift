import Foundation

final class PreviewSenderAttachmentEdits {
    private var attachments: [URL: UUID] = [:]
    private var current: UUID?
    private var isClosed = false

    func update(_ urls: [URL]) {
        guard !isClosed else { return }
        var updated: [URL: UUID] = [:]
        for url in urls {
            updated[url] = attachments[url] ?? updated[url] ?? UUID()
        }
        attachments = updated
    }

    func key(_ url: URL) -> String {
        attachments[url]?.uuidString ?? UUID().uuidString
    }

    func begin(for url: URL, urls: [URL]) -> PreviewSenderAttachmentEdit? {
        update(urls)
        guard !isClosed, let attachment = attachments[url] else { return nil }
        let current = UUID()
        self.current = current
        return PreviewSenderAttachmentEdit { [weak self] in
            guard let self, !self.isClosed else { return false }
            return self.current == current && self.attachments[url] == attachment
        }
    }

    func close() {
        isClosed = true
        current = nil
        attachments.removeAll()
    }
}

final class PreviewSenderAttachmentEdit {
    private enum Stage { case editing, committed, rendering, resolved }
    private var stage = Stage.editing
    private let isCurrent: () -> Bool

    init(isCurrent: @escaping () -> Bool) { self.isCurrent = isCurrent }

    var isActive: Bool { stage != .resolved && isCurrent() }

    private func advance(when allowed: Bool, to next: Stage) -> Bool {
        guard allowed, isCurrent() else { return false }
        stage = next
        return true
    }

    func commit() -> Bool { advance(when: stage == .editing, to: .committed) }

    func startRendering() -> Bool {
        if stage == .editing {
            stage = .resolved
            return false
        }
        return advance(when: stage == .committed, to: .rendering)
    }

    func retryEditing() -> Bool { advance(when: stage == .rendering, to: .editing) }
    func apply() -> Bool { advance(when: stage == .editing || stage == .rendering, to: .resolved) }
    func cancel() -> Bool { advance(when: stage == .editing, to: .resolved) }
    func discard() { stage = .resolved }
}
