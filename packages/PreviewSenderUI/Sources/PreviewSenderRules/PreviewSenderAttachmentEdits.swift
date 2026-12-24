import Foundation

public final class PreviewSenderAttachmentEdits {
    private var attachments: [URL: UUID] = [:]
    private var current: UUID?
    private var isClosed = false

    public init() {}

    public func update(_ urls: [URL]) {
        guard !isClosed else { return }
        var updated: [URL: UUID] = [:]
        for url in urls {
            updated[url] = attachments[url] ?? updated[url] ?? UUID()
        }
        attachments = updated
    }

    public func key(_ url: URL) -> String {
        attachments[url]?.uuidString ?? UUID().uuidString
    }

    public func begin(for url: URL, urls: [URL]) -> PreviewSenderAttachmentEdit? {
        update(urls)
        guard !isClosed, let attachment = attachments[url] else { return nil }
        let current = UUID()
        self.current = current
        return PreviewSenderAttachmentEdit { [weak self] in
            guard let self, !self.isClosed else { return false }
            return self.current == current && self.attachments[url] == attachment
        }
    }

    public func close() {
        isClosed = true
        current = nil
        attachments.removeAll()
    }
}

public final class PreviewSenderAttachmentEdit {
    private enum Stage { case editing, committed, rendering, resolved }
    private var stage = Stage.editing
    private let isCurrent: () -> Bool

    public init(isCurrent: @escaping () -> Bool) { self.isCurrent = isCurrent }

    public var isActive: Bool { stage != .resolved && isCurrent() }

    private func advance(when allowed: Bool, to next: Stage) -> Bool {
        guard allowed, isCurrent() else { return false }
        stage = next
        return true
    }

    public func commit() -> Bool { advance(when: stage == .editing, to: .committed) }

    public func startRendering() -> Bool {
        if stage == .editing {
            stage = .resolved
            return false
        }
        return advance(when: stage == .committed, to: .rendering)
    }

    public func retryEditing() -> Bool { advance(when: stage == .rendering, to: .editing) }
    public func apply() -> Bool { advance(when: stage == .editing || stage == .rendering, to: .resolved) }
    public func cancel() -> Bool { advance(when: stage == .editing, to: .resolved) }
    public func discard() { stage = .resolved }
}
