import LoomCore

public struct LoomProtectedWordState {
    public enum Mode: String { case importWallet, enterRecoveryPhrase, enableBackup, verify }
    public enum Field: String { case empty, whitespace, mnemonic, unknown }
    public let value: Value

    public init(mode: Mode, fields: [Field], importing: Bool, pending: Bool, authorizing: Bool, verified: Bool, pasteable: Bool,
                indices: [Int], mismatches: [Int], suggestions: (index: Int, count: Int)?) {
        value = ["ready": true, "mode": .string(mode.rawValue), "words": .list(fields.map { .string($0.rawValue) }),
                 "isImporting": .bool(importing), "pending": .bool(pending), "authorizationPrompt": .bool(authorizing),
                 "didCompleteVerification": .bool(verified), "hasPasteboardText": .bool(pasteable),
                 "verificationIndices": .list(indices.map(Value.int)), "mismatchedIndices": .list(mismatches.map(Value.int)),
                 "suggestions": suggestions.map { ["index": .int($0.index), "chips": .int($0.count)] } ?? .null]
    }
}

public protocol LoomProtectedWords: AnyObject {
    func subscribe(_ call: LoomCall, _ update: @escaping (LoomProtectedWordState) -> Void) -> () -> Void
    func setWordCount(_ count: Int, call: LoomCall)
    func editWord(at index: Int, call: LoomCall)
    func applySuggestion(at index: Int, position: Int, call: LoomCall)
    func refreshSuggestions(at index: Int)
    func clipboardIsPhrase() -> Bool
    func refreshPasteboard()
    func paste(call: LoomCall)
    func pasteIntoWord(at index: Int, call: LoomCall)
    func clearWords(count: Int)
    func submit(call: LoomCall)
    func cancel()
}

public extension LoomProtectedWords {
    func installClipboard(in libraries: LoomLibraries) {
        libraries.implement("app.clipboardIsPhrase") { [weak self] _ in .bool(self?.clipboardIsPhrase() == true) }
    }

    func perform(_ request: LoomActionRequest, _ call: LoomCall) {
        switch request.fields {
        case .wordCount(let index): setWordCount(index, call: call)
        case .editWord(let index): editWord(at: index, call: call)
        case .applySuggestion(let index, let position): applySuggestion(at: index, position: position, call: call)
        case .wordSuggestions(let index): refreshSuggestions(at: index)
        case .wordClipboard: refreshPasteboard()
        case .pasteWords: paste(call: call)
        case .pasteIntoWord(let index): pasteIntoWord(at: index, call: call)
        case .clearWords(let index): clearWords(count: index)
        case .submitWords: submit(call: call)
        case .cancelWords: cancel()
        default: break
        }
    }
}
