import Foundation
import InputView
import LocalAgent

final class AIAssistantComposerDraft {
    struct State: Codable {
        var revision = UUID()
        var input = ChatTextInputState()
        var files: [AIAssistantRecord.ComposerFile] = []
        var pastes: [Int: String] = [:]
        var document: Data?
        var documentFiles: [AIAssistantRecord.ComposerFile]?

        var isEmpty: Bool { input.inputText.isEmpty && files.isEmpty && document == nil }
    }

    private let file: URL
    private let persistent: Bool
    private var scheduled: DispatchWorkItem?
    private(set) var state = State()
    private(set) var dirty = false
    private(set) var available = true

    static func file(in directory: URL) -> URL {
        directory.appendingPathComponent("composer.json")
    }

    init(directory: URL, persistent: Bool) {
        self.file = Self.file(in: directory)
        self.persistent = persistent
        reload()
    }

    func reload() {
        guard persistent, !dirty, FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            state = try JSONDecoder().decode(State.self, from: AIAssistantEncryptedStorage.read(from: file))
            available = true
        } catch {
            available = false
        }
    }

    func update(input: ChatTextInputState, pastes: [Int: String]) {
        guard available, state.input != input || state.pastes != pastes else { return }
        state.revision = UUID()
        state.input = input
        state.pastes = pastes
        dirty = true
        scheduled?.cancel()
        let save = DispatchWorkItem { [weak self] in self?.flush() }
        scheduled = save
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: save)
    }

    func setFiles(_ files: [AIAssistantRecord.ComposerFile]) {
        guard available, state.files != files else { return }
        state.revision = UUID()
        state.files = files
        dirty = true
        flush()
    }

    func setDocument(_ document: Data?, files: [AIAssistantRecord.ComposerFile]) {
        guard available, state.document != document || (state.documentFiles ?? []) != files else { return }
        state.revision = UUID()
        state.document = document
        state.documentFiles = files.isEmpty ? nil : files
        dirty = true
        flush()
    }

    func submit(_ enqueue: (UUID) -> Bool) -> Bool {
        flush()
        guard available, !dirty, enqueue(state.revision) else { return false }
        clear()
        return true
    }

    func clearIfSubmitted(in history: AIAssistantHistory) {
        if !state.isEmpty, history.records.contains(where: { $0.composerRevision == state.revision }) {
            clear()
        }
    }

    func clear() {
        guard available else { return }
        state = State()
        dirty = true
        flush()
    }

    func flush() {
        scheduled?.cancel()
        scheduled = nil
        guard dirty, available else { return }
        if persistent {
            guard !AIAssistantEncryptedStorage.isLocked else { return }
            do {
                if state.isEmpty {
                    if FileManager.default.fileExists(atPath: file.path) {
                        try FileManager.default.removeItem(at: file)
                    }
                } else {
                    try AIAssistantEncryptedStorage.write(JSONEncoder().encode(state), to: file)
                }
            } catch {
                return
            }
        }
        dirty = false
    }
}
