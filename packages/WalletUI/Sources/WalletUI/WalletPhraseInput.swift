import Foundation
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import WalletContext
import PasscodeCore
import AppAnalytics
import InputDataUI
import LoomCore
import LoomTelegram
import LoomTelegramAPI
import LoomUI

private let walletWordSeparators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ","))

struct WalletWordSuggestions: Equatable {
    var index: Int
    var words: [String]
}

struct WalletImportState: Equatable {
    var words: [String]
    var suggestions: WalletWordSuggestions? = nil
    var isImporting: Bool = false
    var isPending: Bool = false
    var authorizationPromptShown: Bool = false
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
public final class WalletPhraseInput: LoomProtectedWords, LoomBoundLibrary {
    public var snapshot: (() -> WalletContext.State)?
    public var prepareRecovery: (([String], PasscodeSession) -> Signal<WalletContext.PreparedRecoveryPhraseImport, WalletContext.WalletError>)?
    public var completeRecovery: ((WalletContext.PreparedRecoveryPhraseImport, PasscodeSession) -> Signal<WalletContext.WalletInfo, WalletContext.WalletError>)?
    public var discardRecovery: ((WalletContext.PreparedRecoveryPhraseImport) -> Void)?
    public var enableBackup: ((String, [String], PasscodeSession) -> Signal<WalletContext.WalletInfo, WalletContext.WalletError>)?
    public var importWallet: (([String], String?, PasscodeSession) -> Signal<WalletContext.WalletInfo, WalletContext.WalletError>)?
    let context: any AccountContextProtocol
    public let walletContext: WalletContext
    let mode: WalletImportMode
    let onVerified: ((LoomSpinnerBinding) -> Void)?

    private let isVerification: Bool
    private let verificationIndices: [Int]
    private let actionsDisposable = DisposableSet()
    private let operationDisposable = MetaDisposable()
    private let authorizationPromptDisposable = MetaDisposable()
    private let importFlow: WalletFlowAuthorization
    private let didCompleteVerification = Atomic<Bool>(value: false)
    private let activePreparedRecoveryImport = Atomic<WalletContext.PreparedRecoveryPhraseImport?>(value: nil)
    private let preparedImportWords = Atomic<[String]?>(value: nil)
    private let stateValue: Atomic<WalletImportState>
    private let publisher = WalletLoomPublisher()
    private var pasteboardObserver: NSObjectProtocol?
    private weak var loomView: LoomView?
    private lazy var submitProgress = LoomSpinnerBinding { [weak self] active in
        self?.updateState { $0.isPending = active }
    }

    static let wordFieldCapacity = 24

    static func wordFieldName(_ index: Int) -> String {
        return "walletImport.word.\(index)"
    }

    static func suggestionTextName(_ position: Int) -> String {
        return "walletImport.suggestion.\(position)"
    }

    public init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let walletContext: WalletContext = arguments.native("wallet") else { return nil }
        let mode: WalletImportMode = arguments.native("mode") ?? .importWallet
        self.context = context
        self.walletContext = walletContext
        self.mode = mode
        self.onVerified = arguments.native("verify")
        self.importFlow = WalletFlowAuthorization(walletContext: walletContext, reason: walletConfirmAccessFlowReason)

        let verificationIndices: [Int]
        let fieldCount: Int
        switch mode {
        case .importWallet, .enterRecoveryPhrase, .enableBackup:
            self.isVerification = false
            verificationIndices = []
            fieldCount = 12
        case let .verify(words, keyRotation, _):
            self.isVerification = true
            if keyRotation, words.count == 24 {
                let anchorIndex = Int.random(in: 0 ..< 12)
                let signingIndices = Array((12 ..< 24).shuffled().prefix(2))
                verificationIndices = ([anchorIndex] + signingIndices).sorted()
            } else {
                verificationIndices = Array(words.indices.shuffled().prefix(3)).sorted()
            }
            fieldCount = verificationIndices.count
        }
        self.verificationIndices = verificationIndices
        let hasPasteboard = !self.isVerification && Platform.current.pasteboard.availableType(from: [.string]) != nil
        self.stateValue = Atomic(value: WalletImportState(words: Array(repeating: "", count: fieldCount), hasPasteboardText: hasPasteboard))
        self.actionsDisposable.add(operationDisposable)
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        let libraries = LoomLibraries([LoomTelegramLibraries.app])
        installClipboard(in: libraries)
        screen.libraries = libraries
        screen.meta["analytics"] = .string(Self.analytics(for: mode).rawValue)
        if screen.state["backupVerification"]?.isTruthy == true { screen.meta["presentation"] = "page" }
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
            view.setSecretText(position < words.count ? words[position] : nil, for: Self.suggestionTextName(position))
        }
    }

    private func currentRecord() -> LoomProtectedWordState {
        Self.record(stateValue.with { $0 }, mode: mode, verificationIndices: verificationIndices,
                                       didCompleteVerification: didCompleteVerification.with { $0 },
                                       isMnemonicWord: walletContext.isMnemonicWord)
    }

    private func publish() {
        syncSuggestionTexts()
        publisher.send(.null)
    }

    private func updateState(_ mutate: (inout WalletImportState) -> Void) {
        _ = stateValue.modify { value in
            var updated = value
            mutate(&updated)
            return updated
        }
        publish()
    }

    public func subscribe(_ call: LoomCall, _ update: @escaping (LoomProtectedWordState) -> Void) -> () -> Void {
        bind(call)
        if publisher.isEmpty {
            startObservations()
        }
        syncSuggestionTexts()
        return publisher.subscribe(initial: .null, { [weak self] _ in
            if let self { update(self.currentRecord()) }
        }) { [weak self] in
            self?.stopObservations()
            self?.cancel()
        }
    }

    private func startObservations() {
        authorizationPromptDisposable.set(WalletAuthorizationPresentation.isPresented.get().start(next: { [weak self] shown in
            guard let self, self.stateValue.with({ $0.authorizationPromptShown }) != shown else { return }
            self.updateState { $0.authorizationPromptShown = shown }
        }))
        if !isVerification {
            if pasteboardObserver == nil {
                pasteboardObserver = NotificationCenter.default.addObserver(forName: Platform.current.application.notification(.didBecomeActive), object: nil, queue: .main, using: { [weak self] _ in
                    self?.refreshPasteboard()
                })
            }
        }
    }

    private func stopObservations() {
        authorizationPromptDisposable.set(nil)
        if let observer = pasteboardObserver {
            NotificationCenter.default.removeObserver(observer)
            pasteboardObserver = nil
        }
    }

    public func refreshPasteboard() {
        guard !isVerification else {
            return
        }
        let hasText = Platform.current.pasteboard.availableType(from: [.string]) != nil
        guard stateValue.with({ $0.hasPasteboardText }) != hasText else {
            return
        }
        updateState { $0.hasPasteboardText = hasText }
    }

    private func suggestions(for word: String, at index: Int) -> WalletWordSuggestions? {
        let prefix = walletNormalizeWord(word)
        guard prefix.count >= 1 else {
            return nil
        }
        let matches = walletContext.mnemonicWordSuggestions(for: prefix, limit: 3)
        if matches.isEmpty {
            return walletContext.isMnemonicWord(prefix) ? nil : WalletWordSuggestions(index: index, words: [])
        }
        if matches.count == 1 && matches[0] == prefix {
            return nil
        }
        return WalletWordSuggestions(index: index, words: matches)
    }

    public func refreshSuggestions(at index: Int) {
        let state = stateValue.with { $0 }
        let suggestions = state.words.indices.contains(index) ? self.suggestions(for: state.words[index], at: index) : nil
        guard state.suggestions != suggestions else { return }
        updateState { $0.suggestions = suggestions }
    }

    public func setWordCount(_ count: Int, call: LoomCall) {
        guard !isVerification, count == 12 || count == 24 else {
            return
        }
        let previousCount = stateValue.with { $0.words.count }
        guard count != previousCount else {
            return
        }
        updateState { current in
            var words = current.words
            if count < words.count {
                words = Array(words.prefix(count))
            } else {
                words.append(contentsOf: Array(repeating: "", count: count - words.count))
            }
            current.words = words
            current.suggestions = nil
            current.mismatchedIndices = current.mismatchedIndices.filter { $0 < count }
        }
        syncFields()
        call.send("wordsResized", [])
    }

    public func applySuggestion(at index: Int, position: Int, call: LoomCall) {
        guard let suggested = stateValue.with({ $0.suggestions }), suggested.index == index, position >= 1, position <= suggested.words.count else {
            return
        }
        applySuggestion(at: index, word: suggested.words[position - 1], call: call)
    }

    private func applySuggestion(at index: Int, word: String, call: LoomCall) {
        updateState { current in
            guard current.words.indices.contains(index) else {
                return
            }
            current.words[index] = word
            current.suggestions = nil
            current.mismatchedIndices.remove(index)
        }
        syncFields()
        call.send("wordFilled", [.int(index)])
    }

    private func distributeWords(at index: Int, normalized: [String], call: LoomCall) {
        var result = WalletRecoveryPasteResult.unchanged
        updateState { current in
            result = walletDistributeRecoveryWords(&current, index: index, words: normalized, verification: isVerification)
        }
        syncFields()
        switch result {
        case .unchanged:
            return
        case let .inserted(range):
            call.send("wordsInserted", [.int(range.lowerBound), .int(range.upperBound)])
        case .invalidCount:
            updateState { current in
                if current.words.indices.contains(index) {
                    current.words[index] = ""
                }
            }
            syncFields()
            call.send("wordCountInvalid", [.int(normalized.count)])
        }
    }

    public func editWord(at index: Int, call: LoomCall) {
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
            guard current.words.indices.contains(index) else {
                return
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
        }

        if let pasted {
            distributeWords(at: index, normalized: pasted, call: call)
        } else if let digit = pickedDigit, let suggested = previousSuggestions, suggested.index == index, digit >= 1, digit <= suggested.words.count {
            applySuggestion(at: index, word: suggested.words[digit - 1], call: call)
        } else if hadSeparator, stateValue.with({ $0.words.indices.contains(index) && !$0.words[index].isEmpty }) {
            updateState { $0.suggestions = nil }
            call.send("wordFilled", [.int(index)])
        } else {
            refreshSuggestions(at: index)
        }
        syncFields()
    }

    public func clipboardIsPhrase() -> Bool {
        return walletRecoveryWords(Platform.current.pasteboard.string(forType: .string) ?? "").count > 1
    }

    public func pasteIntoWord(at index: Int, call: LoomCall) {
        let words = walletRecoveryWords(Platform.current.pasteboard.string(forType: .string) ?? "")
        guard words.count > 1, stateValue.with({ $0.words.indices.contains(index) }) else {
            return
        }
        distributeWords(at: index, normalized: words, call: call)
    }

    public func paste(call: LoomCall) {
        guard !isVerification else {
            return
        }
        guard Platform.current.pasteboard.availableType(from: [.string]) != nil else {
            updateState { $0.hasPasteboardText = false }
            return
        }
        let text = Platform.current.pasteboard.string(forType: .string) ?? ""
        let words = walletRecoveryWords(text)
        if words.count > 1 {
            distributeWords(at: 0, normalized: words, call: call)
            return
        }
        if let single = words.first {
            updateState { current in
                if !current.words.isEmpty {
                    current.words[0] = single
                    current.mismatchedIndices.remove(0)
                    current.suggestions = suggestions(for: single, at: 0)
                }
            }
            syncFields()
        }
        call.send("wordPasted", [])
    }

    private func discardPreparedRecoveryImport() {
        _ = preparedImportWords.swap(nil)
        if let prepared = activePreparedRecoveryImport.swap(nil) {
            discardRecovery?(prepared)
        }
    }

    private func endImportFlow() {
        importFlow.end()
        discardPreparedRecoveryImport()
    }

    public func cancel() {
        operationDisposable.set(nil)
        endImportFlow()
    }

    public func clearWords(count: Int) {
        updateState { current in
            current.words = Array(repeating: "", count: count > 0 ? count : current.words.count)
            current.suggestions = nil
            current.mismatchedIndices = []
        }
        syncFields()
    }

    private func fail(_ fields: LoomRecord, call: LoomCall) {
        call.send("importFailed", [.record(fields)])
    }

    private func presentImportError(_ error: WalletContext.WalletError, call: LoomCall) {
        guard error != .authorizationCancelled else { return }
        if error == .recoveryPhraseOutdated {
            endImportFlow()
        }
        fail(LoomRecord(walletErrorFields(error)), call: call)
    }

    private func setImporting(_ value: Bool) {
        updateState { $0.isImporting = value }
    }

    public func submit(call: LoomCall) {
        let state = stateValue.with { $0 }
        let targetWindow = walletUIWindow(context, call.walletScreen)
        if !isVerification {
            guard let wallet = snapshot?(), walletCanSubmitImport(state, walletState: wallet, isMnemonicWord: walletContext.isMnemonicWord) else { return }
        }
        let words = isVerification ? [] : state.words.map(walletNormalizeWord)
        let failed: (WalletContext.WalletError) -> Void = { [weak self] error in
            guard let self else { return }
            if error == .authorizationCancelled { self.endImportFlow() }
            self.setImporting(false)
            self.presentImportError(error, call: call)
        }
        let completed: (WalletContext.WalletInfo) -> Void = { [weak self] _ in
            guard let self else { return }
            _ = self.activePreparedRecoveryImport.swap(nil)
            _ = self.preparedImportWords.swap(nil)
            self.importFlow.end()
            call.send("completed", [.bool(true)])
        }
        switch mode {
        case .enterRecoveryPhrase:
            guard let prepareRecovery, let completeRecovery else { return }
            guard walletContext.isMnemonicValid(words: words) else { return fail(LoomRecord(walletErrorFields(.invalidMnemonic)), call: call) }
            setImporting(true)
            let proceed: (WalletContext.PreparedRecoveryPhraseImport) -> Void = { [weak self] prepared in
                guard let self else { return }
                switch prepared.disposition {
                case .currentWallet:
                    let operation = self.importFlow.authorize() |> mapToSignal { completeRecovery(prepared, $0) }
                    self.operationDisposable.set((walletSpinner(operation, progress: self.submitProgress, window: targetWindow)
                        |> deliverOnMainQueue).start(next: completed, error: failed))
                case .replacement:
                    self.setImporting(false)
                    self.fail(["code": "wrongPhrase", "address": .string(self.snapshot?().phase.walletInfo?.address ?? "")], call: call)
                    self.endImportFlow()
                }
            }
            if let prepared = activePreparedRecoveryImport.with({ $0 }), preparedImportWords.with({ $0 }) == words { return proceed(prepared) }
            discardPreparedRecoveryImport()
            let operation = importFlow.authorize() |> mapToSignal { prepareRecovery(words, $0) }
            operationDisposable.set((walletSpinner(operation, progress: submitProgress, window: targetWindow)
                |> deliverOnMainQueue).start(next: { [weak self] prepared in
                    guard let self else { return }
                    _ = self.activePreparedRecoveryImport.swap(prepared)
                    _ = self.preparedImportWords.swap(words)
                    proceed(prepared)
                }, error: failed))
        case let .enableBackup(expectedAddress):
            guard let enableBackup else { return }
            setImporting(true)
            let operation = importFlow.authorize() |> mapToSignal { enableBackup(expectedAddress, words, $0) }
            operationDisposable.set((walletSpinner(operation, progress: submitProgress, window: targetWindow)
                |> deliverOnMainQueue).start(next: completed, error: { [weak self] error in
                    guard let self else { return }
                    self.importFlow.end()
                    self.setImporting(false)
                    if error != .authorizationCancelled { call.send("backupFailed", [.record(LoomRecord(walletErrorFields(error)))]) }
                }))
        case .importWallet:
            guard let importWallet else { return }
            guard walletContext.isMnemonicValid(words: words) else { return fail(LoomRecord(walletErrorFields(.invalidMnemonic)), call: call) }
            setImporting(true)
            operationDisposable.set(performWalletAuthorizedOperation(context: context, window: targetWindow, progress: submitProgress, operation: { [importFlow] password in
                importFlow.authorize() |> mapToSignal { importWallet(words, password, $0) }
            }, next: { [weak self] _ in
                guard let self else { return }
                self.importFlow.end()
                call.send("imported", [])
            }, failed: failed))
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
            updateState { $0.mismatchedIndices = Set(mismatchedIndices) }
            if !mismatchedIndices.isEmpty {
                call.send("verificationFailed", [])
            } else {
                _ = didCompleteVerification.swap(true)
                publish()
                onVerified?(submitProgress)
                if allowsRepeatedCompletion {
                    _ = didCompleteVerification.swap(false)
                    publish()
                }
            }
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

    static func record(_ state: WalletImportState, mode: WalletImportMode, verificationIndices: [Int],
                       didCompleteVerification: Bool, isMnemonicWord: (String) -> Bool) -> LoomProtectedWordState {
        let purpose: LoomProtectedWordState.Mode
        switch mode {
        case .importWallet: purpose = .importWallet
        case .enterRecoveryPhrase: purpose = .enterRecoveryPhrase
        case .enableBackup: purpose = .enableBackup
        case .verify: purpose = .verify
        }
        let fields: [LoomProtectedWordState.Field] = state.words.map { word in
            if word.isEmpty { return .empty }
            let normalized = walletNormalizeWord(word)
            if normalized.isEmpty { return .whitespace }
            return isMnemonicWord(normalized) ? .mnemonic : .unknown
        }
        return LoomProtectedWordState(mode: purpose, fields: fields, importing: state.isImporting, pending: state.isPending,
            authorizing: state.authorizationPromptShown, verified: didCompleteVerification, pasteable: state.hasPasteboardText,
            indices: verificationIndices, mismatches: Array(state.mismatchedIndices), suggestions: state.suggestions.map { ($0.index, $0.words.count) })
    }
}
