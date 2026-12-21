import AppAnalytics
import Foundation
import FeatureNavigation
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import PasscodeCore
import Postbox
import SwiftSignalKit
import LoomAppKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import WalletContext

func walletCollectibleGiftSlug(name: String) -> String? {
    guard let hash = name.lastIndex(of: "#") else {
        return nil
    }
    let title = name[..<hash].filter { $0.isLetter || $0.isNumber }
    let number = name[name.index(after: hash)...].trimmingCharacters(in: .whitespacesAndNewlines)
    guard !title.isEmpty, !number.isEmpty, number.allSatisfy(\.isNumber) else {
        return nil
    }
    return String(title) + "-" + number
}

func walletTransactionComment(_ value: String?) -> String? {
    guard var value = value else {
        return nil
    }
    value = value.trimmingCharacters(in: .whitespacesAndNewlines)
    return value.isEmpty ? nil : value
}

@available(macOS 10.15, *)
func walletPreviewTransactionPeer(recipient: String, recipientPeer: EnginePeer?) -> WalletContext.Transaction.Peer {
    return recipientPeer.map { .user($0, address: recipient, domain: nil) } ?? .address(recipient, domain: nil)
}

@available(macOS 10.15, *)
func walletTransactionDisplayCollectible(_ collectible: WalletContext.Transaction.CollectibleTransfer) -> WalletContext.Collectible {
    let kind: WalletContext.Collectible.Kind
    switch collectible.kind {
    case .gift: kind = .gift
    case .username: kind = .username
    case .anonymousNumber: kind = .anonymousNumber
    case .other: kind = .other
    }
    return WalletContext.Collectible(
        address: collectible.address,
        name: collectible.name,
        subtitle: "",
        kind: kind,
        collectionName: collectible.collectionName,
        collectionUrl: collectible.collectionUrl,
        giftSlug: collectible.nft?.gift?.slug ?? (kind == .gift ? walletCollectibleGiftSlug(name: collectible.name) : nil),
        nft: collectible.nft
    )
}

enum WalletTransactionPreviewOperation: String, Equatable {
    case ready
    case preparing
    case submitting
    case confirmed

    var isTerminal: Bool { self == .confirmed }
}

@available(macOS 10.15, *)
struct WalletAuthorizationState: Equatable {
    var walletState: WalletContext.State?
    var transaction: WalletContext.Transaction?
    var preparedTransfer: WalletContext.PreparedTransfer?
    var displayedFee: Int64?
    var previewOperation: WalletTransactionPreviewOperation = .ready
    var comment: String = ""
    var decryptedComment: String? = nil
    var isDecryptingComment: Bool = false
    var encryptComment: Bool = false
    var isAuthorizingComment: Bool = false
}

@available(macOS 10.15, *)
func walletTransactionCollectibleHeroContent(_ state: WalletAuthorizationState, subject: WalletTransactionSubject) -> WalletCollectiblePlayback.Content? {
    let collectible: WalletContext.Collectible
    let media: WalletContext.Transaction.CollectibleTransfer?
    switch subject {
    case .preview:
        return nil
    case let .collectiblePreview(_, _, item):
        collectible = state.preparedTransfer?.collectible ?? item
        media = WalletContext.Transaction.CollectibleTransfer(collectible: item)
    case let .transaction(original):
        let transaction = state.transaction ?? original
        guard transaction.kind != .keyChange, let item = transaction.collectible else { return nil }
        collectible = walletTransactionDisplayCollectible(item)
        media = item
    }
    return .init(collectible: collectible, gift: collectible.nft?.gift != nil || collectible.giftSlug != nil, image: media?.image, lottie: media?.lottie)
}

@available(macOS 10.15, *)
public final class WalletTransferAuthorization {
    private let context: any AccountContextProtocol
    private let environment: WalletUIEnvironment
    public let walletContext: WalletContext
    private let subject: WalletTransactionSubject
    private let origin: WalletTransactionOrigin
    private let decryptCommentOnOpen: Bool
    private let transferAnimation: WalletSendTransferAnimation?
    private let onSuccess: (() -> Void)?
    private let previewTimestamp: Int32
    public var transaction: WalletContext.Transaction? { state.transaction }
    public var displayedFee: Int64? { state.displayedFee }
    public var counterparty: WalletContext.Transaction.Peer {
        transaction?.peer ?? walletPreviewTransactionPeer(recipient: state.preparedTransfer?.recipient ?? subjectAddress, recipientPeer: subjectRecipient)
    }
    public var prepare: ((String, Int64, Bool, String?, Bool, PasscodeSession?, Int64?) -> Signal<WalletContext.PreparedTransfer, WalletContext.WalletError>)?
    public var discard: ((WalletContext.PreparedTransfer) -> Void)?
    public var monitor: ((String) -> Signal<Bool, NoError>)?
    public var decrypt: (() -> Void)?
    public let isPreview: Bool
    private let subjectAddress: String
    public let subjectAmount: Int64
    private let subjectSendAll: Bool
    public let subjectCollectible: WalletContext.Collectible?
    private let subjectRecipient: EnginePeer?

    public let actionsDisposable = DisposableSet()
    private let transferDisposable = MetaDisposable()
    private let returnToWalletDisposable = MetaDisposable()
    private var pendingReturn: ((Bool) -> Void)?
    public let decryptCommentDisposable = MetaDisposable()
    private let commentSessionDisposable = MetaDisposable()
    public let firstIncomingTransferDisposable = MetaDisposable()
    private let restoreAuthorization: WalletFlowAuthorization

    let images: any FeaturePeerAvatarSource
    let amountHero = WalletAmountHeroLoom()
    let collectibleHero: WalletCollectiblePlayback
    private weak var screen: LoomScreenController?

    private var state: WalletAuthorizationState
    private var commentSession: PasscodeSession? = nil
    private var commentSessionGeneration: UInt64 = 0
    private var commentSessionHandedOff = false
    private var commentRevision = 0
    private var preparingForSend = false
    private var preparedTransferNeedsRefresh = false
    private var didCleanUp = false
    private let publisher = WalletLoomPublisher()

    init(
        context: any AccountContextProtocol,
        environment: WalletUIEnvironment,
        walletContext: WalletContext,
        subject: WalletTransactionSubject,
        origin: WalletTransactionOrigin,
        decryptCommentOnOpen: Bool,
        transferAnimation: WalletSendTransferAnimation?,
        onSuccess: (() -> Void)?
    ) {
        self.context = context
        self.environment = environment
        self.walletContext = walletContext
        self.subject = subject
        self.origin = origin
        self.decryptCommentOnOpen = decryptCommentOnOpen
        self.transferAnimation = transferAnimation
        self.onSuccess = onSuccess
        self.previewTimestamp = Int32(Date().timeIntervalSince1970)
        self.restoreAuthorization = WalletFlowAuthorization(walletContext: walletContext, reason: walletRestoreFlowReason)

        let initialComment: String?
        switch subject {
        case let .transaction(transaction):
            self.isPreview = false
            self.subjectAddress = transaction.peer.address ?? ""
            self.subjectAmount = transaction.amount
            self.subjectSendAll = false
            initialComment = nil
            self.subjectCollectible = nil
            self.subjectRecipient = nil
        case let .preview(address, amount, sendAll, comment, _):
            self.isPreview = true
            self.subjectAddress = address
            self.subjectAmount = amount
            self.subjectSendAll = sendAll
            initialComment = comment
            self.subjectCollectible = nil
            self.subjectRecipient = nil
        case let .collectiblePreview(address, recipientPeer, collectible):
            self.isPreview = true
            self.subjectAddress = address
            self.subjectAmount = 0
            self.subjectSendAll = false
            initialComment = nil
            self.subjectCollectible = collectible
            self.subjectRecipient = recipientPeer
        }

        var initialState = WalletAuthorizationState()
        initialState.walletState = walletContext.stateValue
        initialState.comment = initialComment ?? ""
        if case let .transaction(transaction) = subject {
            initialState.transaction = transaction
        } else if case let .preview(_, _, _, _, initialFee) = subject {
            initialState.displayedFee = initialFee
        }
        self.state = initialState
        let artwork = LoomImagePipeline()
        self.images = FeaturePeerAvatars.make(account: context.account, fallback: artwork)
        let collectibleContent = walletTransactionCollectibleHeroContent(initialState, subject: subject)
        self.collectibleHero = WalletCollectiblePlayback(context: context, environment: environment, content: collectibleContent)

        actionsDisposable.add(returnToWalletDisposable)
        actionsDisposable.add(transferDisposable)
        actionsDisposable.add(decryptCommentDisposable)
        actionsDisposable.add(commentSessionDisposable)
        actionsDisposable.add(firstIncomingTransferDisposable)

        collectibleHero.registerImages(in: artwork)
        if let peer = context.myPeer { images.update([peer]) }

        if isPreview, subjectCollectible == nil {
            actionsDisposable.add(((AppActions.perform(.walletAppPasslock, context) ?? .single(false))
            |> filter { $0 }
            |> deliverOnMainQueue).start(next: { [weak self] _ in
                self?.invalidateCommentSession()
            }))
        }

        actionsDisposable.add((appearanceSignal |> deliverOnMainQueue).start(next: { [weak self] _ in
            self?.publish()
        }))

    }

    public func begin() {
        if isPreview, state.preparedTransfer == nil, state.previewOperation == .ready {
            prepareCurrentComment(revision: 0, submitAfterPreparation: false)
        }
    }

    deinit {
        cleanup()
    }

    func cleanup() {
        guard !didCleanUp else { return }
        didCleanUp = true
        if isPreview, !state.previewOperation.isTerminal, state.previewOperation != .submitting, let preparedTransfer = state.preparedTransfer {
            discard?(preparedTransfer)
        }
        if !commentSessionHandedOff {
            commentSession?.invalidate()
        }
        commentSession = nil
        restoreAuthorization.end()
        actionsDisposable.dispose()
    }

    private var window: Window {
        walletUIWindow(context, screen)
    }

    public func attach(_ call: LoomCall) {
        if screen == nil { screen = call.walletScreen }
    }

    private func closeModal() {
        screen?.hostModal?.close()
    }

    public var reviewState: (operation: String, sendAll: Bool, amount: Int64?, timestamp: Int32, scale: Double, chat: Bool, decrypt: Bool) {
        let prepared = state.preparedTransfer
        return (state.previewOperation.rawValue, prepared?.isSendAll ?? subjectSendAll, prepared?.amount, previewTimestamp, Double(System.backingScale), origin == .chat, decryptCommentOnOpen)
    }

    public var commentState: (text: String, encrypted: Bool, authorizing: Bool, decrypted: String?, decrypting: Bool) {
        (state.comment, state.encryptComment, state.isAuthorizingComment, state.decryptedComment, state.isDecryptingComment)
    }

    public var artworkItem: (WalletContext.Collectible, Bool)? {
        collectibleHero.content.map { ($0.collectible, $0.gift) }
    }

    public var transactionHash: String? {
        guard let tx = transaction else { return nil }
        return [tx.transactionHash, tx.id, tx.externalMessageHash].lazy.compactMap { $0.flatMap(walletNormalizedTransactionHash) }.first
    }

    public func title(_ peer: EnginePeer?) -> String? {
        (peer?._asPeer() ?? context.myPeer).map { environment.peerTitle($0, compact: false) }
    }

    public func subscribe(_ update: @escaping () -> Void) -> () -> Void {
        publisher.subscribe(initial: .null) { _ in update() }
    }

    private func publish() { publisher.send(.null) }

    private func updateState(_ mutate: (inout WalletAuthorizationState) -> Void) {
        var updated = state
        mutate(&updated)
        guard updated != state else { return }
        state = updated
        collectibleHero.update(walletTransactionCollectibleHeroContent(updated, subject: subject))
        publish()
    }

    private func updateState(_ transform: (WalletAuthorizationState) -> WalletAuthorizationState) {
        updateState { $0 = transform($0) }
    }

    public func matchesExternal(_ candidate: WalletContext.Transaction, _ original: WalletContext.Transaction) -> Bool {
        walletTransactionHashMatches(candidate.externalMessageHash, original.externalMessageHash)
    }

    public func receive(_ walletState: WalletContext.State, transaction: WalletContext.Transaction?, reset: Bool) {
        if reset { decryptCommentDisposable.set(nil) }
        updateState {
            $0.walletState = walletState
            $0.transaction = transaction
            if reset {
                $0.decryptedComment = nil
                $0.isDecryptingComment = false
            }
        }
    }

    public func decryptionState(_ busy: Bool, text: String?, error: WalletContext.WalletError?) {
        updateState { $0.isDecryptingComment = busy; $0.decryptedComment = text }
        if let error, error != .authorizationCancelled {
            showTransactionNotice("decryptFailed", LoomRecord(walletErrorFields(error)), for: window)
        }
    }

    public func authorizeComment(_ info: WalletContext.WalletInfo, resume: @escaping () -> Void, cancel: @escaping () -> Void) {
        let target = window
        if info.canSign {
            restoreAuthorization.end()
            resume()
        } else if info.canExportPhrase {
            decryptCommentDisposable.set(walletRestoreSigningAccess(context: context, environment: environment, window: target,
                walletContext: walletContext, authorization: restoreAuthorization, retry: { [weak self] in
                    cancel()
                    self?.decrypt?()
                }, next: resume, failed: cancel))
        } else {
            showTransactionNotice("phraseRequired", for: target) { [context, walletContext] accepted in
                guard accepted, LoomScreens.present("wallet.import", context: context, native: ["wallet": walletContext, "mode": WalletImportMode.enterRecoveryPhrase], window: target, onResult: { if $0 == "imported" { resume() } }) != nil else { return cancel() }
            }
        }
    }

    public func firstReceipt() -> Bool {
        guard screen?.window != nil else { return false }
        LoomScreens.present("wallet.info", context: context, state: ["mode": "firstGrams"], window: window)
        return true
    }

    private func showTransactionNotice(_ kind: String, _ fields: LoomRecord = [:], for window: Window, answered: ((Bool) -> Void)? = nil) {
        showNotice("wallet.transaction.notice", kind, fields, context: context, for: window) { answered?($0.isTruthy) }
    }

    private func reportTransferError(_ error: WalletContext.WalletError?) {
        let code: String
        switch error {
        case .authorizationCancelled: return
        case .insufficientBalance: code = "insufficientBalance"
        case .commentTooLong: code = "commentTooLong"
        case .commentEncryptionRecipientUnavailable: code = "encryptionRecipientUnavailable"
        case .commentEncryptionFailed: code = "encryptionFailed"
        default: code = "failed"
        }
        let targetWindow = window
        let context = self.context
        let environment = self.environment
        let walletContext = self.walletContext
        showTransactionNotice("transferFailed", ["code": .string(code), "collectible": .bool(subjectCollectible != nil)], for: targetWindow) { accepted in
            guard accepted, case let .wallet(info) = walletContext.stateValue.phase,
                  let controller = LoomScreens.controller("wallet.receive", context: context, state: ["address": .string(info.address)], native: ["environment": environment, "wallet": walletContext]) else {
                return
            }
            LoomScreens.present(controller, for: targetWindow)
        }
    }

    private func discardCurrentPreparedTransfer() {
        guard let previous = state.preparedTransfer, subjectCollectible == nil else {
            return
        }
        discard?(previous)
        updateState { $0.preparedTransfer = nil }
    }

    private func invalidateCommentSession() {
        commentSessionGeneration &+= 1
        if !commentSessionHandedOff {
            commentSession?.invalidate()
        }
        commentSession = nil
        commentSessionDisposable.set(nil)
        if state.isAuthorizingComment {
            updateState { $0.isAuthorizingComment = false }
        }
        let operation = state.previewOperation
        if operation != .submitting && !operation.isTerminal {
            preparingForSend = false
            if state.encryptComment {
                commentRevision += 1
                transferDisposable.set(nil)
                discardCurrentPreparedTransfer()
                updateState { $0.previewOperation = .ready }
            }
        }
    }

    private func installCommentSession(_ session: PasscodeSession) {
        if commentSession !== session {
            commentSession?.invalidate()
        }
        commentSession = session
        commentSessionHandedOff = false
        guard let expiresAt = session.expiresAt else {
            return
        }
        let interval = max(0.0, expiresAt - ProcessInfo.processInfo.systemUptime)
        delay(interval, closure: { [weak self, weak session] in
            guard let self, let session, self.commentSession === session else {
                return
            }
            self.invalidateCommentSession()
        })
    }

    private func requestCommentSession(forSend: Bool) {
        guard !state.isAuthorizingComment, isPreview, subjectCollectible == nil else {
            return
        }
        invalidateCommentSession()
        commentRevision += 1
        transferDisposable.set(nil)
        discardCurrentPreparedTransfer()
        let generation = commentSessionGeneration
        preparingForSend = forSend
        updateState {
            $0.isAuthorizingComment = true
            $0.previewOperation = .ready
        }
        commentSessionDisposable.set((walletContext.beginCommentEncryptionSession()
        |> deliverOnMainQueue).start(next: { [weak self] session in
            guard let self, self.commentSessionGeneration == generation else {
                session.invalidate()
                return
            }
            self.installCommentSession(session)
            self.updateState {
                $0.isAuthorizingComment = false
                $0.encryptComment = true
            }
            if forSend {
                self.commentRevision += 1
                self.transferDisposable.set(nil)
                self.prepareCurrentComment(revision: self.commentRevision, submitAfterPreparation: true)
            } else {
                self.previewCommentUpdated()
            }
        }, error: { [weak self] error in
            guard let self, self.commentSessionGeneration == generation else {
                return
            }
            self.preparingForSend = false
            self.updateState {
                $0.isAuthorizingComment = false
                $0.previewOperation = .ready
            }
            self.reportTransferError(error)
        }))
    }

    private func previewCommentUpdated() {
        commentRevision += 1
        let revision = commentRevision
        transferDisposable.set(nil)
        preparingForSend = false
        updateState { $0.previewOperation = .ready }
        if state.isAuthorizingComment {
            return
        }
        if state.encryptComment && commentSession?.isValid != true {
            discardCurrentPreparedTransfer()
            return
        }
        let comment = walletTransactionComment(state.comment)
        let wantsEncryption = state.encryptComment && comment != nil
        if let preparedTransfer = state.preparedTransfer,
           !preparedTransferNeedsRefresh,
           preparedTransfer.comment == comment,
           preparedTransfer.commentEncrypted == wantsEncryption,
           TimeInterval(preparedTransfer.expiresAt) > Date().timeIntervalSince1970 {
            return
        }
        updateState { $0.previewOperation = .preparing }
        delay(0.35, closure: { [weak self] in
            guard let self, self.commentRevision == revision else {
                return
            }
            self.prepareCurrentComment(revision: revision, submitAfterPreparation: false)
        })
    }

    private func prepareCurrentComment(revision: Int?, submitAfterPreparation: Bool) {
        guard isPreview, !state.isAuthorizingComment else {
            return
        }
        if let revision = revision, revision != commentRevision {
            return
        }
        let encryptComment = state.encryptComment && subjectCollectible == nil
        if encryptComment && commentSession?.isValid != true {
            invalidateCommentSession()
            if submitAfterPreparation {
                requestCommentSession(forSend: true)
            }
            return
        }
        let comment = walletTransactionComment(state.comment)
        let address = state.preparedTransfer?.recipient ?? subjectAddress
        preparingForSend = submitAfterPreparation
        updateState { $0.previewOperation = .preparing }
        let current = state.preparedTransfer
        let requestedAmount = current?.requestedAmount ?? subjectAmount
        let sendAll = current?.isSendAll ?? subjectSendAll
        guard let prepare else { return }
        let estimate: Int64?
        if case let .preview(_, _, _, initialComment, fee) = subject, !preparedTransferNeedsRefresh, current == nil,
           comment == walletTransactionComment(initialComment) {
            estimate = fee
        } else { estimate = nil }
        transferDisposable.set((prepare(address, requestedAmount, sendAll, comment, encryptComment, commentSession, estimate)
        |> deliverOnMainQueue).start(next: { [weak self] updatedTransfer in
            guard let self else { return }
            if let revision = revision, revision != self.commentRevision {
                self.discard?(updatedTransfer)
                return
            }
            let shouldSubmit = submitAfterPreparation || self.preparingForSend
            self.preparingForSend = false
            self.preparedTransferNeedsRefresh = false
            if let previous = self.state.preparedTransfer, previous.id != updatedTransfer.id {
                self.discard?(previous)
            }
            self.updateState {
                $0.preparedTransfer = updatedTransfer
                $0.displayedFee = updatedTransfer.fee
            }
            if shouldSubmit {
                self.submitPrepared(updatedTransfer)
            } else {
                self.updateState { $0.previewOperation = .ready }
            }
        }, error: { [weak self] error in
            guard let self else { return }
            if let revision = revision, revision != self.commentRevision {
                return
            }
            self.preparingForSend = false
            self.updateState { $0.previewOperation = .ready }
            self.reportTransferError(error)
        }))
    }

    private func submitPrepared(_ preparedTransfer: WalletContext.PreparedTransfer) {
        updateState { $0.previewOperation = .submitting }
        performSubmit(preparedTransfer)
    }

    private func performSubmit(_ preparedTransfer: WalletContext.PreparedTransfer) {
        let analyticsContext = screen?.analyticsContext ?? Analytics.shared.unresolvedContext()
        let presentation = analyticsContext.beginPresentation()
        defer { withExtendedLifetime(presentation) {} }
        preparedTransferNeedsRefresh = false
        let recipientName = subjectRecipient.map { environment.peerTitle($0._asPeer(), compact: false) }
        var session: PasscodeSession? = nil
        if preparedTransfer.commentEncrypted, let current = commentSession, current.isValid {
            session = current
            commentSessionHandedOff = true
        }
        let targetWindow = window
        guard let transferAnimation, subjectCollectible == nil else {
            updateState { $0.previewOperation = .confirmed }
            closeModal()
            submitWalletTransferDetached(context: context, environment: environment, walletContext: walletContext, prepared: preparedTransfer, window: targetWindow, recipientName: recipientName, session: session, submitted: { [onSuccess] in
                onSuccess?()
            }, analyticsContext: analyticsContext)
            return
        }
        var returnedToWallet = false
        let returnToWallet: () -> Void = { [weak self] in
            guard let self, !returnedToWallet else {
                return
            }
            returnedToWallet = true
            self.returnToWalletDisposable.set(nil)
            let presentationId = "pending:\(preparedTransfer.id)"
            guard self.walletContext.stateValue.transactions.items.contains(where: { $0.presentationId == presentationId && $0.status != .failed }) else {
                self.updateState { current in
                    var current = current
                    current.previewOperation = .confirmed
                    return current
                }
                self.closeModal()
                return
            }
            self.pendingReturn = { [weak self] fly in
                guard let self else { return }
                #if arch(arm64)
                let source = fly ? self.amountHero.takeTransferDiamond(beforeRelease: {
                    _ = self.screen?.handle("transferLeaves")
                }) : nil
                #else
                let source: WalletSendTransferAnimationSource? = nil
                #endif
                if !transferAnimation(presentationId, source) {
                    source?.diamond.isRenderingEnabled = false
                    source?.diamond.slot.view.removeFromSuperview()
                }
                self.closeModal()
            }
            if self.screen?.handle("transferReturns") != true {
                self.returnHome(fly: false)
            }
        }
        submitWalletTransferDetached(context: context, environment: environment, walletContext: walletContext, prepared: preparedTransfer, window: targetWindow, recipientName: recipientName, session: session, submitted: { [onSuccess] in
            returnToWallet()
            onSuccess?()
        }, failed: { [weak self] in
            self?.returnToWalletDisposable.set(nil)
            self?.closeModal()
        }, analyticsContext: analyticsContext)
        if let pending = monitor?(preparedTransfer.id) {
            returnToWalletDisposable.set(analyticsContext.preservingPresentation(pending).start(next: { _ in returnToWallet() }))
        }
    }

    public func send() {
        guard isPreview, !preparingForSend, state.previewOperation == .ready || state.previewOperation == .preparing else {
            return
        }
        if state.isAuthorizingComment {
            return
        }
        if state.encryptComment, subjectCollectible == nil, commentSession?.isValid != true {
            requestCommentSession(forSend: true)
            return
        }
        if state.previewOperation == .preparing {
            preparingForSend = true
            return
        }
        guard let preparedTransfer = state.preparedTransfer else {
            prepareCurrentComment(revision: nil, submitAfterPreparation: true)
            return
        }
        let comment = walletTransactionComment(state.comment)
        let isExpired = TimeInterval(preparedTransfer.expiresAt) <= Date().timeIntervalSince1970
        let wantsEncryption = state.encryptComment && comment != nil && subjectCollectible == nil
        if preparedTransferNeedsRefresh || preparedTransfer.comment != comment || preparedTransfer.commentEncrypted != wantsEncryption || isExpired {
            prepareCurrentComment(revision: nil, submitAfterPreparation: true)
        } else {
            submitPrepared(preparedTransfer)
        }
    }

    public func updateComment(_ text: String) {
        guard isPreview else {
            return
        }
        let operation = state.previewOperation
        guard operation == .ready || (operation == .preparing && !preparingForSend) else {
            return
        }
        guard state.comment != text else { return }
        updateState { $0.comment = text }
        previewCommentUpdated()
    }

    public func toggleEncryptComment() {
        guard isPreview, subjectCollectible == nil else {
            return
        }
        guard state.previewOperation == .ready || (state.previewOperation == .preparing && !preparingForSend) else {
            return
        }
        if state.encryptComment || state.isAuthorizingComment {
            invalidateCommentSession()
            updateState { $0.encryptComment = false }
            previewCommentUpdated()
        } else {
            requestCommentSession(forSend: false)
        }
    }

    public func returnHome(fly: Bool) {
        let finish = pendingReturn
        pendingReturn = nil
        finish?(fly)
    }

    public func openWallet() {
        showWallet(context: context, environment: environment, walletContext: walletContext, for: context.window)
    }

    public func sendToCounterparty(_ target: EnginePeer?, addressText: String) {
        let targetWindow = context.window
        let address = addressText.isEmpty ? nil : addressText
        let normalized = address.map { walletSendRecipientAddress($0) ?? $0 }
        let context = self.context
        let environment = self.environment
        let walletContext = self.walletContext
        let transferAnimation = self.transferAnimation
        let openSend: (Peer?) -> Void = { [weak self] peer in
            self?.closeModal()
            if let peer {
                LoomScreens.present("wallet.send", context: context, state: ["initialAddress": .string(normalized ?? "")], native: ["wallet": walletContext, "environment": environment, "peer": peer, "animation": transferAnimation as Any], window: targetWindow)
            } else if let normalized {
                LoomScreens.present(WalletLoomScreens.transferScreen(normalized), context: context, state: ["initialAddress": .string(normalized)], native: ["wallet": walletContext, "environment": environment, "animation": transferAnimation as Any], window: targetWindow)
            }
        }
        openSend(target?._asPeer())
    }

    public func showWhatsGram(fromRow: Bool, call: LoomCall) {
        let source: LoomModalSource = fromRow ? (call.origin as? LoomView).map { .element("whats_gram", in: $0) } ?? .automatic : .automatic
        LoomScreens.present("wallet.info", context: context, state: ["mode": "wallet"], source: source, window: window)
    }
}

@available(macOS 10.15, *)
extension WalletTransferAuthorization {
    struct Built {
        let environment: LoomUIEnvironment
        let libraries: LoomLibraries
        let images: LoomImageSource
        let authorization: WalletTransferAuthorization
        let media: LoomNativeControlFactory
        let layers: LoomHostedLayerFactory?
        let meta: [String: Value]
        let onClose: () -> Void
    }

    private static func analytics(subject: WalletTransactionSubject) -> AnalyticsScreen {
        switch subject {
        case .transaction: return .walletTransaction
        case .preview: return .walletTransferConfirmation
        case .collectiblePreview: return .walletCollectibleConfirmation
        }
    }

    static func make(
        baseEnvironment: LoomUIEnvironment,
        context: any AccountContextProtocol,
        environment: WalletUIEnvironment,
        walletContext: WalletContext,
        subject: WalletTransactionSubject,
        origin: WalletTransactionOrigin,
        decryptCommentOnOpen: Bool,
        transferAnimation: WalletSendTransferAnimation?,
        onSuccess: (() -> Void)?
    ) -> Built {
        let flow = WalletTransferAuthorization(
            context: context,
            environment: environment,
            walletContext: walletContext,
            subject: subject,
            origin: origin,
            decryptCommentOnOpen: decryptCommentOnOpen,
            transferAnimation: transferAnimation,
            onSuccess: onSuccess
        )
        let libraries = LoomLibraries([
            LoomTelegramLibraries.walletAmount,
        ])
        flow.amountHero.implement(libraries)
        let collectibleLayers = flow.collectibleHero.layers
        return Built(
            environment: walletLoomEnvironment(baseEnvironment),
            libraries: libraries,
            images: flow.images, authorization: flow,
            media: flow.amountHero.media,
            layers: { element in
                if element.style.image == "walletCommentLock" { return WalletLottieLayer() }
                return collectibleLayers(element)
            },
            meta: ["analytics": .string(analytics(subject: subject).rawValue)],
            onClose: { flow.cleanup() }
        )
    }
}
