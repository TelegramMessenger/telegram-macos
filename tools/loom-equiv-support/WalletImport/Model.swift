import SwiftSignalKit

struct WalletContext {
    enum Phase {
        case restoring, creating, empty, wallet, failed
    }

    struct State {
        var phase: Phase
        var activeOperation: Bool?
    }

    func isMnemonicWord(_ word: String) -> Bool {
        walletNormalizeWord(word) == "sample"
    }
}

struct ImportFixture {
    let mode: WalletImportMode
    let verificationIndices: [Int]
    let walletState: WalletContext.State
    let stateValue: Atomic<WalletImportState>
    let didCompleteVerification: Atomic<Bool>
    let walletContext = WalletContext()

    var isVerification: Bool {
        if case .verify = mode { return true }
        return false
    }
}
