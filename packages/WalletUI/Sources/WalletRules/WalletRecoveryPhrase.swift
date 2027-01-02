import Foundation

package enum WalletRecoveryPasteResult: Equatable {
    case unchanged
    case invalidCount
    case inserted(Range<Int>)
}

package func walletDistributeRecoveryWords(_ state: inout WalletImportState, index: Int, words: [String], verification: Bool) -> WalletRecoveryPasteResult {
    if verification {
        let inserted = words.prefix(state.words.count - index)
        guard !inserted.isEmpty else { return .unchanged }
        let range = index ..< index + inserted.count
        state.words.replaceSubrange(range, with: inserted)
        state.mismatchedIndices.subtract(range)
        state.suggestions = nil
        return .inserted(range)
    }
    guard words.count == 12 || words.count == 24 else {
        state.suggestions = nil
        return .invalidCount
    }
    state.words = words
    state.suggestions = nil
    return .inserted(0 ..< words.count)
}

package struct WalletWordSuggestions: Equatable {
    package var index: Int
    package var words: [String]

    package init(index: Int, words: [String]) {
        self.index = index
        self.words = words
    }
}

package struct WalletImportState: Equatable {
    package var words: [String]
    package var suggestions: WalletWordSuggestions? = nil
    package var isImporting: Bool = false
    package var isPending: Bool = false
    package var authorizationPromptShown: Bool = false
    package var mismatchedIndices: Set<Int> = []
    package var hasPasteboardText: Bool = false

    package init(words: [String], hasPasteboardText: Bool = false) {
        self.words = words
        self.hasPasteboardText = hasPasteboardText
    }

    package mutating func resize(to count: Int) {
        if count < words.count {
            words = Array(words.prefix(count))
        } else {
            words.append(contentsOf: Array(repeating: "", count: count - words.count))
        }
        suggestions = nil
        mismatchedIndices = mismatchedIndices.filter { $0 < count }
    }

    package mutating func fill(_ word: String, at index: Int) {
        guard words.indices.contains(index) else {
            return
        }
        words[index] = word
        suggestions = nil
        mismatchedIndices.remove(index)
    }
}

package func walletNormalizeWord(_ word: String) -> String {
    return word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
}

package func walletIsPhraseValid(_ state: WalletImportState, verification: Bool, isMnemonicWord: (String) -> Bool) -> Bool {
    if verification {
        return !state.words.isEmpty && state.words.allSatisfy { !walletNormalizeWord($0).isEmpty }
    }
    if state.isImporting {
        return false
    }
    return !state.words.isEmpty && state.words.allSatisfy(isMnemonicWord)
}

package func walletCanSubmitImport(_ state: WalletImportState, isSettled: Bool, isBusy: Bool, isMnemonicWord: (String) -> Bool) -> Bool {
    return walletIsPhraseValid(state, verification: false, isMnemonicWord: isMnemonicWord) && !isBusy && isSettled
}

package func walletWordSuggestions(for word: String, at index: Int, matches: (String) -> [String], isMnemonicWord: (String) -> Bool) -> WalletWordSuggestions? {
    let prefix = walletNormalizeWord(word)
    guard !prefix.isEmpty else {
        return nil
    }
    let matches = matches(prefix)
    if matches.isEmpty {
        return isMnemonicWord(prefix) ? nil : WalletWordSuggestions(index: index, words: [])
    }
    return matches == [prefix] ? nil : WalletWordSuggestions(index: index, words: matches)
}
