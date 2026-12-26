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
