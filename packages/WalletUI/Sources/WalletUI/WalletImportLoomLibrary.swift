import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import TelegramUtils
import InputDataUI
import Localization
import WalletContext
import PasscodeCore
import AppAnalytics
import LoomCore
import LoomTelegram
import LoomUI

private let walletWordSeparators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ","))

struct WalletWordSuggestions: Equatable {
    var index: Int
    var words: [String]
    var isInvalid: Bool = false
}

struct WalletImportState: Equatable {
    var words: [String]
    var displayNumbers: [Int]
    var suggestions: WalletWordSuggestions? = nil
    var isImporting: Bool = false
    var mismatchedIndices: Set<Int> = []
    var hasPasteboardText: Bool = false
}

func walletNormalizeWord(_ word: String) -> String {
    return word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
}

func walletIsPhraseValid(_ state: WalletImportState, verification: Bool, isMnemonicWord: (String) -> Bool) -> Bool {
    if verification {
        return !state.words.isEmpty && state.words.allSatisfy { !walletNormalizeWord($0).isEmpty }
    }
    if state.isImporting {
        return false
    }
    return !state.words.isEmpty && state.words.allSatisfy(isMnemonicWord)
}

@available(macOS 10.15, *)
func walletSecretPhraseMismatchAlert(environment: WalletUIEnvironment, address: String, for window: Window) {
    var info = L.wallet.importControllerWrongPhraseInfo
    let formatted = walletPreviousWalletAddressText(address)
    if !formatted.isEmpty {
        info += "\n\n" + formatted
    }
    environment.alert(for: window, header: L.wallet.importControllerWrongPhraseTitle, info: info, ok: L.wallet.importControllerOk)
}

private func presentInvalidSecretWordsAlert(environment: WalletUIEnvironment, for window: Window) {
    environment.alert(for: window, header: L.wallet.importControllerInvalidPhraseTitle, info: L.wallet.importControllerInvalidPhraseInfo, ok: L.wallet.importControllerOk)
}

@available(macOS 10.15, *)
func walletCanSubmitImport(_ state: WalletImportState, walletState: WalletContext.State, isMnemonicWord: (String) -> Bool) -> Bool {
    guard walletIsPhraseValid(state, verification: false, isMnemonicWord: isMnemonicWord) else {
        return false
    }
    guard walletState.activeOperation == nil else {
        return false
    }
    switch walletState.phase {
    case .empty, .wallet, .failed:
        return true
    case .restoring, .creating:
        return false
    }
}

@available(macOS 10.15, *)
private final class WalletImportSession {
    let context: any AccountContextProtocol
    let environment: WalletUIEnvironment
    let walletContext: WalletContext
    let mode: WalletImportMode
    let onImported: () -> Void
    let onVerified: (() -> Void)?

    private let isVerification: Bool
    private let isBackupEnableMode: Bool
    private let verificationIndices: [Int]
    private let actionsDisposable = DisposableSet()
    private let operationDisposable = MetaDisposable()
    private let walletStateDisposable = MetaDisposable()
    private let importFlow: WalletFlowAuthorization
    private let didCompleteVerification = Atomic<Bool>(value: false)
    private let activePreparedRecoveryImport = Atomic<WalletContext.PreparedRecoveryPhraseImport?>(value: nil)
    private let preparedImportWords = Atomic<[String]?>(value: nil)
    private let stateValue: Atomic<WalletImportState>
    private var walletState: WalletContext.State
    private var subscribers: [Int: (Value) -> Void] = [:]
    private var nextSubscriber = 0
    private var pasteboardObserver: NSObjectProtocol?
    private weak var loomView: LoomView?

    static let wordFieldCapacity = 24

    static func wordFieldName(_ index: Int) -> String {
        return "walletImport.word.\(index)"
    }

    static func suggestionTextName(_ position: Int) -> String {
        return "walletImport.suggestion.\(position)"
    }

    init(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, mode: WalletImportMode, onImported: @escaping () -> Void, onVerified: (() -> Void)?) {
        self.context = context
        self.environment = environment
        self.walletContext = walletContext
        self.mode = mode
        self.onImported = onImported
        self.onVerified = onVerified
        self.walletState = walletContext.stateValue
        self.importFlow = WalletFlowAuthorization(walletContext: walletContext, reason: walletConfirmAccessFlowReason)

        let verificationIndices: [Int]
        let initialDisplayNumbers: [Int]
        switch mode {
        case .importWallet, .enterRecoveryPhrase, .enableBackup:
            self.isVerification = false
            verificationIndices = []
            initialDisplayNumbers = Array(1 ... 12)
        case let .verify(words, keyRotation, _):
            self.isVerification = true
            if keyRotation, words.count == 24 {
                let anchorIndex = Int.random(in: 0 ..< 12)
                let signingIndices = Array((12 ..< 24).shuffled().prefix(2))
                verificationIndices = ([anchorIndex] + signingIndices).sorted()
            } else {
                verificationIndices = Array(words.indices.shuffled().prefix(3)).sorted()
            }
            initialDisplayNumbers = verificationIndices.map { $0 + 1 }
        }
        if case .enableBackup = mode {
            self.isBackupEnableMode = true
        } else {
            self.isBackupEnableMode = false
        }
        self.verificationIndices = verificationIndices
        let hasPasteboard = !self.isVerification && NSPasteboard.general.availableType(from: [.string]) != nil
        self.stateValue = Atomic(value: WalletImportState(words: Array(repeating: "", count: initialDisplayNumbers.count), displayNumbers: initialDisplayNumbers, hasPasteboardText: hasPasteboard))
        self.actionsDisposable.add(operationDisposable)
        self.actionsDisposable.add(walletStateDisposable)
    }

    deinit {
        stopObservations()
        endImportFlow()
        actionsDisposable.dispose()
    }

    func bind(_ call: LoomCall) {
        guard let view = call.origin as? LoomView, loomView !== view else {
            return
        }
        loomView = view
        for index in 0 ..< Self.wordFieldCapacity {
            view.secretField(Self.wordFieldName(index)).onAttach = { [weak self] in
                self?.fillAttachedField(index)
            }
        }
    }

    private func fillAttachedField(_ index: Int) {
        let words = stateValue.with { $0.words }
        guard words.indices.contains(index), !words[index].isEmpty else {
            return
        }
        loomView?.secretField(Self.wordFieldName(index)).set(words[index])
    }

    private func fieldText(_ index: Int) -> String {
        return loomView?.secretField(Self.wordFieldName(index)).text ?? ""
    }

    private func syncFields() {
        guard let view = loomView else {
            return
        }
        let words = stateValue.with { $0.words }
        for index in words.indices {
            let field = view.secretField(Self.wordFieldName(index))
            guard field.isAttached, field.text.lowercased() != words[index] else {
                continue
            }
            field.set(words[index])
        }
    }

    private func syncSuggestionTexts() {
        guard let view = loomView else {
            return
        }
        let words = stateValue.with { $0.suggestions?.words ?? [] }
        for position in 0 ..< 3 {
            let text: String? = position < words.count ? L.wallet.importControllerSuggestion(position + 1, words[position]) : nil
            view.setSecretText(text, for: Self.suggestionTextName(position))
        }
    }

    private func window(for call: LoomCall) -> Window {
        let owner = (call.origin as? NSView).flatMap { LoomScreenController.owner(of: $0) }
        return walletUIWindow(context, owner)
    }

    private func canSubmit(_ state: WalletImportState) -> Bool {
        if isVerification {
            return walletIsPhraseValid(state, verification: true, isMnemonicWord: walletContext.isMnemonicWord) && !didCompleteVerification.with { $0 }
        }
        return walletCanSubmitImport(state, walletState: walletState, isMnemonicWord: walletContext.isMnemonicWord)
    }

    private func currentRecord() -> Value {
        let state = stateValue.with { $0 }
        let invalid = Set(state.words.indices.filter { isInvalidWord(state, at: $0) })
        return WalletImportLoomLibrary.record(state, mode: mode, canSubmit: canSubmit(state), invalidIndices: invalid)
    }

    private func publish() {
        syncSuggestionTexts()
        let value = currentRecord()
        for subscriber in subscribers.values {
            subscriber(value)
        }
    }

    private func updateState(_ f: (WalletImportState) -> WalletImportState) {
        _ = stateValue.modify(f)
        publish()
    }

    func subscribe(_ call: LoomCall, _ update: @escaping (Value) -> Void) -> () -> Void {
        bind(call)
        let id = nextSubscriber
        nextSubscriber += 1
        let wasEmpty = subscribers.isEmpty
        subscribers[id] = update
        if wasEmpty {
            startObservations()
        }
        syncSuggestionTexts()
        update(currentRecord())
        return { [weak self] in
            guard let self else { return }
            self.subscribers.removeValue(forKey: id)
            if self.subscribers.isEmpty {
                self.stopObservations()
                self.cancel()
            }
        }
    }

    private func startObservations() {
        if !isVerification {
            walletStateDisposable.set((walletContext.state |> deliverOnMainQueue).start(next: { [weak self] state in
                guard let self else { return }
                self.walletState = state
                self.publish()
            }))
            if pasteboardObserver == nil {
                pasteboardObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main, using: { [weak self] _ in
                    self?.refreshPasteboard()
                })
            }
        }
    }

    private func stopObservations() {
        walletStateDisposable.set(nil)
        if let observer = pasteboardObserver {
            NotificationCenter.default.removeObserver(observer)
            pasteboardObserver = nil
        }
    }

    func refreshPasteboard() {
        guard !isVerification else {
            return
        }
        let hasText = NSPasteboard.general.availableType(from: [.string]) != nil
        guard stateValue.with({ $0.hasPasteboardText }) != hasText else {
            return
        }
        updateState { current in
            var current = current
            current.hasPasteboardText = hasText
            return current
        }
    }

    private func isInvalidWord(_ state: WalletImportState, at index: Int) -> Bool {
        guard state.words.indices.contains(index) else {
            return false
        }
        let word = walletNormalizeWord(state.words[index])
        return !word.isEmpty && !walletContext.isMnemonicWord(word)
    }

    private func suggestions(for word: String, at index: Int) -> WalletWordSuggestions? {
        let prefix = walletNormalizeWord(word)
        guard prefix.count >= 1 else {
            return nil
        }
        let matches = walletContext.mnemonicWordSuggestions(for: prefix, limit: 3)
        if matches.isEmpty {
            return walletContext.isMnemonicWord(prefix) ? nil : WalletWordSuggestions(index: index, words: [], isInvalid: true)
        }
        if matches.count == 1 && matches[0] == prefix {
            return nil
        }
        return WalletWordSuggestions(index: index, words: matches)
    }

    func refreshSuggestions(at index: Int?) {
        let state = stateValue.with { $0 }
        let suggestions = index.flatMap { state.words.indices.contains($0) ? self.suggestions(for: state.words[$0], at: $0) : nil }
        guard state.suggestions != suggestions else { return }
        updateState { current in
            var current = current
            current.suggestions = suggestions
            return current
        }
    }

    func setWordCount(_ count: Int, call: LoomCall) {
        guard !isVerification, count == 12 || count == 24 else {
            return
        }
        let previousCount = stateValue.with { $0.words.count }
        guard count != previousCount else {
            return
        }
        updateState { current in
            var current = current
            var words = current.words
            if count < words.count {
                words = Array(words.prefix(count))
            } else {
                words.append(contentsOf: Array(repeating: "", count: count - words.count))
            }
            current.words = words
            current.displayNumbers = Array(1 ... count)
            current.suggestions = nil
            current.mismatchedIndices = current.mismatchedIndices.filter { $0 < count }
            return current
        }
        syncFields()
        let state = stateValue.with { $0 }
        if let firstEmpty = state.words.firstIndex(where: { $0.isEmpty }) {
            call.send("focusWord", [.int(firstEmpty)])
        }
    }

    func applySuggestion(at index: Int, position: Int, call: LoomCall) {
        guard let suggested = stateValue.with({ $0.suggestions }), suggested.index == index, position >= 1, position <= suggested.words.count else {
            return
        }
        applySuggestion(at: index, word: suggested.words[position - 1], call: call)
    }

    private func applySuggestion(at index: Int, word: String, call: LoomCall) {
        updateState { current in
            var current = current
            guard current.words.indices.contains(index) else {
                return current
            }
            current.words[index] = word
            current.suggestions = nil
            current.mismatchedIndices.remove(index)
            return current
        }
        syncFields()
        let count = stateValue.with { $0.words.count }
        if index + 1 < count {
            call.send("focusWord", [.int(index + 1)])
        } else {
            call.send("blur", [])
        }
    }

    private func distributeWords(at index: Int, normalized: [String], call: LoomCall) {
        var result = WalletRecoveryPasteResult.unchanged
        updateState { current in
            var current = current
            result = walletDistributeRecoveryWords(&current, index: index, words: normalized, verification: isVerification)
            return current
        }
        syncFields()
        switch result {
        case .unchanged:
            return
        case let .inserted(range):
            let state = stateValue.with { $0 }
            if let firstInvalid = range.first(where: { isInvalidWord(state, at: $0) }) {
                refreshSuggestions(at: firstInvalid)
                call.send("focusWordSelected", [.int(firstInvalid)])
            } else if range.upperBound < state.words.count {
                call.send("focusWord", [.int(range.upperBound)])
            } else {
                call.send("blur", [])
            }
        case .invalidCount:
            updateState { current in
                var current = current
                if current.words.indices.contains(index) {
                    current.words[index] = ""
                }
                return current
            }
            syncFields()
            let info = isBackupEnableMode ? L.wallet.importControllerInvalidWordCountCurrent(normalized.count) : L.wallet.importControllerInvalidWordCount(normalized.count)
            environment.alert(for: window(for: call), header: L.wallet.importControllerInvalidPhraseTitle, info: info)
        }
    }

    func editWord(at index: Int, call: LoomCall) {
        let lowered = fieldText(index).lowercased()
        let snapshot = stateValue.with { $0 }
        guard snapshot.words.indices.contains(index) else {
            return
        }
        guard snapshot.words[index] != lowered else {
            syncFields()
            return
        }
        let previousSuggestions = snapshot.suggestions
        var pasted: [String]? = nil
        var pickedDigit: Int? = nil
        let hadSeparator = lowered.rangeOfCharacter(from: walletWordSeparators) != nil

        updateState { current in
            var current = current
            guard current.words.indices.contains(index) else {
                return current
            }
            current.words[index] = lowered
            current.mismatchedIndices.remove(index)
            let pastedWords = walletRecoveryWords(lowered)
            if pastedWords.count > 1 {
                pasted = pastedWords
            } else {
                if let last = lowered.last, last.isNumber {
                    pickedDigit = Int(String(last))
                }
                if hadSeparator {
                    current.words[index] = pastedWords.first ?? ""
                }
            }
            return current
        }

        if let pasted {
            distributeWords(at: index, normalized: pasted, call: call)
        } else if let digit = pickedDigit, let suggested = previousSuggestions, suggested.index == index, digit >= 1, digit <= suggested.words.count {
            applySuggestion(at: index, word: suggested.words[digit - 1], call: call)
        } else if hadSeparator, stateValue.with({ $0.words.indices.contains(index) && !$0.words[index].isEmpty }) {
            let count = stateValue.with { $0.words.count }
            updateState { current in
                var current = current
                current.suggestions = nil
                return current
            }
            if index + 1 < count {
                call.send("focusWord", [.int(index + 1)])
            } else {
                call.send("blur", [])
            }
        } else {
            refreshSuggestions(at: index)
        }
        syncFields()
    }

    func clipboardIsPhrase() -> Bool {
        return walletRecoveryWords(NSPasteboard.general.string(forType: .string) ?? "").count > 1
    }

    func pasteIntoWord(at index: Int, call: LoomCall) {
        let words = walletRecoveryWords(NSPasteboard.general.string(forType: .string) ?? "")
        guard words.count > 1, stateValue.with({ $0.words.indices.contains(index) }) else {
            return
        }
        distributeWords(at: index, normalized: words, call: call)
    }

    func paste(call: LoomCall) {
        guard !isVerification else {
            return
        }
        guard NSPasteboard.general.availableType(from: [.string]) != nil else {
            updateState { current in
                var current = current
                current.hasPasteboardText = false
                return current
            }
            return
        }
        let text = NSPasteboard.general.string(forType: .string) ?? ""
        let words = walletRecoveryWords(text)
        if words.count > 1 {
            distributeWords(at: 0, normalized: words, call: call)
        } else if let single = words.first {
            updateState { current in
                var current = current
                if !current.words.isEmpty {
                    current.words[0] = single
                    current.mismatchedIndices.remove(0)
                    current.suggestions = suggestions(for: single, at: 0)
                }
                return current
            }
            syncFields()
            call.send("focusWord", [.int(0)])
        } else {
            call.send("focusWord", [.int(0)])
        }
    }

    func submitWord(at index: Int, call: LoomCall) {
        let state = stateValue.with { $0 }
        guard state.words.indices.contains(index) else {
            return
        }
        if let suggested = state.suggestions, suggested.index == index, let first = suggested.words.first, !state.words[index].isEmpty {
            applySuggestion(at: index, word: first, call: call)
            if index == state.words.count - 1 {
                submitIfReady(call: call)
            }
            return
        }
        if state.words[index].isEmpty {
            call.send("shakeWords", [.list([.int(index)])])
            return
        }
        let submitsVerification = isVerification && index == state.words.count - 1
        if isInvalidWord(state, at: index), !submitsVerification {
            markInvalid(at: index, call: call)
            return
        }
        if index + 1 < state.words.count {
            call.send("focusWord", [.int(index + 1)])
            return
        }
        call.send("blur", [])
        submitIfReady(call: call)
    }

    func markInvalid(at index: Int, call: LoomCall) {
        guard stateValue.with({ $0.words.indices.contains(index) }) else {
            return
        }
        updateState { current in
            var current = current
            current.suggestions = WalletWordSuggestions(index: index, words: [], isInvalid: true)
            return current
        }
        call.send("shakeWords", [.list([.int(index)])])
    }

    func showSecretPhraseReason(call: LoomCall) {
        environment.alert(for: window(for: call), header: nil, info: L.wallet.importControllerBackupDisabledInfo, ok: L.wallet.importControllerOk)
    }

    private func discardPreparedRecoveryImport() {
        _ = preparedImportWords.swap(nil)
        if let prepared = activePreparedRecoveryImport.swap(nil) {
            _ = walletContext.discardRecoveryPhraseImport(prepared).start()
        }
    }

    private func endImportFlow() {
        importFlow.end()
        discardPreparedRecoveryImport()
    }

    func cancel() {
        operationDisposable.set(nil)
        endImportFlow()
    }

    private func presentOutdatedRecoveryPhrase(window targetWindow: Window, call: LoomCall) {
        endImportFlow()
        environment.alert(for: targetWindow, header: L.wallet.importControllerPhraseChangedTitle, info: L.wallet.importControllerPhraseChangedInfo, ok: L.wallet.importControllerProceed, onClose: { [weak self] in
            guard let self else { return }
            self.updateState { current in
                var current = current
                current.words = Array(repeating: "", count: 24)
                current.displayNumbers = Array(1 ... 24)
                current.suggestions = nil
                current.mismatchedIndices = []
                return current
            }
            self.syncFields()
            call.send("focusWord", [.int(0)])
        })
    }

    private func submitIfReady(call: LoomCall) {
        let state = stateValue.with { $0 }
        let ready = isVerification
            ? walletIsPhraseValid(state, verification: true, isMnemonicWord: walletContext.isMnemonicWord)
            : walletCanSubmitImport(state, walletState: walletContext.stateValue, isMnemonicWord: walletContext.isMnemonicWord)
        if ready {
            submit(call: call)
        }
    }

    func submit(call: LoomCall) {
        let state = stateValue.with { $0 }
        let targetWindow = window(for: call)
        switch mode {
        case .enterRecoveryPhrase:
            guard walletCanSubmitImport(state, walletState: walletContext.stateValue, isMnemonicWord: walletContext.isMnemonicWord) else {
                return
            }
            let words = state.words.map(walletNormalizeWord)
            guard walletContext.isMnemonicValid(words: words) else {
                presentInvalidSecretWordsAlert(environment: environment, for: targetWindow)
                return
            }
            let setImporting: (Bool) -> Void = { [weak self] value in
                self?.updateState { current in
                    var current = current
                    current.isImporting = value
                    return current
                }
            }
            setImporting(true)
            let handleFailure: (WalletContext.WalletError) -> Void = { [weak self] error in
                guard let self else { return }
                setImporting(false)
                switch error {
                case .invalidMnemonic:
                    presentInvalidSecretWordsAlert(environment: self.environment, for: targetWindow)
                case .recoveryPhraseOutdated:
                    self.presentOutdatedRecoveryPhrase(window: targetWindow, call: call)
                case .storage:
                    self.environment.alert(for: targetWindow, header: L.wallet.importControllerSaveFailedTitle, info: L.wallet.importControllerSaveFailedInfo)
                default:
                    presentWalletAuthorizationError(environment: self.environment, error, window: targetWindow, fallbackTitle: L.wallet.importControllerRestoreFailedTitle, fallbackText: L.wallet.importControllerImportFailedInfo)
                }
            }
            let finishImport: () -> Void = { [weak self] in
                guard let self else { return }
                _ = self.activePreparedRecoveryImport.swap(nil)
                _ = self.preparedImportWords.swap(nil)
                self.importFlow.end()
                call.send("completed", [.bool(true)])
            }
            let completeCurrentWallet: (WalletContext.PreparedRecoveryPhraseImport) -> Void = { [weak self] prepared in
                guard let self else { return }
                setImporting(true)
                self.operationDisposable.set((self.importFlow.authorize()
                |> mapToSignal { [walletContext] session in
                    walletContext.completeRecoveryPhraseImport(prepared, password: nil, session: session)
                }
                |> deliverOnMainQueue).start(next: { _ in
                    finishImport()
                }, error: { [weak self] error in
                    if error == .authorizationCancelled {
                        self?.endImportFlow()
                    }
                    handleFailure(error)
                }))
            }
            let presentReplacement: () -> Void = { [weak self] in
                guard let self else { return }
                setImporting(false)
                var address = ""
                if case let .wallet(info) = self.walletContext.stateValue.phase {
                    address = info.address
                }
                walletSecretPhraseMismatchAlert(environment: self.environment, address: address, for: targetWindow)
                self.endImportFlow()
            }
            if let prepared = activePreparedRecoveryImport.with({ $0 }), preparedImportWords.with({ $0 }) == words {
                switch prepared.disposition {
                case .currentWallet:
                    completeCurrentWallet(prepared)
                case .replacement:
                    presentReplacement()
                }
                return
            }
            discardPreparedRecoveryImport()
            operationDisposable.set((importFlow.authorize()
            |> mapToSignal { [walletContext] session in
                walletContext.prepareRecoveryPhraseImport(words: words, session: session)
            }
            |> deliverOnMainQueue).start(next: { [weak self] prepared in
                guard let self else { return }
                _ = self.activePreparedRecoveryImport.swap(prepared)
                _ = self.preparedImportWords.swap(words)
                switch prepared.disposition {
                case .currentWallet:
                    completeCurrentWallet(prepared)
                case .replacement:
                    presentReplacement()
                }
            }, error: { [weak self] error in
                if error == .authorizationCancelled {
                    self?.endImportFlow()
                }
                handleFailure(error)
            }))
        case let .enableBackup(expectedAddress):
            guard walletCanSubmitImport(state, walletState: walletContext.stateValue, isMnemonicWord: walletContext.isMnemonicWord) else {
                return
            }
            let words = state.words.map(walletNormalizeWord)
            let setImporting: (Bool) -> Void = { [weak self] value in
                self?.updateState { current in
                    var current = current
                    current.isImporting = value
                    return current
                }
            }
            setImporting(true)
            operationDisposable.set((importFlow.authorize()
            |> mapToSignal { [walletContext] session in
                walletContext.enableBackup(expectedAddress: expectedAddress, words: words, session: session)
            }
            |> deliverOnMainQueue).start(next: { [weak self] _ in
                self?.importFlow.end()
                call.send("completed", [.bool(true)])
            }, error: { [weak self] error in
                guard let self else { return }
                self.importFlow.end()
                setImporting(false)
                presentWalletBackupEnableError(environment: self.environment, error, window: targetWindow, retry: { [weak self] in
                    self?.submit(call: call)
                }, enterSecretPhrase: { [weak self] in
                    guard let self else { return }
                    self.updateState { current in
                        var current = current
                        current.words = Array(repeating: "", count: current.words.count)
                        current.displayNumbers = Array(1 ... current.words.count)
                        current.suggestions = nil
                        current.mismatchedIndices = []
                        return current
                    }
                    self.syncFields()
                    call.send("focusWord", [.int(0)])
                })
            }))
        case .importWallet:
            guard walletCanSubmitImport(state, walletState: walletContext.stateValue, isMnemonicWord: walletContext.isMnemonicWord) else {
                return
            }
            let words = state.words.map(walletNormalizeWord)
            guard walletContext.isMnemonicValid(words: words) else {
                presentInvalidSecretWordsAlert(environment: environment, for: targetWindow)
                return
            }
            updateState { current in
                var current = current
                current.isImporting = true
                return current
            }
            operationDisposable.set(performWalletAuthorizedOperation(context: context, environment: environment, window: targetWindow, operation: { [importFlow, walletContext] password in
                importFlow.authorize()
                |> mapToSignal { [walletContext] session in
                    walletContext.importWallet(words: words, password: password, session: session)
                }
            }, next: { [weak self] _ in
                guard let self else { return }
                self.importFlow.end()
                self.onImported()
            }, failed: { [weak self] error in
                guard let self else { return }
                if error == .authorizationCancelled {
                    self.importFlow.end()
                }
                self.updateState { current in
                    var current = current
                    current.isImporting = false
                    return current
                }
                switch error {
                case .invalidMnemonic:
                    presentInvalidSecretWordsAlert(environment: self.environment, for: targetWindow)
                case .recoveryPhraseOutdated:
                    self.presentOutdatedRecoveryPhrase(window: targetWindow, call: call)
                case .storage:
                    self.environment.alert(for: targetWindow, header: L.wallet.importControllerSaveFailedTitle, info: L.wallet.importControllerSaveFailedInfo)
                default:
                    presentWalletAuthorizationError(environment: self.environment, error, window: targetWindow, fallbackTitle: L.wallet.importControllerImportFailedTitle, fallbackText: L.wallet.importControllerImportFailedInfo)
                }
            }))
        case let .verify(phraseWords, _, allowsRepeatedCompletion):
            guard walletIsPhraseValid(state, verification: true, isMnemonicWord: walletContext.isMnemonicWord), !didCompleteVerification.with({ $0 }) else {
                return
            }
            var mismatchedIndices: [Int] = []
            for fieldIndex in state.words.indices {
                guard verificationIndices.indices.contains(fieldIndex) else {
                    mismatchedIndices.append(fieldIndex)
                    continue
                }
                let phraseIndex = verificationIndices[fieldIndex]
                guard phraseWords.indices.contains(phraseIndex), walletNormalizeWord(state.words[fieldIndex]) == walletNormalizeWord(phraseWords[phraseIndex]) else {
                    mismatchedIndices.append(fieldIndex)
                    continue
                }
            }
            updateState { current in
                var current = current
                current.mismatchedIndices = Set(mismatchedIndices)
                return current
            }
            if let firstIndex = mismatchedIndices.first {
                refreshSuggestions(at: firstIndex)
                call.send("focusWordSelected", [.int(firstIndex)])
                call.send("shakeWords", [.list(mismatchedIndices.map { .int($0) })])
            } else {
                _ = didCompleteVerification.swap(true)
                publish()
                onVerified?()
                if allowsRepeatedCompletion {
                    _ = didCompleteVerification.swap(false)
                    publish()
                }
            }
        }
    }
}

@available(macOS 10.15, *)
enum WalletImportLoomLibrary {
    struct Made {
        let libraries: LoomLibraries
        let analytics: AnalyticsScreen
        let refreshSuggestions: (Int?) -> Void
    }

    static func buttonTitle(for mode: WalletImportMode) -> String {
        switch mode {
        case .importWallet:
            return L.wallet.importControllerImport
        case .enableBackup:
            return L.wallet.importControllerEnableBackup
        case .enterRecoveryPhrase, .verify:
            return L.wallet.importControllerContinue
        }
    }

    static func analytics(for mode: WalletImportMode) -> AnalyticsScreen {
        switch mode {
        case .importWallet, .enterRecoveryPhrase:
            return .walletRecoveryPhraseEntry
        case .enableBackup:
            return .walletBackup
        case .verify:
            return .walletRecoveryPhraseVerify
        }
    }

    static func record(_ state: WalletImportState, mode: WalletImportMode, canSubmit: Bool, invalidIndices: Set<Int> = []) -> Value {
        let modeName: String
        let isVerification: Bool
        switch mode {
        case .importWallet:
            modeName = "importWallet"
            isVerification = false
        case .enterRecoveryPhrase:
            modeName = "enterRecoveryPhrase"
            isVerification = false
        case .enableBackup:
            modeName = "enableBackup"
            isVerification = false
        case .verify:
            modeName = "verify"
            isVerification = true
        }
        let showsPaste = !isVerification && state.hasPasteboardText && state.words.allSatisfy { $0.isEmpty }
        let words: [Value] = state.words.indices.map { i in
            .record([
                "index": .int(i),
                "number": .int(state.displayNumbers[i]),
                "empty": .bool(state.words[i].isEmpty),
                "mismatched": .bool(state.mismatchedIndices.contains(i)),
                "invalid": .bool(invalidIndices.contains(i)),
            ])
        }
        let suggestions: Value
        if let s = state.suggestions, !s.words.isEmpty || s.isInvalid {
            suggestions = .record([
                "index": .int(s.index),
                "invalid": .bool(s.isInvalid),
                "chips": .int(s.words.count),
            ])
        } else {
            suggestions = .null
        }
        return .record([
            "ready": .bool(true),
            "mode": .string(modeName),
            "wordCount": .int(state.words.count),
            "displayNumbers": .list(state.displayNumbers.map { .int($0) }),
            "words": .list(words),
            "showsPaste": .bool(showsPaste),
            "canSubmit": .bool(canSubmit),
            "suggestions": suggestions,
        ])
    }

    static func make(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, mode: WalletImportMode, onImported: @escaping () -> Void, onVerified: (() -> Void)? = nil) -> Made {
        let session = WalletImportSession(context: context, environment: environment, walletContext: walletContext, mode: mode, onImported: onImported, onVerified: onVerified)
        let libraries = LoomLibraries([LoomTelegramLibraries.walletImport])
        libraries.implementSource("walletImport.state") { _, call, update in
            session.subscribe(call, update)
        }
        libraries.implementAction("walletImport.setWordCount") { args, call in
            if let count = args.first?.asInt {
                session.setWordCount(count, call: call)
            }
        }
        libraries.implementAction("walletImport.editWord") { args, call in
            guard let index = args.first?.asInt else { return }
            session.editWord(at: index, call: call)
        }
        libraries.implementAction("walletImport.applySuggestion") { args, call in
            guard args.count >= 2, let index = args[0].asInt, let position = args[1].asInt else { return }
            session.applySuggestion(at: index, position: position, call: call)
        }
        libraries.implementAction("walletImport.paste") { _, call in
            session.paste(call: call)
        }
        libraries.implementAction("walletImport.submitWord") { args, call in
            guard let index = args.first?.asInt else { return }
            session.submitWord(at: index, call: call)
        }
        libraries.implementAction("walletImport.markInvalid") { args, call in
            guard let index = args.first?.asInt else { return }
            session.markInvalid(at: index, call: call)
        }
        libraries.implement("walletImport.clipboardIsPhrase") { _ in
            .bool(session.clipboardIsPhrase())
        }
        libraries.implementAction("walletImport.pasteIntoWord") { args, call in
            guard let index = args.first?.asInt else { return }
            session.pasteIntoWord(at: index, call: call)
        }
        libraries.implementAction("walletImport.submit") { _, call in
            session.submit(call: call)
        }
        libraries.implementAction("walletImport.showSecretPhraseReason") { _, call in
            session.showSecretPhraseReason(call: call)
        }
        libraries.implementAction("walletImport.dismissSuggestions") { _, _ in
            session.refreshSuggestions(at: nil)
        }
        libraries.implementAction("walletImport.refreshPasteboard") { _, _ in
            session.refreshPasteboard()
        }
        libraries.implementAction("walletImport.cancel") { _, _ in
            session.cancel()
        }
        return Made(libraries: libraries, analytics: analytics(for: mode), refreshSuggestions: { [weak session] in session?.refreshSuggestions(at: $0) })
    }
}
