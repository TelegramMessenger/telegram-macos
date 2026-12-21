import Foundation
import WalletContext

func walletRecoveryWords(_ value: String) -> [String] {
    let quotes = CharacterSet(charactersIn: "\"'“”‘’«»")
    let leadingFormatting = "•-–—*\"'“”‘’«»"
    let closingBrackets: [Character: Character] = ["(": ")", "[": "]"]
    func stripFormatting(_ token: String) -> String {
        return String(token.drop(while: { leadingFormatting.contains($0) })).trimmingCharacters(in: quotes)
    }

    var words: [(number: Int?, word: String)] = []
    var pendingNumber: Int?
    var hasExtraNumbers = false
    for sourceToken in value.split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == ";" }) {
        var token = stripFormatting(String(sourceToken))
        let closingBracket = token.first.flatMap { closingBrackets[$0] }
        let numberToken = token.dropFirst(closingBracket == nil ? 0 : 1)
        let digits = numberToken.prefix(while: { ("0" ... "9").contains($0) })
        if !digits.isEmpty {
            let suffix = numberToken.dropFirst(digits.count)
            let validSuffix: Bool
            if let closingBracket {
                validSuffix = suffix.first == closingBracket
            } else {
                validSuffix = suffix.first.map { ".):".contains($0) } ?? true
            }
            if validSuffix {
                hasExtraNumbers = hasExtraNumbers || pendingNumber != nil
                pendingNumber = Int(digits) ?? 0
                token = stripFormatting(String(suffix.dropFirst()))
            }
        }

        if !token.isEmpty {
            words.append((number: pendingNumber, word: token.lowercased()))
            pendingNumber = nil
        }
    }

    if (words.count == 12 || words.count == 24), !hasExtraNumbers, pendingNumber == nil,
       Set(words.compactMap(\.number)) == Set(1 ... words.count) {
        words.sort { ($0.number ?? 0) < ($1.number ?? 0) }
    }
    return words.map { $0.word }
}

enum WalletRecoveryPasteResult: Equatable {
    case unchanged
    case invalidCount
    case inserted(Range<Int>)
}

func walletDistributeRecoveryWords(_ state: inout WalletImportState, index: Int, words: [String], verification: Bool) -> WalletRecoveryPasteResult {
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

final class WalletUICompletion<Value> {
    private var completion: ((Value) -> Void)?

    init(_ completion: @escaping (Value) -> Void) {
        self.completion = completion
    }

    func finish(_ value: Value) {
        guard let completion = self.completion else { return }
        self.completion = nil
        completion(value)
    }
}

struct WalletPasswordRetryState {
    private var retriedWithoutRemovedPassword = false

    mutating func consumeRemovedPasswordRetry() -> Bool {
        guard !retriedWithoutRemovedPassword else { return false }
        retriedWithoutRemovedPassword = true
        return true
    }
}

@available(macOS 10.15, *)
func walletBeginTonConnectApproval(isProcessing: Bool, requiresAuthorization: Bool, setProcessing: @escaping (Bool) -> Void, approve: @escaping (@escaping (Result<Void, WalletContext.WalletError>) -> Void) -> Void, finish: @escaping () -> Void, close: @escaping () -> Void, connectionSucceeded: @escaping () -> Void, failure: @escaping () -> Void) {
    guard !isProcessing else { return }
    setProcessing(true)
    approve { result in
        switch result {
        case .success:
            finish()
            close()
            if !requiresAuthorization {
                connectionSucceeded()
            }
        case let .failure(error):
            setProcessing(false)
            if error != .authorizationCancelled {
                failure()
            }
        }
    }
}

final class WalletTonConnectCompletion {
    private var finished = false

    func finish() {
        finished = true
    }

    func dismiss(close: () -> Void) {
        guard !finished else {
            return
        }
        finished = true
        close()
    }

    func rejectAndClose(cancelled: () -> Void, close: () -> Void) {
        if !finished {
            finished = true
            cancelled()
        }
        close()
    }
}

struct WalletTonConnectInputGate {
    private(set) var acceptsInputAfter: TimeInterval = 0

    mutating func appear(now: TimeInterval, delay: TimeInterval) {
        acceptsInputAfter = now + max(0, delay)
    }

    func allowsInput(now: TimeInterval) -> Bool {
        now >= acceptsInputAfter
    }
}
