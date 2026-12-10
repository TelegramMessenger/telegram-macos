import Cocoa
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramContext
import TelegramTheme
import TelegramUtils
import PeerAvatarHooks
import InputDataUI
import Localization
import WalletContext
import PasscodeCore
import AppAnalytics
import CurrencyFormat
import LoomCore
import LoomUI
import LoomTelegram

struct WalletParsedRecipient {
    let address: String
    let amount: Int64?
    let comment: String?
}

func walletParseRecipient(_ value: String) -> WalletParsedRecipient {
    var address = value.trimmingCharacters(in: .whitespacesAndNewlines)
    var amount: Int64? = nil
    var comment: String? = nil
    if let components = URLComponents(string: address), components.scheme?.lowercased() == "ton" {
        if components.host?.lowercased() == "transfer" {
            address = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        } else if let host = components.host, !host.isEmpty {
            address = host
        }
        if let amountValue = components.queryItems?.first(where: { $0.name == "amount" })?.value, let parsedAmount = Int64(amountValue), parsedAmount > 0 {
            amount = parsedAmount
        }
        if let text = components.queryItems?.first(where: { $0.name == "text" })?.value, !text.isEmpty {
            comment = text
        }
    }
    return WalletParsedRecipient(address: address, amount: amount, comment: comment)
}

enum WalletSendAmountSource: Equatable {
    case manual
    case transferLink
}

@available(macOS 10.15, *)
struct WalletSendState: Equatable {
    var amount: Int64 = 0
    var comment: String? = nil
    var isCommentPublic: Bool = false
    var isSending: Bool = false
    var mode: WalletSendInputMode = .gram
    var revision: Int = 0
    var balance: Int64? = nil
    var isLoading: Bool = true
    var isResolvingSigningAccess: Bool = false
    var gaslessInfo: WalletGaslessInfo? = nil
    var gaslessMinAmount: Int64 = 0
    var walletPhase: WalletContext.Phase? = nil
    var walletAddress: String? = nil
    var amountSource: WalletSendAmountSource = .manual
    var currency: WalletContext.FiatCurrency = .usd
    var rate: Double? = nil
    var selectedPeer: EnginePeer? = nil
    var isPeerMode: Bool {
        return selectedPeer != nil
    }
    var resolved: WalletContext.ResolvedTransferRecipient? = nil
    var recipientPublicKey: Data? = nil
    var isResolving: Bool = false
    var feeEstimate: WalletSendFeeEstimate? = nil
    var isEstimatingFee: Bool = false
    var linkedPeer: WalletSendLinkedPeer? = nil
}

struct WalletSendLinkedPeer: Equatable {
    let address: String
    let peer: EnginePeer
}

struct WalletSendRecipientPresentation: Equatable {
    let address: String
    let peer: EnginePeer?
    let isLoading: Bool
    let canOpenPeer: Bool
}

@available(macOS 10.15, *)
func walletSendRecipientAddress(_ value: String) -> String? {
    return WalletContext.transferAddress(from: value, preserveBounce: true)
}

@available(macOS 10.15, *)
func walletSendPeerPublicKey(address: String, peerAddress: String, publicKey: Data?) -> Data? {
    guard let account = WalletContext.transferAddress(from: address), account == WalletContext.transferAddress(from: peerAddress) else {
        return nil
    }
    return publicKey
}

@available(macOS 10.15, *)
func walletSendLinkedPeer(_ state: WalletSendState) -> EnginePeer? {
    guard !state.isPeerMode, !state.isResolving, let resolved = state.resolved, let linkedPeer = state.linkedPeer, linkedPeer.address == resolved.address else {
        return nil
    }
    return linkedPeer.peer
}

@available(macOS 10.15, *)
func walletSendCanOpenRecipientChat(_ state: WalletSendState) -> Bool {
    return !state.isSending && !state.isResolvingSigningAccess
}

@available(macOS 10.15, *)
func walletSendIsSelfTransfer(_ state: WalletSendState) -> Bool {
    guard let resolved = state.resolved else {
        return false
    }
    return WalletContext.isSelfTransfer(recipient: resolved.address, walletAddress: state.walletAddress)
}

@available(macOS 10.15, *)
func walletSendFeesAreCovered(_ state: WalletSendState, amount: Int64) -> Bool {
    guard !walletSendIsSelfTransfer(state) else {
        return false
    }
    return WalletContext.isGaslessEligible(amount: amount, gaslessInfo: state.gaslessInfo, minimumAmount: state.gaslessMinAmount)
}

@available(macOS 10.15, *)
func walletShouldSendAll(_ state: WalletSendState) -> Bool {
    guard state.amountSource == .manual, state.amount > 0, let balance = state.balance else {
        return false
    }
    return state.amount == balance && !walletSendFeesAreCovered(state, amount: state.amount)
}

@available(macOS 10.15, *)
struct WalletSendFeeRequest: Equatable {
    let walletAddress: String
    let walletPublicKey: String
    let address: String
    let comment: WalletContext.TransferFeeComment
}

@available(macOS 10.15, *)
struct WalletSendFeeEstimate: Equatable {
    let request: WalletSendFeeRequest
    let fee: Int64?
    var error: WalletContext.WalletError? = nil
}

@available(macOS 10.15, *)
enum WalletSendFeeReadiness: Equatable {
    case estimating
    case ready(Int64)
    case failed(WalletContext.WalletError)
    case changed
}

@available(macOS 10.15, *)
func walletSendFeeRequest(_ state: WalletSendState) -> WalletSendFeeRequest? {
    guard case let .wallet(info) = state.walletPhase, let resolved = state.resolved, !resolved.address.isEmpty else {
        return nil
    }
    let comment: WalletContext.TransferFeeComment
    if let text = walletTransactionComment(state.comment) {
        comment = state.isPeerMode && !state.isCommentPublic ? .encrypted : .plainText(byteCount: text.utf8.count)
    } else {
        comment = .none
    }
    return WalletSendFeeRequest(walletAddress: info.address, walletPublicKey: info.publicKey, address: resolved.address, comment: comment)
}

@available(macOS 10.15, *)
func walletSendFeeReadiness(_ state: WalletSendState, request: WalletSendFeeRequest) -> WalletSendFeeReadiness {
    guard walletSendFeeRequest(state) == request else {
        return .changed
    }
    guard let estimate = state.feeEstimate, estimate.request == request else {
        return .estimating
    }
    if let fee = estimate.fee {
        return .ready(fee)
    }
    return .failed(estimate.error ?? .previewFailed)
}

@available(macOS 10.15, *)
func walletSendInitialFee(_ state: WalletSendState) -> Int64? {
    guard let request = walletSendFeeRequest(state), let estimate = state.feeEstimate, estimate.request == request else {
        return nil
    }
    return estimate.fee
}

@available(macOS 10.15, *)
func walletSendRecipientIsLoading(_ state: WalletSendState) -> Bool {
    return state.isPeerMode && state.resolved == nil && state.isResolving
}

@available(macOS 10.15, *)
enum WalletSendDismissAction: Equatable {
    case close
    case confirm
    case cancelSendingAndClose
}

@available(macOS 10.15, *)
func walletSendDismissAction(_ state: WalletSendState, closesWithoutConfirmation: Bool, hasInput: Bool) -> WalletSendDismissAction {
    if closesWithoutConfirmation {
        return .close
    }
    if state.isSending {
        return .cancelSendingAndClose
    }
    return hasInput ? .confirm : .close
}

@available(macOS 10.15, *)
func walletSendStateForRestoreRetry(_ state: WalletSendState) -> WalletSendState {
    var state = state
    state.isResolvingSigningAccess = false
    return state
}

@available(macOS 10.15, *)
func walletCanSend(_ state: WalletSendState) -> Bool {
    guard state.amount > 0, !state.isResolvingSigningAccess, !state.isSending else {
        return false
    }
    guard !state.isLoading, let balance = state.balance, state.amount <= balance else {
        return false
    }
    return state.resolved != nil
}

public struct WalletPeerSendTarget: Equatable {
    public let address: String
    public let publicKey: Data?

    public init(address: String, publicKey: Data?) {
        self.address = address
        self.publicKey = publicKey
    }
}

@available(macOS 10.15, *)
public func walletPeerSendAddress(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, peerId: PeerId) -> Signal<WalletPeerSendTarget?, NoError> {
    return context.engine.wallet.getUserAddresses(userIds: [peerId], force: true)
    |> map { addresses -> WalletPeerSendTarget? in
        guard let entry = addresses.first(where: { $0.userId == peerId }) else {
            return nil
        }
        let address = entry.address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty else {
            return nil
        }
        return WalletPeerSendTarget(address: address, publicKey: entry.publicKey.isEmpty ? nil : entry.publicKey)
    }
    |> `catch` { _ in Signal<WalletPeerSendTarget?, NoError>.single(nil) }
}

@available(macOS 10.15, *)
func walletOpenRecipientChat(environment: WalletUIEnvironment, window: Window, peerId: PeerId) -> () -> Void {
    return {
        closeAllModals(window: window)
        environment.openChat(peerId)
    }
}

@available(macOS 10.15, *)
public func showWalletSendMoney(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, peer: Peer) {
    showWalletSendMoney(context: context, environment: environment, walletContext: walletContext, peer: peer, analyticsContext: Analytics.shared.unresolvedContext())
}

@available(macOS 10.15, *)
public func showWalletSendMoney(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, peer: Peer, analyticsContext: AnalyticsContext) {
    let analyticsContext = Analytics.shared.captureContext(engine: context.engine, peerId: peer.id, inherited: analyticsContext)
    let presentation = analyticsContext.beginPresentation()
    let completed = walletOpenRecipientChat(environment: environment, window: context.window, peerId: peer.id)
    guard let controller = WalletSendController(context: context, environment: environment, walletContext: walletContext, peer: peer, completed: {
        let presentation = analyticsContext.beginPresentation()
        withExtendedLifetime(presentation) { completed() }
    }) else {
        presentation.end()
        return
    }
    controller.analyticsContext = analyticsContext
    if let modal = controller as? LoomModalController {
        modal.screen.analyticsContext = analyticsContext
    }
    let onDeinit = controller.onDeinit
    controller.onDeinit = {
        onDeinit?()
        presentation.end()
    }
    showModal(with: controller, for: context.window)
}

let walletSendTransferFiatSwitchDelay: Double = 0.54
let walletSendTransferSpinLead: Double = 0.18
let walletSendTransferSpin: (velocity: Float, decay: Float) = (-10.0, 0.9)

func walletTransferSuccessText(isCollectible: Bool, recipient: String) -> String? {
    guard isCollectible else {
        return nil
    }
    return L.wallet.sendControllerCollectibleSent(recipient)
}

private var walletDetachedSubmissions: [String: Disposable] = [:]

@available(macOS 10.15, *)
public func submitWalletTransferDetached(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, prepared: WalletContext.PreparedTransfer, window: Window, recipientName: String?, recipientPeerId: PeerId? = nil, session: PasscodeSession? = nil, showTransferSuccess: Bool = true, submitted: @escaping () -> Void = {}, failed: @escaping () -> Void = {}) {
    submitWalletTransferDetached(context: context, environment: environment, walletContext: walletContext, prepared: prepared, window: window, recipientName: recipientName, recipientPeerId: recipientPeerId, session: session, showTransferSuccess: showTransferSuccess, submitted: submitted, failed: failed, analyticsContext: Analytics.shared.unresolvedContext())
}

@available(macOS 10.15, *)
public func submitWalletTransferDetached(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, prepared: WalletContext.PreparedTransfer, window: Window, recipientName: String?, recipientPeerId: PeerId? = nil, session: PasscodeSession? = nil, showTransferSuccess: Bool = true, submitted: @escaping () -> Void = {}, failed: @escaping () -> Void = {}, analyticsContext: AnalyticsContext) {
    let analyticsContext = Analytics.shared.captureContext(engine: context.engine, peerId: recipientPeerId ?? context.peerId, inherited: analyticsContext)
    let presentation = analyticsContext.beginPresentation()
    defer { withExtendedLifetime(presentation) {} }
    runWalletTransferDetached(environment: environment, analyticsContext: analyticsContext, walletContext: walletContext, transferId: prepared.id, recipientAddress: prepared.recipient, isCollectible: prepared.collectible != nil, window: window, recipientName: recipientName, recipientPeerId: recipientPeerId, hasObservedTransfer: false, showTransferSuccess: showTransferSuccess, submission: walletContext.submitTransfer(prepared, recipientPeerId: recipientPeerId, session: session), submitted: submitted, failed: { error in
        session?.invalidate()
        presentWalletAuthorizationError(environment: environment, error, window: window, fallbackTitle: L.wallet.sendControllerTransferFailedTitle, fallbackText: L.wallet.sendControllerSendFailedInfo)
        failed()
    }, completed: {
        session?.invalidate()
    })
}

@available(macOS 10.15, *)
struct WalletPeerTransferRequest {
    let walletAddress: String
    let walletPublicKey: String
    let address: String
    let amount: Int64
    let sendAll: Bool
    let estimatedFee: Int64?
    let comment: String?
    let commentEncrypted: Bool
    let recipientPublicKey: Data?
}

@available(macOS 10.15, *)
func submitWalletPeerTransferDetached(environment: WalletUIEnvironment, walletContext: WalletContext, request: WalletPeerTransferRequest, registration: WalletContext.PendingTransferRegistration, session: PasscodeSession, window: Window, recipientName: String?, recipientPeerId: PeerId, analyticsContext: AnalyticsContext) {
    var preparedTransfer: WalletContext.PreparedTransfer?
    let submission: Signal<WalletContext.PendingTransfer, WalletContext.WalletError> = walletContext.state
    |> filter { $0.activeOperation == nil }
    |> take(1)
    |> castError(WalletContext.WalletError.self)
    |> mapToSignal { state -> Signal<WalletContext.PreparedTransfer, WalletContext.WalletError> in
        guard case let .wallet(info) = state.phase, info.address == request.walletAddress, info.publicKey == request.walletPublicKey else {
            return .fail(.authorizationCancelled)
        }
        guard let balance = state.balance.currentValue, request.amount <= balance else {
            return .fail(.insufficientBalance(required: request.amount))
        }
        if request.sendAll && balance != request.amount {
            return .fail(.previewFailed)
        }
        return walletContext.prepareTransfer(address: request.address, amount: request.amount, sendAll: request.sendAll, comment: request.comment, commentEncrypted: request.commentEncrypted, recipientPublicKey: request.recipientPublicKey, session: session, pendingRegistration: registration, estimatedFee: request.estimatedFee)
    }
    |> deliverOnMainQueue
    |> mapToSignal { prepared -> Signal<WalletContext.PendingTransfer, WalletContext.WalletError> in
        preparedTransfer = prepared
        return walletContext.submitTransfer(prepared, recipientPeerId: recipientPeerId, session: session, stageUpdated: { stage in
            if stage == .submitted {
                session.invalidate()
            }
        })
    }
    runWalletTransferDetached(environment: environment, analyticsContext: analyticsContext, walletContext: walletContext, transferId: registration.id, recipientAddress: request.address, isCollectible: false, window: window, recipientName: recipientName, recipientPeerId: recipientPeerId, hasObservedTransfer: true, submission: submission, submitted: {}, failed: { error in
        session.invalidate()
        _ = walletContext.discardPendingTransferRegistration(registration).startStandalone()
        if let preparedTransfer {
            _ = walletContext.discardPreparedTransfer(preparedTransfer).startStandalone()
        }
        presentWalletSendError(environment: environment, error, window: window)
    }, completed: {
        session.invalidate()
    })
}

@available(macOS 10.15, *)
private func runWalletTransferDetached(environment: WalletUIEnvironment, analyticsContext: AnalyticsContext, walletContext: WalletContext, transferId: String, recipientAddress: String, isCollectible: Bool, window: Window, recipientName: String?, recipientPeerId: PeerId?, hasObservedTransfer: Bool, showTransferSuccess: Bool = true, submission submissionSignal: Signal<WalletContext.PendingTransfer, WalletContext.WalletError>, submitted: @escaping () -> Void, failed: @escaping (WalletContext.WalletError) -> Void, completed: @escaping () -> Void) {
    let presentation = analyticsContext.beginPresentation()
    defer { withExtendedLifetime(presentation) {} }
    let key = transferId
    let disposables = DisposableSet()
    let observationDisposable = MetaDisposable()
    disposables.add(observationDisposable)
    var submission = WalletDetachedSubmissionState()
    submission.hasObservedTransfer = hasObservedTransfer
    let walletAddress: String?
    if case let .wallet(info) = walletContext.stateValue.phase {
        walletAddress = WalletContext.transferAddress(from: info.address) ?? info.address
    } else {
        walletAddress = nil
    }
    let recipient = walletCollectibleSuccessRecipient(peerName: recipientName, address: recipientAddress)
    let cleanupIfNeeded: () -> Void = {
        if submission.shouldCleanUp {
            walletDetachedSubmissions.removeValue(forKey: key)?.dispose()
        }
    }
    let stopObserving: () -> Void = {
        guard !submission.observationStopped else {
            return
        }
        submission.observationStopped = true
        observationDisposable.set(nil)
        cleanupIfNeeded()
    }
    var dismissPendingAlert: (() -> Void)?
    let dismissSubmissionUnknown: () -> Void = {
        dismissPendingAlert?()
        dismissPendingAlert = nil
    }
    let presentSuccess: () -> Void = {
        guard submission.beginPresentingSuccess() else {
            return
        }
        dismissSubmissionUnknown()
        guard showTransferSuccess, let text = walletTransferSuccessText(isCollectible: isCollectible, recipient: recipient) else {
            return
        }
        if let recipientPeerId {
            let feedbackPresentation = analyticsContext.beginPresentation()
            environment.showModalText(for: window, text: text, button: L.wallet.sendControllerOpenChat, callback: { _ in
                withExtendedLifetime(feedbackPresentation) {
                    closeAllModals(window: window)
                    environment.openChat(recipientPeerId)
                }
            })
        } else {
            environment.showModalText(for: window, text: text)
        }
    }
    let presentationId = "pending:\(transferId)"
    observationDisposable.set(analyticsContext.preservingPresentation(walletContext.state
    |> deliverOnMainQueue).start(next: { state in
        guard !submission.observationStopped else {
            return
        }
        let matchesWallet: Bool
        if let walletAddress, case let .wallet(info) = state.phase {
            matchesWallet = (WalletContext.transferAddress(from: info.address) ?? info.address) == walletAddress
        } else {
            matchesWallet = false
        }
        let transaction = state.transactions.items.first { $0.presentationId == presentationId }
        let hasTransfer = transaction != nil || state.pendingTransfers.contains { $0.id == transferId }
        switch submission.observe(matchesWallet: matchesWallet, status: transaction?.status, hasTransfer: hasTransfer) {
        case .completed:
            stopObserving()
            presentSuccess()
        case .stop:
            if !matchesWallet {
                dismissSubmissionUnknown()
            }
            stopObserving()
        case .none:
            break
        }
    }))
    var didReportSubmission = false
    disposables.add(analyticsContext.preservingPresentation(submissionSignal
    |> deliverOnMainQueue).start(next: { pendingTransfer in
        if !didReportSubmission {
            didReportSubmission = true
            submitted()
        }
        if pendingTransfer.status == .submissionUnknown, !submission.observationStopped {
            dismissSubmissionUnknown()
            dismissPendingAlert = environment.dismissableAlert(for: window, header: L.wallet.sendControllerTransferPendingTitle, info: L.wallet.sendControllerTransferPendingInfo)
        }
    }, error: { error in
        stopObserving()
        submission.submitCompleted = true
        failed(error)
        cleanupIfNeeded()
    }, completed: {
        completed()
        submission.submitCompleted = true
        cleanupIfNeeded()
    }))
    if !(submission.shouldCleanUp) {
        walletDetachedSubmissions[key] = disposables
    }
}

@available(macOS 10.15, *)
private func presentWalletSendError(environment: WalletUIEnvironment, _ error: WalletContext.WalletError, window: Window) {
    switch error {
    case .authorizationCancelled:
        break
    case .commentTooLong, .commentEncryptionRecipientUnavailable, .commentEncryptionFailed:
        let message = walletAuthorizationErrorMessage(error)
        environment.alert(for: window, header: message?.title ?? L.wallet.sendControllerTransferFailedTitle, info: message?.text ?? L.wallet.sendControllerTransferFailedInfo)
    case let .insufficientBalance(required):
        environment.alert(for: window, header: L.wallet.sendControllerInsufficientFundsTitle, info: L.wallet.sendControllerInsufficientFundsInfo(formatGramsText(required, maxDecimalPositions: 9)))
    default:
        presentWalletAuthorizationError(environment: environment, error, window: window, fallbackTitle: L.wallet.sendControllerTransferFailedTitle, fallbackText: L.wallet.sendControllerTransferFailedDetailedInfo)
    }
}

func walletSendLoomEnvironment(_ base: LoomUIEnvironment) -> LoomUIEnvironment {
    return walletLoomEnvironment(base)
}

let walletSendRatePillHeight: CGFloat = 26

struct WalletSendRatePill: Equatable {
    let text: String
    let mode: WalletSendInputMode
}

enum WalletSendRateArrowTrack {
    static let duration: Double = WalletSendRolling.Motion.duration
    static let travel: Double = 22
    private static let weights: [Double] = [0.45, 0.8625, 1.0, 0.8625, 0.45]
    private static let smearThreshold: Double = 0.125

    private struct Sample {
        let time: Double
        let loop: Double
        let pace: Double
        let multiple: Bool
    }

    private static func ease(_ time: Double) -> Double {
        return Double(WalletSendRolling.Motion.ease(time))
    }

    private static func pace(_ time: Double) -> Double {
        return pow(1 - time, 1.2) * ease(min(1, time / 0.15))
    }

    private static let crossing = 1 - pow(0.5, 1 / 2.2)

    private static func bisect(_ low: Double, _ high: Double, rising: Bool) -> Double {
        var low = low
        var high = high
        for _ in 0 ..< 60 {
            let mid = (low + high) / 2
            if (pace(mid) > smearThreshold) == rising {
                high = mid
            } else {
                low = mid
            }
        }
        return (low + high) / 2
    }

    private static let samples: [Sample] = {
        let steps = 60
        let epsilon = 0.0005
        var peak = 0.0
        var peakTime = 0.0
        for index in 0 ... 1000 {
            let time = Double(index) / 1000
            if pace(time) > peak {
                peak = pace(time)
                peakTime = time
            }
        }
        var critical: [Double] = [crossing]
        if peak > smearThreshold {
            critical.append(bisect(0, peakTime, rising: true))
            critical.append(bisect(peakTime, 1, rising: false))
        }
        func sample(_ time: Double, past: Bool? = nil, multiple: Bool? = nil) -> Sample {
            let phase = ease(time)
            let isPast = past ?? (time >= crossing)
            let value = pace(time)
            return Sample(time: time, loop: isPast ? phase * 2 - 2 : phase * 2, pace: value, multiple: multiple ?? (8 * value > 1))
        }
        var result = (0 ... steps).map { sample(Double($0) / Double(steps)) }
        for time in critical {
            let before = time - 1e-6
            let after = time + 1e-6
            result.append(sample(time, past: before >= crossing, multiple: 8 * pace(before) > 1))
            result.append(sample(min(1, time + epsilon), past: after >= crossing, multiple: 8 * pace(after) > 1))
        }
        return result.sorted { $0.time < $1.time }
    }()

    private static func copies(direction: Double) -> Value {
        return .list(weights.indices.map { copy -> Value in
            let offset = Double(copy) / 4 - 0.5
            let total = weights.reduce(0, +)
            let rest: Double = copy == 2 ? 1 : 0
            return .record([
                "y": .list(samples.map { .double(direction * (travel * $0.loop + ($0.multiple ? offset * 8 * $0.pace : 0))) }),
                "opacity": .list(samples.map { .double($0.multiple ? weights[copy] / total : rest) }),
                "rest": .double(rest),
                "flatOpacity": .list(samples.map { _ in .double(rest) }),
            ])
        })
    }

    static var state: [String: Value] {
        return [
            "rateTimes": .list(samples.map { .double($0.time) }),
            "rateLeft": copies(direction: -1),
            "rateRight": copies(direction: 1),
            "rateStretch": .list(samples.map { .double(1 + 0.55 * $0.pace) }),
            "rateFlat": .list(samples.map { _ in .double(0) }),
            "rateOne": .list(samples.map { _ in .double(1) }),
        ]
    }
}

enum WalletSendRecipientSpringTrack {
    static let duration: Double = 2.1

    private static let samples: [(time: Double, k: Double)] = (0 ... 127).map { index in
        let time = duration * pow(Double(index) / 127, 1.8)
        return (time, Double(walletRecipientOpeningK(time)))
    }

    static var state: [String: Value] {
        return [
            "recipientTimes": .list(samples.map { .double($0.time / duration) }),
            "recipientY": .list(samples.map { .double(26 * $0.k) }),
            "recipientScale": .list(samples.map { .double(1 - 0.07 * $0.k) }),
            "recipientFlat": .list(samples.map { _ in .double(0) }),
            "recipientOne": .list(samples.map { _ in .double(1) }),
        ]
    }
}

final class WalletSendImages: LoomImageSource {
    private struct PillKey: Hashable {
        let theme: String
        let scale: CGFloat
    }

    private struct PillParts {
        let left: CGImage
        let mid: CGImage
        let right: CGImage
    }

    private var pillParts: [PillKey: PillParts] = [:]

    func handles(_ name: String) -> Bool {
        return name == "walletSend:stakingClock" || name == "walletSend:stakingEarn" || name.hasPrefix("walletSend:bubble:") || name.hasPrefix("walletSend:pill:") || name.hasPrefix("walletSend:swap:") || name == "walletSend:gram" || name == "walletSend:ton" || name == "walletSend:info"
    }

    func appliesTransforms(_ name: String) -> Bool {
        return name.hasPrefix("walletSend:pill:mid:")
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        let scale = max(1, scale)
        if name == "walletSend:stakingClock" || name == "walletSend:stakingEarn" {
            let glyph = name == "walletSend:stakingClock" ? NSImage(named: "Icon_SecretTimer") : walletStakingEarningsGlyph()
            update(glyph?.precomposed(.white, scale: scale), true)
            return nil
        }
        if name == "walletSend:gram" {
            update(NSImage(named: "Wallet_TopGram")?.precomposed(nil, scale: scale, zoom: 16.0 / 22.0), false)
            return nil
        }
        if name == "walletSend:ton" {
            update(NSImage(named: "Wallet_Ton")?.precomposed(scale: scale), false)
            return nil
        }
        if name == "walletSend:info" {
            update(walletAddressInfoIcon() ?? theme.icons.chat_gigagroup_info.highlight(color: walletClassicAccent), false)
            return nil
        }
        if name.hasPrefix("walletSend:swap:") {
            update(swapHalf(name, scale: scale), false)
            return nil
        }
        if name.hasPrefix("walletSend:pill:") {
            update(pillPart(name, scale: scale), false)
            return nil
        }
        guard size.width > 0, size.height > 0 else {
            update(nil, false)
            return nil
        }
        let parameters = WalletSendCommentBackgroundView.Parameters(
            size: size,
            scale: scale,
            incoming: false,
            hasTail: true,
            backgroundColor: theme.colors.background,
            textColor: theme.colors.text,
            isDark: theme.colors.isDark
        )
        update(WalletSendCommentBackgroundView.makeImage(parameters: parameters), false)
        return nil
    }

    private func swapHalf(_ name: String, scale: CGFloat) -> CGImage? {
        guard let image = NSImage(named: "Wallet_Swap")?.precomposed(theme.colors.grayText, scale: scale) else {
            return nil
        }
        let half = image.width / 2
        let isLeft = name.hasPrefix("walletSend:swap:left:")
        return image.cropping(to: CGRect(x: isLeft ? 0 : half, y: 0, width: isLeft ? half : image.width - half, height: image.height))
    }

    private func pillPart(_ name: String, scale: CGFloat) -> CGImage? {
        let key = PillKey(theme: String(name.split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false).last ?? ""), scale: scale)
        let parts: PillParts
        if let cached = pillParts[key] {
            parts = cached
        } else {
            guard let made = makePillParts(scale: scale) else {
                return nil
            }
            if pillParts.count > 4 {
                pillParts.removeAll()
            }
            pillParts[key] = made
            parts = made
        }
        if name.hasPrefix("walletSend:pill:left:") {
            return parts.left
        }
        if name.hasPrefix("walletSend:pill:right:") {
            return parts.right
        }
        return parts.mid
    }

    private func makePillParts(scale: CGFloat) -> PillParts? {
        let layout = WalletSendCommentBackgroundView.imageLayout(size: NSMakeSize(walletSendRatePillHeight * 4, walletSendRatePillHeight), hasTail: false)
        let parameters = WalletSendCommentBackgroundView.Parameters(
            size: layout.size,
            scale: scale,
            incoming: false,
            hasTail: false,
            backgroundColor: theme.colors.background,
            textColor: theme.colors.text,
            isDark: theme.colors.isDark
        )
        guard let image = WalletSendCommentBackgroundView.makeImage(parameters: parameters) else {
            return nil
        }
        let cap = Int((layout.contentsCenter.minX * layout.size.width * scale).rounded())
        let center = Int(scale.rounded())
        guard cap > 0, image.width > cap + center,
              let left = image.cropping(to: CGRect(x: 0, y: 0, width: cap, height: image.height)),
              let mid = image.cropping(to: CGRect(x: cap, y: 0, width: center, height: image.height)),
              let right = image.cropping(to: CGRect(x: cap + center, y: 0, width: image.width - cap - center, height: image.height)) else {
            return nil
        }
        return PillParts(left: left, mid: mid, right: right)
    }
}

@available(macOS 10.15, *)
private final class WalletSendSession {
    let context: any AccountContextProtocol
    let environment: WalletUIEnvironment
    let walletContext: WalletContext
    let transferAnimation: WalletSendTransferAnimation?
    let transferAnimationWillStart: ((String) -> Void)?
    let completed: (() -> Void)?
    let staking: WalletStakingSession?
    private var stakingOperationRunning = false

    private let actionsDisposable = DisposableSet()
    private let signingAccessDisposable = MetaDisposable()
    private let linkedPeerDisposable = MetaDisposable()
    private let feeEstimateDisposable = MetaDisposable()
    private let sendDisposable = MetaDisposable()
    private let transferFlightDisposable = MetaDisposable()
    private let appearanceDisposable = MetaDisposable()
    private let restoreAuthorization: WalletFlowAuthorization

    let statePromise: ValuePromise<WalletSendState>
    let stateValue: Atomic<WalletSendState>
    private let themeVersionPromise = ValuePromise<Int>(0, ignoreRepeated: true)
    private var themeVersion = 0
    private var lockedPeerPublicKey: (address: String, publicKey: Data)?
    private var lastValidInputText: String
    private var lastSubmittedCall: LoomCall?

    weak var modal: LoomModalController?
    weak var screen: LoomScreenController?
    let avatars: any FeaturePeerAvatarSource
    lazy var visuals = WalletSendVisuals(environment: environment, avatars: avatars, state: { [stateValue] in stateValue.with { $0 } })

    init(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, initialAddress: String?, initialRecipientPublicKey: Data?, peer: Peer?, initialAmount: Int64?, initialComment: String?, transferAnimation: WalletSendTransferAnimation?, transferAnimationWillStart: ((String) -> Void)?, completed: (() -> Void)?, staking: WalletStakingSession?) {
        self.context = context
        self.environment = environment
        self.walletContext = walletContext
        let avatars = FeaturePeerAvatars.make(account: context.account, fallback: WalletSendImages(), placeholderFont: { _ in .avatar(14) })
        avatars.loadsPlaceholdersSynchronously = true
        self.avatars = avatars
        self.transferAnimation = transferAnimation
        self.transferAnimationWillStart = transferAnimationWillStart
        self.completed = completed
        self.staking = staking
        self.restoreAuthorization = WalletFlowAuthorization(walletContext: walletContext, reason: walletRestoreFlowReason)

        var initialState = WalletSendState()
        initialState.selectedPeer = peer.map(EnginePeer.init)
        if let initialAmount, initialAmount > 0 {
            initialState.amount = initialAmount
            initialState.amountSource = .transferLink
        }
        if let initialAddress, !initialAddress.isEmpty {
            let parsed = walletParseRecipient(initialAddress)
            if let amount = parsed.amount {
                initialState.amount = amount
                initialState.amountSource = .transferLink
            }
            initialState.comment = parsed.comment ?? initialComment
            if let address = walletSendRecipientAddress(parsed.address) {
                initialState.resolved = WalletContext.ResolvedTransferRecipient(address: address, displayName: peer.map { environment.peerTitle($0, compact: true) })
                if let initialRecipientPublicKey, !initialRecipientPublicKey.isEmpty {
                    initialState.recipientPublicKey = initialRecipientPublicKey
                    self.lockedPeerPublicKey = (address, initialRecipientPublicKey)
                }
            }
        }
        initialState.isResolving = peer != nil && initialState.resolved == nil
        self.lastValidInputText = WalletSendLoomLibrary.formattedInputText(initialState)
        self.statePromise = ValuePromise(initialState, ignoreRepeated: true)
        self.stateValue = Atomic(value: initialState)

        actionsDisposable.add(staking?.source.refreshBalance() ?? walletContext.refreshBalance())
        if staking == nil {
            actionsDisposable.add(walletContext.beginGaslessInfoUpdates())
        }
        actionsDisposable.add(signingAccessDisposable)
        actionsDisposable.add(linkedPeerDisposable)
        actionsDisposable.add(feeEstimateDisposable)
        actionsDisposable.add(sendDisposable)
        actionsDisposable.add(transferFlightDisposable)
        actionsDisposable.add(appearanceDisposable)

        if staking == nil {
            observeLinkedPeer()
            observeFeeRequest()
        }
        observeWalletState()
        observeAppearance()
        resolvePeerIfNeeded(peer: peer, initialState: initialState)
    }

    deinit {
        restoreAuthorization.end()
        actionsDisposable.dispose()
    }

    var window: Window {
        return walletUIWindow(context, screen ?? modal)
    }

    var analyticsContext: AnalyticsContext {
        return screen?.analyticsContext ?? modal?.analyticsContext ?? Analytics.shared.unresolvedContext()
    }

    func updateState(_ f: (WalletSendState) -> WalletSendState) {
        statePromise.set(stateValue.modify(f))
    }

    func subscribe(_ update: @escaping (Value) -> Void) -> () -> Void {
        let disposable = combineLatest(queue: .mainQueue(), statePromise.get(), themeVersionPromise.get()).start(next: { [weak self] state, _ in
            guard let self else { return }
            update(self.visuals.record(state))
        })
        return { disposable.dispose() }
    }

    private func observeAppearance() {
        appearanceDisposable.set((appearanceSignal |> deliverOnMainQueue).start(next: { [weak self] _ in
            guard let self else { return }
            self.themeVersion += 1
            self.themeVersionPromise.set(self.themeVersion)
        }))
    }

    private func presentChild(_ analyticsContext: AnalyticsContext, _ makeController: () -> ModalViewController?, _ targetWindow: Window, _ morphSource: (() -> NSView?)?) {
        let presentation = analyticsContext.beginPresentation()
        guard let controller = makeController() else {
            presentation.end()
            return
        }
        controller.analyticsContext = analyticsContext
        if let modal = controller as? LoomModalController {
            modal.screen.analyticsContext = analyticsContext
        }
        let onDeinit = controller.onDeinit
        controller.onDeinit = {
            onDeinit?()
            presentation.end()
        }
        showModal(with: controller, for: targetWindow, morphSource: morphSource)
    }

    private func applyResolvedAddress(_ address: String, displayName: String?) {
        let lockedPeerPublicKey = self.lockedPeerPublicKey
        updateState { current in
            var current = current
            current.resolved = WalletContext.ResolvedTransferRecipient(address: address, displayName: displayName)
            if let lockedPeerPublicKey, lockedPeerPublicKey.address == address {
                current.recipientPublicKey = lockedPeerPublicKey.publicKey
            }
            current.isResolving = false
            return current
        }
    }

    private func observeLinkedPeer() {
        let context = self.context
        let walletContext = self.walletContext
        actionsDisposable.add((statePromise.get()
        |> map { state -> String? in
            guard !state.isPeerMode, !state.isResolving else {
                return nil
            }
            return state.resolved?.address
        }
        |> distinctUntilChanged
        |> deliverOnMainQueue).start(next: { [weak self] address in
            guard let self else { return }
            guard let address else {
                self.linkedPeerDisposable.set(nil)
                return
            }
            self.linkedPeerDisposable.set((walletAddressOwner(context: context, address: address)
            |> deliverOnMainQueue).start(next: { [weak self] owner in
                guard let self, let linkedPeer = owner?.peer else {
                    return
                }
                walletContext.rememberPresentedWalletPeer(linkedPeer, address: address)
                self.updateState { current in
                    var current = current
                    current.linkedPeer = WalletSendLinkedPeer(address: address, peer: linkedPeer)
                    return current
                }
            }))
        }))
    }

    private func startFeeEstimate(_ request: WalletSendFeeRequest) {
        updateState { current in
            var current = current
            current.isEstimatingFee = true
            if current.feeEstimate?.request == request {
                current.feeEstimate = nil
            }
            return current
        }
        let walletContext = self.walletContext
        let estimate: Signal<WalletSendFeeEstimate, NoError> = walletContext.state
        |> filter { $0.activeOperation == nil }
        |> take(1)
        |> castError(WalletContext.WalletError.self)
        |> mapToSignal { _ in
            walletContext.estimateTransferFee(address: request.address, comment: request.comment)
        }
        |> map { estimate -> WalletSendFeeEstimate in
            return WalletSendFeeEstimate(request: request, fee: estimate.fee)
        }
        |> `catch` { error in
            Signal<WalletSendFeeEstimate, NoError>.single(WalletSendFeeEstimate(request: request, fee: nil, error: error))
        }
        feeEstimateDisposable.set((Signal<WalletSendFeeEstimate, NoError>.complete()
        |> delay(0.4, queue: .mainQueue())
        |> then(estimate)
        |> deliverOnMainQueue).start(next: { [weak self] estimate in
            self?.updateState { current in
                var current = current
                current.feeEstimate = estimate
                current.isEstimatingFee = false
                return current
            }
        }))
    }

    private func observeFeeRequest() {
        actionsDisposable.add((statePromise.get()
        |> map { walletSendFeeRequest($0) }
        |> distinctUntilChanged
        |> deliverOnMainQueue).start(next: { [weak self] request in
            guard let self else { return }
            guard let request else {
                self.feeEstimateDisposable.set(nil)
                self.updateState { current in
                    var current = current
                    current.isEstimatingFee = false
                    return current
                }
                return
            }
            guard self.stateValue.with({ $0.feeEstimate?.request }) != request else {
                return
            }
            self.startFeeEstimate(request)
        }))
    }

    private func observeWalletState() {
        let context = self.context
        let walletContext = self.walletContext
        let source = staking?.source.walletState ?? walletContext.state
        actionsDisposable.add((source
        |> deliverOnMainQueue).start(next: { [weak self] walletState in
            guard let self else { return }
            if self.staking == nil, case .idle = walletState.gaslessInfo {
                walletContext.ensureGaslessInfo()
            }
            let gaslessMinAmount = WalletConfiguration.with(appConfiguration: context.appConfiguration).transferGaslessMinAmount
            if case let .wallet(previousInfo) = self.stateValue.with({ $0.walletPhase }) {
                switch walletState.phase {
                case let .wallet(info) where previousInfo.address == info.address && previousInfo.publicKey == info.publicKey:
                    break
                default:
                    self.abandonRestoration()
                }
            }
            var modeResetToGram = false
            self.updateState { current in
                var current = current
                current.walletPhase = walletState.phase
                current.walletAddress = walletState.walletAddress
                current.balance = walletState.balance.currentValue
                if case .stale = walletState.gaslessInfo {
                    current.gaslessInfo = nil
                } else {
                    current.gaslessInfo = walletState.gaslessInfo.currentValue
                }
                current.gaslessMinAmount = gaslessMinAmount
                let ownPreparation = current.isEstimatingFee && walletState.activeOperation == .preparingTransfer
                let hasWallet: Bool
                if case .wallet = walletState.phase {
                    hasWallet = true
                } else {
                    hasWallet = false
                }
                switch walletState.balance {
                case .loading:
                    current.isLoading = !hasWallet || walletState.balance.currentValue == nil || (walletState.activeOperation != nil && !ownPreparation)
                default:
                    current.isLoading = !hasWallet || (walletState.activeOperation != nil && !ownPreparation)
                }
                current.currency = walletState.fiat.selectedCurrency
                if let rate = walletState.fiat.selectedRate, rate.unitsPerGram.isFinite, rate.unitsPerGram > 0 {
                    current.rate = rate.unitsPerGram
                } else {
                    current.rate = nil
                    if current.mode == .fiat {
                        current.mode = .gram
                        current.revision += 1
                        modeResetToGram = true
                    }
                }
                return current
            }
            if modeResetToGram {
                self.lastValidInputText = WalletSendLoomLibrary.formattedInputText(self.stateValue.with { $0 })
            }
        }))
    }

    private func resolvePeerIfNeeded(peer: Peer?, initialState: WalletSendState) {
        guard let peer else { return }
        if let resolved = initialState.resolved, lockedPeerPublicKey != nil {
            walletContext.rememberPresentedWalletPeer(EnginePeer(peer), address: resolved.address)
        }
        if initialState.resolved != nil, lockedPeerPublicKey == nil {
            actionsDisposable.add((walletPeerSendAddress(context: context, environment: environment, walletContext: walletContext, peerId: peer.id)
            |> take(1)
            |> deliverOnMainQueue).start(next: { [weak self] target in
                guard let self else { return }
                if let target {
                    self.walletContext.rememberPresentedWalletPeer(EnginePeer(peer), address: target.address)
                }
                self.updateState { current in
                    var current = current
                    guard current.isPeerMode, let resolved = current.resolved else {
                        return current
                    }
                    if let target {
                        if let publicKey = walletSendPeerPublicKey(address: resolved.address, peerAddress: target.address, publicKey: target.publicKey) {
                            current.recipientPublicKey = publicKey
                        }
                    } else {
                        current.resolved = nil
                    }
                    return current
                }
            }))
        }
        if initialState.resolved == nil {
            actionsDisposable.add((walletPeerSendAddress(context: context, environment: environment, walletContext: walletContext, peerId: peer.id)
            |> take(1)
            |> deliverOnMainQueue).start(next: { [weak self] target in
                guard let self else { return }
                if let target, let address = walletSendRecipientAddress(target.address) {
                    self.walletContext.rememberPresentedWalletPeer(EnginePeer(peer), address: address)
                    if let publicKey = target.publicKey, !publicKey.isEmpty {
                        self.lockedPeerPublicKey = (address, publicKey)
                    }
                    self.applyResolvedAddress(address, displayName: self.environment.peerTitle(peer, compact: true))
                } else {
                    self.updateState { current in
                        var current = current
                        current.isResolving = false
                        return current
                    }
                }
            }))
        }
    }

    private func clampedTransferAmount(_ amount: Int64) -> (amount: Int64, clamped: Bool) {
        let minimum = WalletConfiguration.with(appConfiguration: context.appConfiguration).transferMinAmount
        if amount > 0, amount < minimum {
            return (minimum, true)
        }
        return (amount, false)
    }

    func updateAmount(text: String, call: LoomCall) {
        guard !stakingOperationRunning else { return }
        let state = stateValue.with { $0 }
        let separator = Locale.current.decimalSeparator ?? "."
        let normalized = text.replacingOccurrences(of: ",", with: separator).replacingOccurrences(of: ".", with: separator)
        let maxFractional = state.mode == .gram ? 9 : 2
        let parts = normalized.components(separatedBy: separator)
        let fractionalValid = parts.count <= 2 && (parts.count < 2 || parts[1].count <= maxFractional)
        guard fractionalValid, let parsed = walletSendNanograms(text: normalized, mode: state.mode, rate: state.rate, decimalSeparator: separator) else {
            let revert = lastValidInputText
            updateState { current in
                var current = current
                current.revision += 1
                return current
            }
            call.send("clamped", [.string(revert)])
            return
        }
        let resolved = staking == nil ? clampedTransferAmount(parsed) : (amount: parsed, clamped: false)
        var clampedText: String?
        updateState { current in
            var current = current
            current.amount = resolved.amount
            current.amountSource = .manual
            if resolved.clamped {
                current.revision += 1
                clampedText = WalletSendLoomLibrary.formattedInputText(current)
            }
            return current
        }
        if let clampedText {
            lastValidInputText = clampedText
            call.send("clamped", [.string(clampedText)])
        } else {
            lastValidInputText = text
        }
    }

    func toggleMode() {
        guard !stakingOperationRunning else { return }
        var updatedText: String?
        updateState { current in
            var current = current
            guard let rate = current.rate, rate.isFinite, rate > 0 else {
                return current
            }
            if current.mode == .fiat, self.staking == nil {
                current.amount = walletMilligramTruncated(current.amount)
            }
            current.mode = current.mode == .gram ? .fiat : .gram
            current.revision += 1
            updatedText = WalletSendLoomLibrary.formattedInputText(current)
            return current
        }
        if let updatedText {
            lastValidInputText = updatedText
        }
    }

    func deposit(anchor: String?, call: LoomCall) {
        guard case let .wallet(info) = walletContext.stateValue.phase else {
            return
        }
        let view = call.origin as? LoomView
        let morphSource: (() -> NSView?)? = anchor.flatMap { id in
            id.isEmpty ? nil : { [weak view] in view?.interactionView(id: id) }
        }
        presentChild(analyticsContext, { WalletReceiveController(context: self.context, environment: self.environment, walletContext: self.walletContext, address: info.address) }, window, morphSource)
    }

    func editComment() {
        let current = stateValue.with { $0 }
        presentChild(analyticsContext, {
            makeWalletCommentInputModal(context: self.context, comment: walletTransactionComment(current.comment), isPublic: current.isCommentPublic, completion: { [weak self] comment, isPublic in
                self?.updateState { current in
                    var current = current
                    current.comment = comment
                    current.isCommentPublic = isPublic
                    return current
                }
            })
        }, window, nil)
    }

    func showRecipientInfo() {
        let state = stateValue.with { $0 }
        let recipientPeer = state.isPeerMode ? state.selectedPeer : walletSendLinkedPeer(state)
        let recipientAddress = state.resolved?.address ?? ""
        guard !walletSendRecipientIsLoading(state), !recipientAddress.isEmpty else {
            return
        }
        let canOpenPeer = walletSendCanOpenRecipientChat(state)
        let openPeer: (() -> Void)? = canOpenPeer ? recipientPeer.map { peer in
            { [weak self] in self?.openLinkedPeer(peer) }
        } : nil
        guard let controller = walletRecipientInfoController(environment: environment, window: window, peer: recipientPeer, address: recipientAddress, canOpenPeer: openPeer != nil, onResult: { result in
            if result.asString == "openPeer" {
                openPeer?()
            }
        }) else {
            return
        }
        showModal(with: controller, for: window, animationType: .scaleCenter)
    }

    func copyAddress() {
        let state = stateValue.with { $0 }
        let recipientAddress = state.resolved?.address ?? ""
        guard !walletSendRecipientIsLoading(state), !recipientAddress.isEmpty else {
            return
        }
        walletCopyAddress(recipientAddress, environment: environment, window: window)
    }

    func openPeer() {
        let state = stateValue.with { $0 }
        let recipientPeer = state.isPeerMode ? state.selectedPeer : walletSendLinkedPeer(state)
        guard let recipientPeer, walletSendCanOpenRecipientChat(state) else {
            return
        }
        openLinkedPeer(recipientPeer)
    }

    private func openLinkedPeer(_ linkedPeer: EnginePeer) {
        closeAllModals(window: window)
        environment.openChat(linkedPeer.id)
    }

    func cancelSend() {
        sendDisposable.set(nil)
        transferFlightDisposable.set(nil)
        updateState { current in
            var current = current
            current.isSending = false
            return current
        }
    }

    func confirmDiscard(confirmEvent: String, cancelEvent: String, call: LoomCall) {
        let targetWindow = window
        let loomView = call.origin as? LoomView
        let restoresFocus = (targetWindow.firstResponder as? NSView).map { responder in
            loomView.map { responder.isDescendant(of: $0) } ?? false
        } ?? false
        environment.verifyAlert_button(for: targetWindow, header: appName, information: L.wallet.sendControllerDiscardTransfer, ok: L.alert.yes, cancel: L.alert.no, successHandler: { _ in
            call.send(confirmEvent, [])
        }, cancelHandler: { [weak self] in
            guard let self, restoresFocus, self.modal?.currentPage === self.screen else {
                return
            }
            let state = self.stateValue.with { $0 }
            guard !state.isSending, !state.isResolvingSigningAccess else {
                return
            }
            call.send(cancelEvent, [])
        })
    }

    private func abandonRestoration() {
        signingAccessDisposable.set(nil)
        restoreAuthorization.end()
        updateState { current in
            var current = current
            current.isResolvingSigningAccess = false
            return current
        }
    }

    func closeWithoutConfirmation(animationType: ModalAnimationCloseBehaviour) {
        guard let screen, modal?.currentPage === screen else { return }
        modal?.closeDirectly(animationType: animationType)
    }

    private func closeAfterTransferRegistration(_ presentationId: String) {
        let finish: () -> Void = { [weak self] in
            guard let self else { return }
            self.updateState { current in
                var current = current
                current.isSending = false
                return current
            }
            self.closeWithoutConfirmation(animationType: .noMorph)
            self.completed?()
        }
        guard let transferAnimation else {
            finish()
            return
        }
        let launch: () -> Void = { [weak self] in
            guard let self, self.isFormVisible else { return }
            let walletState = self.staking?.source.stateValue() ?? self.walletContext.stateValue
            if walletState.transactions.items.contains(where: { $0.presentationId == presentationId && $0.status != .failed }) {
                #if arch(arm64)
                let source = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : self.visuals.takeTransferDiamond()
                #else
                let source: WalletSendTransferAnimationSource? = nil
                #endif
                if !transferAnimation(presentationId, source) {
                    source?.diamond.isRenderingEnabled = false
                    source?.diamond.removeFromSuperview()
                }
            }
            finish()
        }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            launch()
            return
        }
        #if arch(arm64)
        transferAnimationWillStart?(presentationId)
        #endif
        let switchedFromFiat = stateValue.with { $0.mode == .fiat }
        if switchedFromFiat {
            updateState { current in
                var current = current
                current.mode = .gram
                current.revision += 1
                return current
            }
        }
        transferFlightDisposable.set((Signal<Void, NoError>.single(())
        |> delay(switchedFromFiat ? walletSendTransferFiatSwitchDelay : 0, queue: .mainQueue())
        |> mapToSignal { [weak self] _ -> Signal<Void, NoError> in
            guard let self, self.isFormVisible else { return .complete() }
            guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return .single(()) }
            #if arch(arm64)
            self.visuals.spinForTransfer()
            #endif
            return Signal<Void, NoError>.single(()) |> delay(walletSendTransferSpinLead, queue: .mainQueue())
        }).start(next: { _ in launch() }))
    }

    private var isFormVisible: Bool {
        guard let screen, modal?.currentPage === screen, screen.isLoaded() else { return false }
        return screen.view.window != nil
    }

    private func sendDirectly(_ resolved: WalletContext.ResolvedTransferRecipient) {
        let analyticsContext = self.analyticsContext
        let presentation = analyticsContext.beginPresentation()
        defer { withExtendedLifetime(presentation) {} }
        let targetWindow = window
        let state = stateValue.with { $0 }
        let comment = walletTransactionComment(state.comment)
        let finish: (WalletContext.WalletError?) -> Void = { [weak self] error in
            guard let self else { return }
            self.updateState { current in
                var current = current
                current.isSending = false
                return current
            }
            guard let error else {
                return
            }
            presentWalletSendError(environment: self.environment, error, window: targetWindow)
        }
        guard let recipientPeerId = state.selectedPeer?.id, case let .wallet(info) = walletContext.stateValue.phase, let feeRequest = walletSendFeeRequest(state) else {
            finish(.unavailable)
            return
        }
        if case .failed = walletSendFeeReadiness(state, request: feeRequest) {
            startFeeEstimate(feeRequest)
        }
        updateState { current in
            var current = current
            current.isSending = true
            return current
        }
        let walletContext = self.walletContext
        let environment = self.environment
        sendDisposable.set(analyticsContext.preservingPresentation(statePromise.get()
        |> map { walletSendFeeReadiness($0, request: feeRequest) }
        |> filter { $0 != .estimating }
        |> take(1)
        |> castError(WalletContext.WalletError.self)
        |> mapToSignal { readiness -> Signal<WalletPeerTransferRequest, WalletContext.WalletError> in
            switch readiness {
            case let .ready(fee):
                return .single(WalletPeerTransferRequest(
                    walletAddress: info.address,
                    walletPublicKey: info.publicKey,
                    address: resolved.address,
                    amount: state.amount,
                    sendAll: walletShouldSendAll(state),
                    estimatedFee: fee,
                    comment: comment,
                    commentEncrypted: comment != nil && !state.isCommentPublic,
                    recipientPublicKey: state.recipientPublicKey
                ))
            case let .failed(error):
                return .fail(error)
            case .estimating, .changed:
                return .fail(.authorizationCancelled)
            }
        }
        |> mapToSignal { request -> Signal<(WalletPeerTransferRequest, WalletContext.PendingTransferRegistration, PasscodeSession), WalletContext.WalletError> in
            return walletContext.state
            |> filter { $0.activeOperation == nil }
            |> take(1)
            |> castError(WalletContext.WalletError.self)
            |> mapToSignal { _ in
                walletContext.beginWalletFlow(reason: "Send Grams")
            }
            |> mapToSignal { session -> Signal<(WalletPeerTransferRequest, WalletContext.PendingTransferRegistration, PasscodeSession), WalletContext.WalletError> in
                return walletContext.registerPendingTransfer(walletAddress: request.walletAddress, walletPublicKey: request.walletPublicKey, peerId: recipientPeerId, address: request.address, amount: request.amount, sendAll: request.sendAll, estimatedFee: request.estimatedFee, comment: request.comment, commentEncrypted: request.commentEncrypted, session: session)
                |> map { (request, $0, session) }
                |> `catch` { error -> Signal<(WalletPeerTransferRequest, WalletContext.PendingTransferRegistration, PasscodeSession), WalletContext.WalletError> in
                    session.invalidate()
                    return .fail(error)
                }
            }
        }
        |> deliverOnMainQueue).start(next: { [weak self] request, registration, session in
            guard let self else { return }
            let recipientName = walletContext.walletPeerDisplayName(forAddress: resolved.address, environment: environment) ?? resolved.displayName
            submitWalletPeerTransferDetached(environment: environment, walletContext: walletContext, request: request, registration: registration, session: session, window: targetWindow, recipientName: recipientName, recipientPeerId: recipientPeerId, analyticsContext: analyticsContext.restricting(peerId: recipientPeerId))
            self.closeAfterTransferRegistration("pending:\(registration.id)")
        }, error: { error in
            finish(error)
        }))
    }

    func setStakingAmount(_ amount: Int64) {
        guard !stakingOperationRunning, amount > 0 else { return }
        updateState { current in
            var current = current
            current.mode = .gram
            current.amount = amount
            current.revision += 1
            return current
        }
        lastValidInputText = WalletSendLoomLibrary.formattedInputText(stateValue.with { $0 })
    }

    func submitStaking(unstake: Bool, amount: Int64, all: Bool, event: String, call: LoomCall) {
        guard let staking, !stakingOperationRunning, amount > 0 else { return }
        stakingOperationRunning = true
        let failure: (WalletContext.StakingOperationError) -> Void = { [weak self] error in
            guard let self else { return }
            self.stakingOperationRunning = false
            if case .staking = error { staking.source.refresh() }
            let (code, required) = WalletStakingSession.operationError(error)
            call.send(event, [.string(code), required])
        }
        let submit = { [weak self] in
            guard let self else { return }
            self.sendDisposable.set(staking.source.submit(unstake, amount, all).start(next: { [weak self] id in
                self?.closeAfterTransferRegistration(id)
            }, error: failure))
        }
        staking.source.authorize(window, { failure(.wallet(.authorizationCancelled)) }, submit)
    }

    func submit(call: LoomCall?) {
        if let call {
            lastSubmittedCall = call
        }
        let analyticsContext = self.analyticsContext
        let presentation = analyticsContext.beginPresentation()
        defer { withExtendedLifetime(presentation) {} }
        let state = stateValue.with { $0 }
        guard !state.isResolvingSigningAccess else {
            return
        }
        let resolvedAmount = clampedTransferAmount(state.amount)
        if resolvedAmount.clamped {
            var clampedText = ""
            updateState { current in
                var current = current
                current.amount = resolvedAmount.amount
                current.revision += 1
                clampedText = WalletSendLoomLibrary.formattedInputText(current)
                return current
            }
            lastValidInputText = clampedText
            (call ?? lastSubmittedCall)?.send("clamped", [.string(clampedText)])
            return
        }
        guard walletCanSend(state) else {
            return
        }
        guard let resolved = state.resolved else {
            return
        }
        visuals.opening.finish(animated: true)
        let targetWindow = window
        let openPreview: () -> Void = { [weak self] in
            guard let self else { return }
            let presentation = analyticsContext.beginPresentation()
            defer { withExtendedLifetime(presentation) {} }
            let current = self.stateValue.with { $0 }
            guard !current.isPeerMode else {
                self.sendDirectly(resolved)
                return
            }
            self.closeWithoutConfirmation(animationType: .common)
            self.presentChild(analyticsContext, { WalletTransactionController(context: self.context, environment: self.environment, walletContext: self.walletContext, subject: .preview(address: resolved.address, amount: current.amount, sendAll: walletShouldSendAll(current), comment: current.comment, initialFee: walletSendInitialFee(current)), transferAnimation: self.transferAnimation) }, targetWindow, nil)
        }
        let setResolvingSigningAccess: (Bool) -> Void = { [weak self] value in
            self?.updateState { current in
                var current = current
                current.isResolvingSigningAccess = value
                return current
            }
        }
        switch walletContext.stateValue.phase {
        case let .wallet(info) where info.canSign:
            abandonRestoration()
            openPreview()
        case let .wallet(info) where info.canExportPhrase:
            setResolvingSigningAccess(true)
            let restorationPresentation = analyticsContext.beginPresentation()
            let restoration = walletRestoreSigningAccess(context: context, environment: environment, window: targetWindow, walletContext: walletContext, authorization: restoreAuthorization, retry: { [weak self] in
                let delivery = analyticsContext.beginPresentation()
                withExtendedLifetime(delivery) {
                    self?.updateState { walletSendStateForRestoreRetry($0) }
                    self?.submit(call: nil)
                }
            }, next: {
                let delivery = analyticsContext.beginPresentation()
                withExtendedLifetime(delivery) {
                    setResolvingSigningAccess(false)
                    openPreview()
                }
            }, failed: {
                let delivery = analyticsContext.beginPresentation()
                withExtendedLifetime(delivery) { setResolvingSigningAccess(false) }
            })
            signingAccessDisposable.set(ActionDisposable {
                restoration.dispose()
                restorationPresentation.end()
            })
        case .wallet:
            presentChild(analyticsContext, { WalletImportController(context: self.context, environment: self.environment, walletContext: self.walletContext, mode: .enterRecoveryPhrase, onImported: {
                openPreview()
            }) }, targetWindow, nil)
        default:
            environment.showModalText(for: targetWindow, text: L.wallet.sendControllerStillSyncing)
        }
    }
}

@available(macOS 10.15, *)
enum WalletSendLoomLibrary {
    static func make(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, initialAddress: String?, initialRecipientPublicKey: Data?, peer: Peer?, initialAmount: Int64?, initialComment: String?, transferAnimation: WalletSendTransferAnimation?, transferAnimationWillStart: ((String) -> Void)?, completed: (() -> Void)?, staking: WalletStakingSession? = nil) -> (libraries: LoomLibraries, images: LoomImageSource, state: [String: Value], media: LoomNativeControlFactory, bind: (LoomScreenController, LoomModalController) -> Void) {
        let libraries = LoomLibraries([LoomTelegramLibraries.walletSend, LoomTelegramLibraries.walletStaking, LoomTelegramLibraries.wallet])
        let session = WalletSendSession(context: context, environment: environment, walletContext: walletContext, initialAddress: initialAddress, initialRecipientPublicKey: initialRecipientPublicKey, peer: peer, initialAmount: initialAmount, initialComment: initialComment, transferAnimation: transferAnimation, transferAnimationWillStart: transferAnimationWillStart, completed: completed, staking: staking)

        implementPure(libraries)
        if let staking {
            staking.implement(libraries)
            libraries.implementAction("walletStaking.setAll") { args, _ in
                guard let amount = args.first?.asInt else { return }
                session.setStakingAmount(Int64(amount))
            }
            libraries.implementAction("walletStaking.submit") { args, call in
                guard args.count == 4, let amount = args[1].asInt else { return }
                session.submitStaking(unstake: args[0].isTruthy, amount: Int64(amount), all: args[2].isTruthy, event: args[3].text, call: call)
            }
            libraries.implementAction("walletStaking.help") { _, _ in
                staking.showSheet(context: context, mode: "info")
            }
            libraries.implementAction("wallet.alert") { args, _ in
                guard args.count == 3 else { return }
                environment.alert(for: session.window, header: args[0].text, info: args[1].text, ok: args[2].text)
            }
        }
        libraries.implementSource("walletSend.state") { _, _, update in
            session.subscribe(update)
        }
        libraries.implementAction("walletSend.updateAmount") { args, call in
            session.updateAmount(text: args.first?.text ?? "", call: call)
        }
        libraries.implementAction("walletSend.toggleMode") { _, _ in
            session.toggleMode()
        }
        libraries.implementAction("walletSend.submit") { _, call in
            session.submit(call: call)
        }
        libraries.implementAction("walletSend.deposit") { args, call in
            session.deposit(anchor: args.first?.asString, call: call)
        }
        libraries.implementAction("walletSend.editComment") { _, _ in
            session.editComment()
        }
        libraries.implementAction("walletSend.showRecipientInfo") { _, _ in
            session.showRecipientInfo()
        }
        libraries.implementAction("walletSend.copyAddress") { _, _ in
            session.copyAddress()
        }
        libraries.implementAction("walletSend.openPeer") { _, _ in
            session.openPeer()
        }
        libraries.implementAction("walletSend.cancelSend") { _, _ in
            session.cancelSend()
        }
        libraries.implementAction("walletSend.confirmDiscard") { args, call in
            guard args.count >= 2 else { return }
            session.confirmDiscard(confirmEvent: args[0].text, cancelEvent: args[1].text, call: call)
        }

        libraries.implementAction("walletSend.close") { _, _ in
            session.closeWithoutConfirmation(animationType: .common)
        }
        libraries.implementAction("walletSend.focusAmount") { _, _ in
            session.visuals.focusAmount()
        }
        libraries.implementAction("walletSend.shakeAmount") { _, _ in
            session.visuals.shakeAmount()
        }
        libraries.implementAction("walletSend.presentForm") { _, _ in
            session.visuals.present()
        }
        libraries.implementAction("walletSend.dismissForm") { _, _ in
            session.visuals.dismiss()
        }

        let initialState = session.stateValue.with { $0 }
        var state: [String: Value] = [
            "amountText": .string(formattedInputText(initialState)),
            "appliedRevision": .int(initialState.revision),
            "button": .record([
                "title": .string(buttonTitle(initialState)),
                "enabled": .bool(walletCanSend(initialState)),
            ]),
        ]
        state.merge(WalletSendRateArrowTrack.state) { current, _ in current }
        state.merge(WalletSendRecipientSpringTrack.state) { current, _ in current }
        state["recipientSince"] = .double(session.visuals.presenter.initialSince)
        let media: LoomNativeControlFactory = { element, changed in
            session.visuals.makeControl(element, changed: changed)
        }
        let bind: (LoomScreenController, LoomModalController) -> Void = { [weak session] screen, modal in
            guard let session else { return }
            session.modal = modal
            session.screen = screen
            session.visuals.bind(screen)
        }

        return (libraries, session.avatars, state, media, bind)
    }

    static func makeComment() -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.walletSend])
        implementPure(libraries)
        return libraries
    }

    static func implementPure(_ libraries: LoomLibraries) {
        libraries.implement("walletSend.filterComment") { args in
            .string(walletCommentInputFilter(args.first?.text ?? ""))
        }
    }

    static func formattedInputText(_ state: WalletSendState) -> String {
        walletSendInputText(amount: state.amount, mode: state.mode, rate: state.rate, fiatFractionDigits: walletFiatFractionDigits(state.currency))
    }

    static func buttonTitle(_ state: WalletSendState) -> String {
        guard state.isPeerMode else {
            return L.wallet.sendControllerContinue
        }
        if state.isSending {
            return L.wallet.sendControllerSending
        }
        let amountTitle = state.amount > 0 ? formatGramsText(state.amount, maxDecimalPositions: state.mode == .fiat ? 2 : 9) : L.wallet.sendControllerGrams
        return L.wallet.sendControllerSendPrefix + amountTitle
    }

    static func fiatButtonAmount(_ state: WalletSendState, inputText: String) -> String? {
        guard state.mode == .fiat, let rate = state.rate, rate.isFinite, rate > 0 else {
            return nil
        }
        return walletAmountGrouped(inputText)
    }

    static func buttonSubtitle(_ state: WalletSendState) -> String {
        guard state.isPeerMode, !state.isSending, state.amount > 0, state.mode == .fiat,
              let amount = fiatButtonAmount(state, inputText: formattedInputText(state)) else {
            return ""
        }
        return "~" + amount + " " + state.currency.code
    }

    static func themeKey() -> String {
        "\(theme.colors.isDark ? "d" : "l")-\(theme.colors.background.hexString)-\(theme.colors.text.hexString)"
    }

    static func recipientPresentation(_ state: WalletSendState) -> WalletSendRecipientPresentation? {
        let peer = state.isPeerMode ? state.selectedPeer : walletSendLinkedPeer(state)
        let address = state.resolved?.address ?? ""
        guard peer != nil || !address.isEmpty else { return nil }
        return WalletSendRecipientPresentation(address: address, peer: peer, isLoading: walletSendRecipientIsLoading(state),
                                               canOpenPeer: peer != nil && walletSendCanOpenRecipientChat(state))
    }

    static func ratePill(_ state: WalletSendState) -> WalletSendRatePill? {
        guard state.amount > 0, let rate = state.rate else { return nil }
        switch state.mode {
        case .gram:
            return WalletSendRatePill(text: "~" + formatTonFiatValue(state.amount, rate: rate, currencySymbol: "") + " " + state.currency.code, mode: .gram)
        case .fiat:
            return WalletSendRatePill(text: formatTonAmountText(state.amount, maxDecimalPositions: 2), mode: .fiat)
        }
    }

    static func record(_ state: WalletSendState, presentationRevision: Int, buttonRevision: Int, ratePill: Value, recipient: Value, recipientHeight: Value) -> Value {
        let inputText = formattedInputText(state)
        let request = walletSendFeeRequest(state)
        let estimate = state.feeEstimate.map { estimate in
            Value.record([
                "matchesRequest": .bool(estimate.request == request),
                "amount": estimate.fee.map { .string(formatTonAmountText($0, maxDecimalPositions: 5)) } ?? .null,
            ])
        }
        let gaslessEligible = state.gaslessInfo.map {
            WalletContext.isGaslessEligible(amount: state.amount, gaslessInfo: $0, minimumAmount: state.gaslessMinAmount)
        }
        let hasWallet: Bool
        if case .wallet = state.walletPhase {
            hasWallet = true
        } else {
            hasWallet = false
        }

        return .record([
            "ready": .bool(true),
            "themeKey": .string(themeKey()),
            "isPeerMode": .bool(state.isPeerMode),
            "hasSelectedPeer": .bool(state.selectedPeer != nil),
            "hasRecipient": .bool(state.resolved != nil),
            "isResolving": .bool(state.isResolving),
            "presentationRevision": .int(presentationRevision),
            "buttonRevision": .int(buttonRevision),
            "ratePill": ratePill,
            "recipientHeight": recipientHeight,
            "recipient": recipient,
            "amount": .int(Int(state.amount)),
            "amountText": .string(inputText),
            "amountRevision": .int(state.revision),
            "gramAmount": .string(formatTonAmountText(state.amount, maxDecimalPositions: state.mode == .fiat ? 2 : 9)),
            "fiatAmount": fiatButtonAmount(state, inputText: inputText).map(Value.string) ?? .null,
            "currency": .string(state.currency.code),
            "balance": state.balance.map { .int(Int($0)) } ?? .null,
            "balanceAmount": state.balance.map { .string(formatTonAmountText($0, maxDecimalPositions: 2)) } ?? .null,
            "comment": .string(state.comment ?? ""),
            "isLoading": .bool(state.isLoading),
            "hasWallet": .bool(hasWallet),
            "isResolvingSigningAccess": .bool(state.isResolvingSigningAccess),
            "isSending": .bool(state.isSending),
            "isSelfTransfer": .bool(walletSendIsSelfTransfer(state)),
            "gaslessEligible": gaslessEligible.map(Value.bool) ?? .null,
            "hasFeeRequest": .bool(request != nil),
            "feeEstimate": estimate ?? .null,
        ])
    }
}
