import AppAnalytics
import Cocoa
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import PasscodeCore
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import WalletContext

struct WalletTransactionOpenActions: Equatable {
    let decryptComment: Bool
    let checkFirstIncomingTransfer: Bool
}

@available(macOS 10.15, *)
func walletTransactionOpenActions(subject: WalletTransactionSubject, decryptCommentOnOpen: Bool) -> WalletTransactionOpenActions {
    guard case let .transaction(transaction) = subject else {
        return WalletTransactionOpenActions(decryptComment: false, checkFirstIncomingTransfer: false)
    }
    return WalletTransactionOpenActions(
        decryptComment: decryptCommentOnOpen && transaction.commentEncrypted && transaction.comment?.isEmpty == false,
        checkFirstIncomingTransfer: !decryptCommentOnOpen && transaction.direction == .incoming && transaction.currency == .ton && transaction.collectible == nil
    )
}

public func walletTransactionComment(_ value: String?) -> String? {
    guard var value = value else {
        return nil
    }
    value = value.trimmingCharacters(in: .whitespacesAndNewlines)
    return value.isEmpty ? nil : value
}

@available(macOS 10.15, *)
private func walletTransactionAddressesEqual(_ lhs: String, _ rhs: String) -> Bool {
    guard let lhs = WalletContext.transferAddress(from: lhs),
          let rhs = WalletContext.transferAddress(from: rhs) else {
        return false
    }
    return lhs == rhs
}

@available(macOS 10.15, *)
private func walletTransactionAddressesConflict(_ lhs: String, _ rhs: String) -> Bool {
    guard let lhs = WalletContext.transferAddress(from: lhs),
          let rhs = WalletContext.transferAddress(from: rhs) else {
        return false
    }
    return lhs != rhs
}

private func walletTransactionHashesEqual(_ lhs: String?, _ rhs: String?) -> Bool {
    return walletTransactionHashMatches(lhs, rhs)
}

func walletTransactionShortAddress(_ address: String) -> String {
    var address = address
    if #available(macOS 10.15, *) {
        address = WalletContext.transferAddress(from: address, preserveBounce: true) ?? address
    }
    guard address.count > 8 else {
        return address
    }
    return "\(address.prefix(4))…\(address.suffix(4))"
}

func walletCollectibleSuccessRecipient(peerName: String?, address: String) -> String {
    return peerName ?? walletTransactionShortAddress(address)
}

@available(macOS 10.15, *)
func walletPreviewTransactionPeer(recipient: String, recipientPeer: EnginePeer?) -> WalletContext.Transaction.Peer {
    return recipientPeer.map { .user($0, address: recipient, domain: nil) } ?? .address(recipient, domain: nil)
}

@available(macOS 10.15, *)
func walletTransactionCounterpartyTitle(isUnfinishedPreview: Bool, peer: WalletContext.Transaction.Peer, direction: WalletContext.Transaction.Direction) -> String {
    if isUnfinishedPreview, case .address = peer {
        return L.wallet.transactionControllerAddress
    }
    switch direction {
    case .incoming:
        return L.wallet.transactionControllerSender
    case .outgoing:
        return L.wallet.transactionControllerRecipient
    case .unknown:
        return L.wallet.transactionControllerAddress
    }
}

private func walletTransactionExplorerHash(_ value: String) -> String? {
    return walletNormalizedTransactionHash(value)
}

func walletTransactionExplorerUrl(explorerUrl: String, hash: String) -> String? {
    guard let hash = walletTransactionExplorerHash(hash) else {
        return nil
    }
    let baseUrl = explorerUrl.hasSuffix("/") ? explorerUrl : explorerUrl + "/"
    return "\(baseUrl)transaction/\(hash)"
}

@available(macOS 10.15, *)
private func walletTransactionExplorerUrl(explorerUrl: String, transaction: WalletContext.Transaction) -> String? {
    for candidate in [transaction.transactionHash, transaction.id, transaction.externalMessageHash] {
        if let candidate, let url = walletTransactionExplorerUrl(explorerUrl: explorerUrl, hash: candidate) {
            return url
        }
    }
    return nil
}

func walletCommentPrivacyDescription(encrypted: Bool) -> String {
    return encrypted ? L.wallet.transactionControllerCommentEncryptedPrivacy : L.wallet.transactionControllerCommentPublicPrivacy
}

@available(macOS 10.15, *)
func walletTransactionDisplayCollectible(_ collectible: WalletContext.Transaction.CollectibleTransfer) -> WalletContext.Collectible {
    let kind: WalletContext.Collectible.Kind
    let subtitle: String
    switch collectible.kind {
    case .gift:
        kind = .gift
        subtitle = L.wallet.transactionControllerCollectibleGift
    case .username:
        kind = .username
        subtitle = L.wallet.transactionControllerUsername
    case .anonymousNumber:
        kind = .anonymousNumber
        subtitle = L.wallet.transactionControllerAnonymousNumber
    case .other:
        kind = .other
        subtitle = L.wallet.transactionControllerNft
    }
    return WalletContext.Collectible(
        address: collectible.address,
        name: collectible.name,
        subtitle: subtitle,
        kind: kind,
        collectionName: collectible.collectionName,
        collectionUrl: collectible.collectionUrl,
        giftSlug: collectible.nft?.gift?.slug ?? (kind == .gift ? walletCollectibleGiftSlug(name: collectible.name) : nil),
        nft: collectible.nft
    )
}

func walletPreviewAmount(preparedAmount: Int64?, amount: Int64, sendAll: Bool, displayedFee: Int64?) -> Int64 {
    return preparedAmount ?? (sendAll ? max(0, amount - (displayedFee ?? 0)) : amount)
}

@available(macOS 10.15, *)
func walletPreviewGasless(isSelfTransfer: Bool, isSendAll: Bool, isPrepared: Bool, displayedFee: Int64?, amount: Int64, gaslessInfo: WalletGaslessInfo?, minimumAmount: Int64) -> Bool {
    guard !isSelfTransfer, !isSendAll || isPrepared || displayedFee != nil else {
        return false
    }
    return WalletContext.isGaslessEligible(amount: amount, gaslessInfo: gaslessInfo, minimumAmount: minimumAmount)
}

@available(macOS 10.15, *)
func walletPreviewEstimatedFee(subject: WalletTransactionSubject, sendAll: Bool, hasPreparedTransfer: Bool, needsRefresh: Bool, previewAge: TimeInterval, comment: String?, encryptComment: Bool) -> Int64? {
    guard case let .preview(_, _, _, subjectComment, initialFee) = subject, !sendAll, !hasPreparedTransfer,
          !needsRefresh, previewAge >= 0, previewAge < 300,
          comment == walletTransactionComment(subjectComment), !encryptComment else {
        return nil
    }
    return initialFee
}

@available(macOS 10.15, *)
func walletPreviewBalanceError(balance: Int64?, requestedAmount: Int64, sendAll: Bool) -> WalletContext.WalletError? {
    guard let balance, requestedAmount <= balance else {
        return .insufficientBalance(required: requestedAmount)
    }
    if sendAll && balance != requestedAmount {
        return .previewFailed
    }
    return nil
}

enum WalletTransactionFeeDisplay: Equatable {
    case none
    case placeholder
    case fee(Int64)
    case free
}

func walletTransactionFeeDisplay(isPreview: Bool, displayedFee: Int64?, transactionFee: Int64, isSelfTransfer: Bool, isOutgoing: Bool, gasless: Bool, isOnchainGift: Bool = false) -> WalletTransactionFeeDisplay {
    if isOnchainGift {
        return transactionFee > 0 ? .fee(transactionFee) : .none
    }
    let fee: Int64? = isPreview ? displayedFee : transactionFee
    if isSelfTransfer || (isOutgoing && !gasless) {
        guard let fee else {
            return .placeholder
        }
        return fee > 0 ? .fee(fee) : .none
    }
    if !isPreview, gasless, isOutgoing {
        return .free
    }
    return .none
}

func walletCommentBubblePath(_ size: NSSize, incoming: Bool) -> CGPath {
    let rect = NSRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5)
    let scale = min(rect.height, 35) / 35
    let radius = 17.5 * scale
    let right = rect.maxX - 6 * scale
    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        return CGPoint(x: right + x * scale, y: rect.maxY - (35 - y) * scale)
    }
    let path = CGMutablePath()
    path.move(to: CGPoint(x: rect.minX + radius, y: rect.minY))
    path.addArc(tangent1End: CGPoint(x: right, y: rect.minY), tangent2End: CGPoint(x: right, y: rect.minY + radius), radius: radius)
    path.addLine(to: point(0, 26.86))
    path.addCurve(to: point(6, 35), control1: point(0, 26.86), control2: point(0.03, 31.55))
    path.addCurve(to: point(-6.42, 31.05), control1: point(6, 35), control2: point(-3.06, 34.99))
    path.addCurve(to: point(-17.5, 35), control1: point(-9.44, 33.52), control2: point(-13.29, 35))
    path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.minY), radius: radius)
    path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: right, y: rect.minY), radius: radius)
    path.closeSubpath()
    guard incoming else {
        return path
    }
    var mirror = CGAffineTransform(translationX: size.width, y: 0).scaledBy(x: -1, y: 1)
    return path.copy(using: &mirror) ?? path
}

enum WalletTransactionPreviewOperation: Equatable {
    case ready
    case preparing
    case submitting
    case pending
    case submissionUnknown
    case confirmed

    var isTerminal: Bool {
        switch self {
        case .submissionUnknown, .confirmed:
            return true
        default:
            return false
        }
    }
}

@available(macOS 10.15, *)
struct WalletTransactionLegacyState: Equatable {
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
    var accountAvatar: CGImage? = nil
}

private let walletTransactionAvatarPrefix = "walletTxAvatar:"

private func walletTransactionKeyUpdateBadgeImage() -> CGImage? {
    let circleSize: CGFloat = 90
    let iconSize: CGFloat = 52
    var icon: CGImage? = nil
    if let url = Bundle.module.url(forResource: "WalletTransactionKeyLarge", withExtension: "pdf"), let image = NSImage(contentsOf: url) {
        icon = image.precomposed(.white)
    }
    return generateImage(NSMakeSize(circleSize, circleSize), contextGenerator: { size, ctx in
        ctx.clear(NSMakeRect(0, 0, size.width, size.height))
        ctx.saveGState()
        ctx.addEllipse(in: NSMakeRect(0, 0, size.width, size.height))
        ctx.clip()
        let colors = [NSColor(rgb: 0x9aa0ac).cgColor, NSColor(rgb: 0xb8bdc7).cgColor] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(gradient, start: NSMakePoint(0, size.height), end: NSMakePoint(0, 0), options: [])
        }
        ctx.restoreGState()
        if let icon {
            let rect = NSMakeRect((size.width - iconSize) / 2, (size.height - iconSize) / 2, iconSize, iconSize)
            ctx.interpolationQuality = .high
            ctx.draw(icon, in: rect)
        }
    })
}

private func walletTransactionScaledAsset(_ name: String, height: CGFloat) -> CGImage? {
    guard let image = NSImage(named: name)?.copy() as? NSImage else {
        return nil
    }
    let aspect = image.size.height > 0 ? image.size.width / image.size.height : 1
    image.size = NSMakeSize(floor(height * aspect), height)
    return image.precomposed()
}

public func walletTransactionLoomEnvironment(_ base: LoomUIEnvironment) -> LoomUIEnvironment {
    let wallet = walletCollectibleLoomEnvironment(walletLoomEnvironment(base))
    return base.derived {
        var context = wallet.refresh()
        let palette = theme.colors
        let lineColor = palette.isDark ? palette.text.withAlphaComponent(0.1) : palette.grayForeground
        let labelBg = palette.isDark ? palette.grayBackground : palette.listBackground
        let giftReceiptBg = palette.background.blended(withFraction: palette.isDark ? 0.06 : 0.022, of: palette.text) ?? palette.listBackground
        let giftReceiptLabelBg = palette.background.blended(withFraction: palette.isDark ? 0.12 : 0.055, of: palette.text) ?? labelBg
        context.theme.colors["walletGram"] = walletGramColor(for: palette).cgColor
        context.theme.colors["walletUsdtIncoming"] = NSColor(rgb: 0x0B9696).cgColor
        context.theme.colors["walletDetailsLine"] = lineColor.cgColor
        context.theme.colors["walletDetailsLabelBg"] = labelBg.cgColor
        context.theme.colors["walletGiftReceiptBg"] = giftReceiptBg.cgColor
        context.theme.colors["walletGiftReceiptLabelBg"] = giftReceiptLabelBg.cgColor
        let fallback = context.theme.images
        let keyUpdate = walletTransactionKeyUpdateBadgeImage()
        let gram = NSImage(named: "Wallet_TransactionGram")?.precomposed()
        let diamondHero = walletTransactionScaledAsset("Wallet_TransactionGram", height: 76)
        let usdtHero = walletTransactionScaledAsset("Wallet_TransactionUsdtLarge", height: 110)
        context.theme.images = { name in
            switch name {
            case "icon.walletKeyUpdate":
                return keyUpdate
            case "icon.walletTransactionGram":
                return gram ?? fallback?(name)
            case "icon.walletDiamondHero":
                return diamondHero ?? gram
            case "icon.walletTransactionUsdt":
                return usdtHero
            default:
                return fallback?(name)
            }
        }
        return context
    }
}

@available(macOS 10.15, *)
private func walletTransactionDisplay(_ state: WalletTransactionLegacyState, subject: WalletTransactionSubject, previewTimestamp: Int32, transferGaslessMinAmount: Int64) -> WalletContext.Transaction {
    if let transaction = state.transaction {
        return transaction
    }
    switch subject {
    case let .transaction(transaction):
        return transaction
    case let .preview(address, amount, sendAll, comment, _):
        let previewAmount = walletPreviewAmount(preparedAmount: state.preparedTransfer?.amount, amount: amount, sendAll: sendAll, displayedFee: state.displayedFee)
        let recipient = state.preparedTransfer?.recipient ?? address
        let gasless: Bool
        if case let .wallet(info) = state.walletState?.phase {
            gasless = walletPreviewGasless(
                isSelfTransfer: WalletContext.isSelfTransfer(recipient: recipient, walletAddress: info.address),
                isSendAll: state.preparedTransfer?.isSendAll ?? sendAll,
                isPrepared: state.preparedTransfer != nil,
                displayedFee: state.displayedFee,
                amount: previewAmount,
                gaslessInfo: state.walletState?.gaslessInfo.currentValue,
                minimumAmount: transferGaslessMinAmount
            )
        } else {
            gasless = false
        }
        return WalletContext.Transaction(
            id: "",
            logicalTime: "",
            timestamp: previewTimestamp,
            direction: .outgoing,
            amount: previewAmount,
            fee: state.displayedFee ?? 0,
            gasless: gasless,
            peer: .address(recipient, domain: nil),
            comment: walletTransactionComment(state.comment) ?? comment
        )
    case let .collectiblePreview(address, recipientPeer, collectible):
        let recipient = state.preparedTransfer?.recipient ?? address
        return WalletContext.Transaction(
            id: "",
            logicalTime: "",
            timestamp: previewTimestamp,
            direction: .outgoing,
            amount: 0,
            fee: state.displayedFee ?? 0,
            peer: walletPreviewTransactionPeer(recipient: recipient, recipientPeer: recipientPeer),
            comment: walletTransactionComment(state.comment),
            collectible: WalletContext.Transaction.CollectibleTransfer(collectible: collectible)
        )
    }
}

@available(macOS 10.15, *)
private func updatedWalletTransaction(_ transaction: WalletContext.Transaction, in transactions: [WalletContext.Transaction]) -> WalletContext.Transaction? {
    if let exact = transactions.first(where: { $0.id == transaction.id }) {
        return exact
    }
    if let presented = transactions.first(where: { $0.presentationId == transaction.presentationId }) {
        return presented
    }
    if let matched = transactions.first(where: { $0.matchesHistoryTransaction(transaction) }) {
        return matched
    }
    guard let externalMessageHash = transaction.externalMessageHash else {
        return nil
    }
    return transactions.first(where: { candidate in
        guard walletTransactionHashesEqual(candidate.externalMessageHash, externalMessageHash),
              candidate.direction == transaction.direction,
              candidate.currency == transaction.currency,
              candidate.amount == transaction.amount else {
            return false
        }
        if let candidateAddress = candidate.peer.address, let transactionAddress = transaction.peer.address {
            return walletTransactionAddressesEqual(candidateAddress, transactionAddress)
        }
        return true
    })
}

@available(macOS 10.15, *)
private func walletTransactionHeroCollectible(_ state: WalletTransactionLegacyState, subject: WalletTransactionSubject, transaction: WalletContext.Transaction) -> WalletContext.Collectible? {
    switch subject {
    case let .collectiblePreview(_, _, collectible):
        return state.preparedTransfer?.collectible ?? collectible
    case .transaction:
        return transaction.collectible.map(walletTransactionDisplayCollectible)
    case .preview:
        return nil
    }
}

@available(macOS 10.15, *)
func walletTransactionCollectibleHeroContent(_ state: WalletTransactionLegacyState, subject: WalletTransactionSubject, previewTimestamp: Int32, transferGaslessMinAmount: Int64) -> WalletCollectibleHeroLoom.Content? {
    if case .preview = subject {
        return nil
    }
    let transaction = walletTransactionDisplay(state, subject: subject, previewTimestamp: previewTimestamp, transferGaslessMinAmount: transferGaslessMinAmount)
    guard transaction.kind != .keyChange, let collectible = walletTransactionHeroCollectible(state, subject: subject, transaction: transaction) else {
        return nil
    }
    return .init(collectible: collectible, gift: collectible.nft?.gift != nil || collectible.giftSlug != nil, image: transaction.collectible?.image, lottie: transaction.collectible?.lottie)
}

@available(macOS 10.15, *)
func walletTransactionGiftStatus(_ action: WalletOnchainGiftAction, direction: WalletContext.Transaction.Direction) -> String {
    if case let .changePrice(oldPrice, _) = action {
        return oldPrice == nil ? L.wallet.transactionRowItemPutOnSale : "Repriced"
    }
    return walletOnchainGiftActionTitle(action, direction: direction)
}

@available(macOS 10.15, *)
private func walletTransactionUsesGiftReceipt(_ subject: WalletTransactionSubject) -> Bool {
    if case let .transaction(transaction) = subject {
        return transaction.onchainGiftAction != nil
    }
    return false
}

@available(macOS 10.15, *)
func walletTransactionUsesCollectibleModalHeader(_ subject: WalletTransactionSubject) -> Bool {
    if case let .transaction(transaction) = subject {
        return transaction.kind != .keyChange && transaction.collectible != nil
    }
    return false
}

@available(macOS 10.15, *)
private func walletTransactionIsPreview(_ subject: WalletTransactionSubject) -> Bool {
    switch subject {
    case .preview, .collectiblePreview:
        return true
    case .transaction:
        return false
    }
}

@available(macOS 10.15, *)
final class WalletTransactionLoomFlow {
    private let context: any AccountContextProtocol
    private let environment: WalletUIEnvironment
    private let walletContext: WalletContext
    private let subject: WalletTransactionSubject
    private let origin: WalletTransactionOrigin
    private let decryptCommentOnOpen: Bool
    private let transferAnimation: WalletSendTransferAnimation?
    private let onSuccess: (() -> Void)?
    private let previewTimestamp: Int32
    private let transferGaslessMinAmount: Int64
    private let explorerUrlBase: String
    private let isPreview: Bool
    private let subjectAddress: String
    private let subjectAmount: Int64
    private let subjectSendAll: Bool
    private let subjectCollectible: WalletContext.Collectible?
    private let subjectRecipientName: String?

    private let actionsDisposable = DisposableSet()
    private let transferDisposable = MetaDisposable()
    private let returnToWalletDisposable = MetaDisposable()
    private let discardDisposables = DisposableSet()
    private let decryptCommentDisposable = MetaDisposable()
    private let commentSessionDisposable = MetaDisposable()
    private let firstIncomingTransferDisposable = MetaDisposable()
    private let restoreAuthorization: WalletFlowAuthorization

    let images = LoomImagePipeline()
    let amountHero = WalletAmountHeroLoom()
    private(set) lazy var longComment = WalletTransactionLongCommentLoom(registry: amountHero.hostTextRegistry)
    let intro: WalletTransactionIntroLoom?
    let collectibleHero: WalletCollectibleHeroLoom
    private weak var screen: LoomScreenController?

    private var state: WalletTransactionLegacyState
    private var amountAppearance = appAppearance
    private var amountAppearanceRevision = 0
    private var commentSession: PasscodeSession? = nil
    private var commentSessionGeneration: UInt64 = 0
    private var commentSessionHandedOff = false
    private var commentRevision = 0
    private var preparingForSend = false
    private var preparedTransferNeedsRefresh = false
    private var submittedTransfer: WalletContext.PendingTransfer? = nil
    private let baselineTransactionIds = Set<String>()
    private var didShowSuccess = false
    private var didHandleAppear = false
    private var didCleanUp = false
    private var subscribers: [Int: (Value) -> Void] = [:]
    private var nextSubscriber = 0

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
        let config = WalletConfiguration.with(appConfiguration: context.appConfiguration)
        self.transferGaslessMinAmount = config.transferGaslessMinAmount
        self.explorerUrlBase = config.explorerUrl
        self.restoreAuthorization = WalletFlowAuthorization(walletContext: walletContext, reason: walletRestoreFlowReason)

        let initialComment: String?
        switch subject {
        case let .transaction(transaction):
            self.intro = WalletTransactionIntroLoom(intro: WalletOpenIntro(
                rollDuration: WalletTransactionIntro.rollDuration,
                minimumRollDuration: WalletTransactionIntro.minimumRollDuration,
                duration: WalletTransactionIntro.duration
            ))
            self.isPreview = false
            self.subjectAddress = transaction.peer.address ?? ""
            self.subjectAmount = transaction.amount
            self.subjectSendAll = false
            initialComment = nil
            self.subjectCollectible = nil
            self.subjectRecipientName = nil
        case let .preview(address, amount, sendAll, comment, _):
            self.intro = nil
            self.isPreview = true
            self.subjectAddress = address
            self.subjectAmount = amount
            self.subjectSendAll = sendAll
            initialComment = comment
            self.subjectCollectible = nil
            self.subjectRecipientName = nil
        case let .collectiblePreview(address, recipientPeer, collectible):
            self.intro = nil
            self.isPreview = true
            self.subjectAddress = address
            self.subjectAmount = 0
            self.subjectSendAll = false
            initialComment = nil
            self.subjectCollectible = collectible
            self.subjectRecipientName = recipientPeer.map { environment.peerTitle($0._asPeer(), compact: false) }
        }

        var initialState = WalletTransactionLegacyState()
        initialState.walletState = walletContext.stateValue
        initialState.comment = initialComment ?? ""
        if case let .transaction(transaction) = subject {
            initialState.transaction = transaction
        } else if case let .preview(_, _, _, _, initialFee) = subject {
            initialState.displayedFee = initialFee
        }
        self.state = initialState
        let collectibleContent = walletTransactionCollectibleHeroContent(initialState, subject: subject, previewTimestamp: previewTimestamp, transferGaslessMinAmount: transferGaslessMinAmount)
        self.collectibleHero = WalletCollectibleHeroLoom(context: context, environment: environment, content: collectibleContent)

        actionsDisposable.add(returnToWalletDisposable)
        actionsDisposable.add(transferDisposable)
        actionsDisposable.add(discardDisposables)
        actionsDisposable.add(decryptCommentDisposable)
        actionsDisposable.add(commentSessionDisposable)
        actionsDisposable.add(firstIncomingTransferDisposable)

        if case .transaction = subject {
            actionsDisposable.add(walletContext.beginWalletScreenUpdates())
        } else if case .preview = subject {
            actionsDisposable.add(walletContext.beginGaslessInfoUpdates())
        }

        amountHero.register(images)

        images.register(walletTransactionAvatarPrefix) { [weak self] _, _, _, deliver in
            deliver(self?.state.accountAvatar, true)
            return nil
        }

        images.register(walletTransactionBubblePrefix) { name, size, scale, deliver in
            deliver(walletTransactionBubbleImage(name: name, size: size, scale: scale), true)
            return nil
        }

        collectibleHero.registerImages(in: images)

        if let transaction = initialState.transaction, case .telegramGift(true) = transaction.peer, let peer = context.myPeer {
            actionsDisposable.add((environment.ownerAvatar(peer, size: NSMakeSize(WalletDetailsTableRowItem.iconSize * System.backingScale, WalletDetailsTableRowItem.iconSize * System.backingScale), font: .avatar(8))
            |> deliverOnMainQueue).start(next: { [weak self] avatar in
                self?.updateState { current in
                    var current = current
                    current.accountAvatar = avatar
                    return current
                }
            }))
        }

        if isPreview, subjectCollectible == nil {
            actionsDisposable.add(((AppActions.perform(.walletAppPasslock, context) ?? .single(false))
            |> filter { $0 }
            |> deliverOnMainQueue).start(next: { [weak self] _ in
                self?.invalidateCommentSession()
            }))
        }

        actionsDisposable.add((walletContext.state
        |> deliverOnMainQueue).start(next: { [weak self] walletState in
            self?.walletStateChanged(walletState)
        }))

        actionsDisposable.add((appearanceSignal |> deliverOnMainQueue).start(next: { [weak self] appearance in
            self?.updateAmountAppearance(appearance)
        }))

        if isPreview, state.preparedTransfer == nil {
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
            _ = walletContext.discardPreparedTransfer(preparedTransfer).start()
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

    func attach(_ call: LoomCall) {
        if screen == nil, let view = call.origin as? NSView {
            screen = LoomScreenController.owner(of: view)
        }
    }

    private func closeModal() {
        screen?.hostModal?.close()
    }

    private func currentRecord() -> Value {
        WalletTransactionLoomLibrary.record(
            state,
            subject: subject,
            origin: origin,
            environment: environment,
            previewTimestamp: previewTimestamp,
            transferGaslessMinAmount: transferGaslessMinAmount,
            explorerUrlBase: explorerUrlBase,
            myPeer: context.myPeer,
            myPeerId: context.peerId,
            submittedTransferHash: submittedTransfer?.normalizedHash,
            longComment: longComment,
            amountAppearanceRevision: amountAppearanceRevision
        )
    }

    func subscribe(_ update: @escaping (Value) -> Void) -> () -> Void {
        let id = nextSubscriber
        nextSubscriber += 1
        subscribers[id] = update
        update(currentRecord())
        return { [weak self] in
            self?.subscribers[id] = nil
        }
    }

    private func publish() {
        let value = currentRecord()
        for update in subscribers.values {
            update(value)
        }
    }

    private func updateAmountAppearance(_ appearance: Appearance) {
        guard amountAppearance != appearance else { return }
        amountAppearance = appearance
        amountAppearanceRevision += 1
        publish()
    }

    private func updateState(_ transform: (WalletTransactionLegacyState) -> WalletTransactionLegacyState) {
        let updated = transform(state)
        guard updated != state else { return }
        state = updated
        collectibleHero.update(walletTransactionCollectibleHeroContent(updated, subject: subject, previewTimestamp: previewTimestamp, transferGaslessMinAmount: transferGaslessMinAmount))
        publish()
    }

    private func walletStateChanged(_ walletState: WalletContext.State) {
        var walletIdentityChanged = false
        if case let .wallet(previous) = state.walletState?.phase {
            if case let .wallet(info) = walletState.phase, info.address == previous.address, info.publicKey == previous.publicKey {
            } else {
                walletIdentityChanged = true
            }
        }
        if walletIdentityChanged {
            decryptCommentDisposable.set(nil)
        }
        updateState { current in
            var current = current
            current.walletState = walletState
            if walletIdentityChanged {
                current.decryptedComment = nil
                current.isDecryptingComment = false
            }
            if !isPreview, let transaction = current.transaction,
               let updatedTransaction = updatedWalletTransaction(transaction, in: walletState.transactions.items) {
                if updatedTransaction.comment != transaction.comment || updatedTransaction.commentEncrypted != transaction.commentEncrypted {
                    current.decryptedComment = nil
                }
                current.transaction = updatedTransaction
            }
            return current
        }
        checkForConfirmation()
    }

    func handleAppear() {
        guard !didHandleAppear else { return }
        didHandleAppear = true
        let openActions = walletTransactionOpenActions(subject: subject, decryptCommentOnOpen: decryptCommentOnOpen)
        if openActions.decryptComment {
            decryptComment()
        } else if openActions.checkFirstIncomingTransfer {
            firstIncomingTransferDisposable.set((context.engine.notices.getServerProvidedSuggestions()
            |> take(1)
            |> deliverOnMainQueue).start(next: { [weak self] suggestions in
                guard let self, suggestions.contains(.walletFirstIncomingTransfer), self.screen?.window != nil else {
                    return
                }
                if let controller = WalletInfoController(context: self.context, environment: self.environment, walletContext: self.walletContext, mode: .firstGrams) {
                    showModal(with: controller, for: self.window)
                }
                _ = self.context.engine.notices.dismissServerProvidedSuggestion(suggestion: ServerProvidedSuggestion.walletFirstIncomingTransfer.id).start()
            }))
        }
    }

    func decryptComment() {
        guard !state.isDecryptingComment, state.decryptedComment == nil,
              let transaction = state.transaction,
              transaction.commentEncrypted, transaction.comment?.isEmpty == false else {
            return
        }
        let targetWindow = window
        let finish: (WalletContext.WalletError?) -> Void = { [weak self] error in
            guard let self else { return }
            self.updateState { current in
                var current = current
                current.isDecryptingComment = false
                return current
            }
            guard let error, error != .authorizationCancelled else {
                return
            }
            let message = walletAuthorizationErrorMessage(error)
            self.environment.alert(for: targetWindow, header: message?.title ?? L.wallet.transactionControllerDecryptFailedTitle, info: message?.text ?? L.wallet.transactionControllerDecryptFailedInfo)
        }
        guard case let .wallet(info) = walletContext.stateValue.phase else {
            finish(.unavailable)
            return
        }
        let walletIdentity = (address: info.address, publicKey: info.publicKey)
        let matchesWalletIdentity: (WalletContext.State) -> Bool = { state in
            guard case let .wallet(info) = state.phase else { return false }
            return info.address == walletIdentity.address && info.publicKey == walletIdentity.publicKey
        }
        let runDecryption: () -> Void = { [weak self] in
            guard let self else { return }
            if case .wallet = self.walletContext.stateValue.phase, !matchesWalletIdentity(self.walletContext.stateValue) {
                finish(.unavailable)
                return
            }
            let walletContext = self.walletContext
            self.decryptCommentDisposable.set((walletContext.state
            |> filter { state in
                guard case let .wallet(info) = state.phase else { return false }
                return info.canSign && state.activeOperation == nil && matchesWalletIdentity(state)
            }
            |> take(1)
            |> castError(WalletContext.WalletError.self)
            |> mapToSignal { _ in
                walletContext.decryptTransactionComment(transaction)
            }
            |> deliverOnMainQueue).start(next: { [weak self] comment in
                guard let self, matchesWalletIdentity(self.walletContext.stateValue) else {
                    return
                }
                self.updateState { current in
                    var current = current
                    current.isDecryptingComment = false
                    current.decryptedComment = comment
                    return current
                }
            }, error: { error in
                finish(error)
            }))
        }
        updateState { current in
            var current = current
            current.isDecryptingComment = true
            return current
        }
        if info.canSign {
            restoreAuthorization.end()
            runDecryption()
        } else if info.canExportPhrase {
            decryptCommentDisposable.set(walletRestoreSigningAccess(context: context, environment: environment, window: targetWindow, walletContext: walletContext, authorization: restoreAuthorization, retry: { [weak self] in
                guard let self else { return }
                self.updateState { current in
                    var current = current
                    current.isDecryptingComment = false
                    return current
                }
                self.decryptComment()
            }, next: {
                runDecryption()
            }, failed: {
                finish(nil)
            }))
        } else {
            let context = self.context
            let environment = self.environment
            let walletContext = self.walletContext
            environment.verifyAlert(for: targetWindow, header: L.wallet.transactionControllerSecretPhraseRequiredTitle, information: L.wallet.transactionControllerSecretPhraseRequiredInfo, ok: L.wallet.transactionControllerProceed, cancel: L.wallet.transactionControllerCancel, successHandler: { _ in
                if let controller = WalletImportController(context: context, environment: environment, walletContext: walletContext, mode: .enterRecoveryPhrase, onImported: {
                    runDecryption()
                }) {
                    showModal(with: controller, for: targetWindow)
                } else {
                    finish(nil)
                }
            }, cancelHandler: {
                finish(nil)
            })
        }
    }

    private func presentTransferError(_ error: WalletContext.WalletError?) {
        let title: String
        let text: String
        let targetWindow = window
        switch error {
        case .authorizationCancelled:
            return
        case .insufficientBalance where subjectCollectible != nil:
            let context = self.context
            let environment = self.environment
            let walletContext = self.walletContext
            environment.verifyAlert(for: targetWindow, header: L.wallet.transactionControllerNotEnoughGramsTitle, information: L.wallet.transactionControllerCollectibleTopUpInfo, ok: L.wallet.transactionControllerTopUp, cancel: L.wallet.transactionControllerCancel, successHandler: { _ in
                guard case let .wallet(info) = walletContext.stateValue.phase else {
                    return
                }
                if let controller = WalletReceiveController(context: context, environment: environment, walletContext: walletContext, address: info.address) {
                    showModal(with: controller, for: targetWindow)
                }
            })
            return
        case .commentTooLong:
            title = L.wallet.transactionControllerCommentTooLongTitle
            text = L.wallet.transactionControllerCommentTooLongInfo
        case .commentEncryptionRecipientUnavailable:
            title = L.wallet.transactionControllerEncryptFailedTitle
            text = L.wallet.transactionControllerEncryptRecipientUnavailableInfo
        case .commentEncryptionFailed:
            title = L.wallet.transactionControllerEncryptFailedTitle
            text = L.wallet.transactionControllerEncryptFailedInfo
        default:
            title = L.wallet.transactionControllerTransferFailedTitle
            text = L.wallet.transactionControllerTransferFailedInfo
        }
        environment.alert(for: targetWindow, header: title, info: text)
    }

    private func discardCurrentPreparedTransfer() {
        guard let previous = state.preparedTransfer, subjectCollectible == nil else {
            return
        }
        discardDisposables.add(walletContext.discardPreparedTransfer(previous).start())
        updateState { current in
            var current = current
            current.preparedTransfer = nil
            return current
        }
    }

    private func invalidateCommentSession() {
        commentSessionGeneration &+= 1
        if !commentSessionHandedOff {
            commentSession?.invalidate()
        }
        commentSession = nil
        commentSessionDisposable.set(nil)
        if state.isAuthorizingComment {
            updateState { current in
                var current = current
                current.isAuthorizingComment = false
                return current
            }
        }
        let operation = state.previewOperation
        if operation != .submitting && !operation.isTerminal {
            preparingForSend = false
            if state.encryptComment {
                commentRevision += 1
                transferDisposable.set(nil)
                discardCurrentPreparedTransfer()
                updateState { current in
                    var current = current
                    current.previewOperation = .ready
                    return current
                }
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

    private func showCommentPrivacyNotice() {
        environment.showModalText(for: window, text: walletCommentPrivacyDescription(encrypted: state.encryptComment))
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
        updateState { current in
            var current = current
            current.isAuthorizingComment = true
            current.previewOperation = .ready
            return current
        }
        commentSessionDisposable.set((walletContext.beginCommentEncryptionSession()
        |> deliverOnMainQueue).start(next: { [weak self] session in
            guard let self, self.commentSessionGeneration == generation else {
                session.invalidate()
                return
            }
            self.installCommentSession(session)
            self.updateState { current in
                var current = current
                current.isAuthorizingComment = false
                current.encryptComment = true
                return current
            }
            if forSend {
                self.commentRevision += 1
                self.transferDisposable.set(nil)
                self.prepareCurrentComment(revision: self.commentRevision, submitAfterPreparation: true)
            } else {
                self.previewCommentUpdated()
                self.showCommentPrivacyNotice()
            }
        }, error: { [weak self] error in
            guard let self, self.commentSessionGeneration == generation else {
                return
            }
            self.preparingForSend = false
            self.updateState { current in
                var current = current
                current.isAuthorizingComment = false
                current.previewOperation = .ready
                return current
            }
            self.presentTransferError(error)
        }))
    }

    private func previewCommentUpdated() {
        commentRevision += 1
        let revision = commentRevision
        transferDisposable.set(nil)
        preparingForSend = false
        updateState { current in
            var current = current
            current.previewOperation = .ready
            return current
        }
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
        updateState { current in
            var current = current
            current.previewOperation = .preparing
            return current
        }
        delay(0.35, closure: { [weak self] in
            guard let self, self.commentRevision == revision else {
                return
            }
            self.prepareCurrentComment(revision: revision, submitAfterPreparation: false)
        })
    }

    private func showSuccessIfNeeded(_ address: String) {
        guard !didShowSuccess else {
            return
        }
        didShowSuccess = true
        let recipient = walletCollectibleSuccessRecipient(peerName: subjectRecipientName, address: address)
        if let text = walletTransferSuccessText(isCollectible: subjectCollectible != nil, recipient: recipient) {
            environment.showModalText(for: window, text: text)
        }
        onSuccess?()
        closeModal()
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
        updateState { current in
            var current = current
            current.previewOperation = .preparing
            return current
        }
        let current = state.preparedTransfer
        let requestedAmount = current?.requestedAmount ?? subjectAmount
        let sendAll = current?.isSendAll ?? subjectSendAll
        let preparation: Signal<WalletContext.PreparedTransfer, WalletContext.WalletError>
        if let collectible = subjectCollectible {
            preparation = walletContext.prepareCollectibleTransfer(address: address, collectible: collectible, comment: comment)
        } else {
            let commentEncrypted = encryptComment && comment != nil
            let estimatedFee = walletPreviewEstimatedFee(subject: subject, sendAll: sendAll, hasPreparedTransfer: current != nil, needsRefresh: preparedTransferNeedsRefresh, previewAge: Date().timeIntervalSince1970 - TimeInterval(previewTimestamp), comment: comment, encryptComment: encryptComment)
            preparation = walletContext.prepareTransfer(address: address, amount: requestedAmount, sendAll: sendAll, comment: comment, commentEncrypted: commentEncrypted, session: commentEncrypted ? commentSession : nil, estimatedFee: estimatedFee)
        }
        let collectibleMode = subjectCollectible != nil
        transferDisposable.set((walletContext.state
        |> filter { $0.activeOperation == nil }
        |> take(1)
        |> castError(WalletContext.WalletError.self)
        |> mapToSignal { state -> Signal<WalletContext.PreparedTransfer, WalletContext.WalletError> in
            if !collectibleMode, let error = walletPreviewBalanceError(balance: state.balance.currentValue, requestedAmount: requestedAmount, sendAll: sendAll) {
                return .fail(error)
            }
            return preparation
        }
        |> deliverOnMainQueue).start(next: { [weak self] updatedTransfer in
            guard let self else { return }
            if let revision = revision, revision != self.commentRevision {
                self.discardDisposables.add(self.walletContext.discardPreparedTransfer(updatedTransfer).start())
                return
            }
            let shouldSubmit = submitAfterPreparation || self.preparingForSend
            self.preparingForSend = false
            self.preparedTransferNeedsRefresh = false
            if let previous = self.state.preparedTransfer, previous.id != updatedTransfer.id {
                self.discardDisposables.add(self.walletContext.discardPreparedTransfer(previous).start())
            }
            self.updateState { current in
                var current = current
                current.preparedTransfer = updatedTransfer
                current.displayedFee = updatedTransfer.fee
                return current
            }
            if shouldSubmit {
                self.submitPrepared(updatedTransfer)
            } else {
                self.updateState { current in
                    var current = current
                    current.previewOperation = .ready
                    return current
                }
            }
        }, error: { [weak self] error in
            guard let self else { return }
            if let revision = revision, revision != self.commentRevision {
                return
            }
            self.preparingForSend = false
            self.updateState { current in
                var current = current
                current.previewOperation = .ready
                return current
            }
            self.presentTransferError(error)
        }))
    }

    private func submitPrepared(_ preparedTransfer: WalletContext.PreparedTransfer) {
        updateState { current in
            var current = current
            current.previewOperation = .submitting
            return current
        }
        performSubmit(preparedTransfer)
    }

    private func performSubmit(_ preparedTransfer: WalletContext.PreparedTransfer) {
        let analyticsContext = screen?.analyticsContext ?? Analytics.shared.unresolvedContext()
        let presentation = analyticsContext.beginPresentation()
        defer { withExtendedLifetime(presentation) {} }
        preparedTransferNeedsRefresh = false
        let recipientName = subjectRecipientName
        var session: PasscodeSession? = nil
        if preparedTransfer.commentEncrypted, let current = commentSession, current.isValid {
            session = current
            commentSessionHandedOff = true
        }
        let targetWindow = window
        guard let transferAnimation, subjectCollectible == nil else {
            updateState { current in
                var current = current
                current.previewOperation = .confirmed
                return current
            }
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
            #if arch(arm64)
            let source = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : self.amountHero.takeTransferDiamond()
            #else
            let source: WalletSendTransferAnimationSource? = nil
            #endif
            if !transferAnimation(presentationId, source) {
                source?.diamond.isRenderingEnabled = false
                source?.diamond.removeFromSuperview()
            }
            self.closeModal()
        }
        submitWalletTransferDetached(context: context, environment: environment, walletContext: walletContext, prepared: preparedTransfer, window: targetWindow, recipientName: recipientName, session: session, submitted: { [onSuccess] in
            returnToWallet()
            onSuccess?()
        }, failed: { [weak self] in
            self?.returnToWalletDisposable.set(nil)
            self?.closeModal()
        }, analyticsContext: analyticsContext)
        returnToWalletDisposable.set(analyticsContext.preservingPresentation(walletContext.state
        |> filter { state in
            return state.pendingTransfers.contains(where: { $0.id == preparedTransfer.id }) && state.transactions.items.contains(where: { $0.presentationId == "pending:\(preparedTransfer.id)" && $0.status != .failed })
        }
        |> take(1)
        |> deliverOnMainQueue).start(next: { _ in
            returnToWallet()
        }))
    }

    private func checkForConfirmation() {
        guard isPreview,
              state.previewOperation == .pending || state.previewOperation == .submissionUnknown || state.previewOperation == .confirmed,
              let pendingTransfer = submittedTransfer,
              let walletState = state.walletState else {
            return
        }
        let trackedTransfer = walletState.pendingTransfers.first(where: { $0.id == pendingTransfer.id })
        let transaction = walletState.transactions.items.first(where: { transaction in
            guard !baselineTransactionIds.contains("\(transaction.id):\(transaction.logicalTime)"),
                  transaction.status == .completed,
                  transaction.direction == .outgoing else {
                return false
            }
            if let normalizedHash = pendingTransfer.normalizedHash {
                guard walletTransactionHashesEqual(transaction.externalMessageHash, normalizedHash) else {
                    return false
                }
                if let counterparty = transaction.peer.address,
                   walletTransactionAddressesConflict(counterparty, pendingTransfer.recipient) {
                    return false
                }
            } else {
                guard let counterparty = transaction.peer.address,
                      walletTransactionAddressesEqual(counterparty, pendingTransfer.recipient),
                      walletTransactionComment(transaction.comment) == walletTransactionComment(pendingTransfer.comment),
                      transaction.timestamp >= pendingTransfer.createdAt - 60 else {
                    return false
                }
            }
            if let collectibleAddress = pendingTransfer.collectibleAddress {
                if let transactionCollectible = transaction.collectible {
                    return walletTransactionAddressesEqual(transactionCollectible.address, collectibleAddress)
                }
                if let itemAddress = serverTransactionNftItemAddress(id: transaction.id) {
                    return walletTransactionAddressesEqual(itemAddress, collectibleAddress)
                }
                return true
            }
            return transaction.collectible == nil && transaction.amount == pendingTransfer.amount
        })
        if state.previewOperation == .confirmed {
            if state.transaction == nil, let transaction {
                updateState { current in
                    var current = current
                    current.transaction = transaction
                    return current
                }
            }
            return
        }
        if let trackedTransfer, trackedTransfer.status != .confirmed {
            return
        }
        if trackedTransfer == nil, transaction == nil {
            if state.previewOperation == .submissionUnknown || state.previewOperation == .confirmed {
                return
            }
            submittedTransfer = nil
            preparedTransferNeedsRefresh = true
            updateState { current in
                var current = current
                current.previewOperation = .ready
                return current
            }
            presentTransferError(nil)
            return
        }
        updateState { current in
            var current = current
            current.transaction = transaction ?? current.transaction
            current.previewOperation = .confirmed
            return current
        }
        showSuccessIfNeeded(pendingTransfer.recipient)
    }

    func send() {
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

    func updateComment(_ text: String) {
        guard isPreview else {
            return
        }
        let operation = state.previewOperation
        guard operation == .ready || (operation == .preparing && !preparingForSend) else {
            return
        }
        let filtered = walletCommentInputFilter(text)
        guard state.comment != filtered else {
            return
        }
        updateState { current in
            var current = current
            current.comment = filtered
            return current
        }
        previewCommentUpdated()
    }

    func toggleEncryptComment() {
        guard isPreview, subjectCollectible == nil else {
            return
        }
        guard state.previewOperation == .ready || (state.previewOperation == .preparing && !preparingForSend) else {
            return
        }
        if state.encryptComment || state.isAuthorizingComment {
            invalidateCommentSession()
            updateState { current in
                var current = current
                current.encryptComment = false
                return current
            }
            previewCommentUpdated()
            showCommentPrivacyNotice()
        } else {
            requestCommentSession(forSend: false)
        }
    }

    func copyAddress(_ address: String) {
        walletCopyAddress(address, environment: environment, window: window)
    }

    func openChat(_ peerIdString: String) {
        guard let peerId = Int64(peerIdString) else { return }
        environment.openChat(PeerId(peerId))
    }

    func openWallet() {
        showWallet(context: context, environment: environment, walletContext: walletContext, for: context.window)
    }

    func sendToCounterparty(peerIdText: String, addressText: String) {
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
                if let controller = WalletSendController(context: context, environment: environment, walletContext: walletContext, peer: peer, address: normalized ?? "", transferAnimation: transferAnimation) {
                    showModal(with: controller, for: targetWindow)
                }
            } else if let normalized {
                if let controller = WalletSendController(context: context, environment: environment, walletContext: walletContext, initialAddress: normalized, transferAnimation: transferAnimation) {
                    showModal(with: controller, for: targetWindow)
                }
            }
        }
        guard let peerId = Int64(peerIdText) else {
            openSend(nil)
            return
        }
        actionsDisposable.add((context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: PeerId(peerId)))
        |> deliverOnMainQueue).start(next: { peer in
            openSend(peer?._asPeer())
        }))
    }

    func showFeeInfo() {
        var text = L.wallet.transactionControllerNetworkFeeInfo
        if let transaction = state.transaction, transaction.fee > 0 {
            var feeText = walletGramsUnitText(formatTonAmountText(transaction.fee, maxDecimalPositions: 9))
            if let rate = state.walletState?.fiat.selectedRate, rate.unitsPerGram.isFinite, rate.unitsPerGram > 0 {
                let currency = state.walletState?.fiat.selectedCurrency ?? .usd
                let fiat = formatTonFiatValuePrecise(transaction.fee, rate: rate.unitsPerGram, currencySymbol: currency.symbol)
                if fiat.contains(where: { $0.isNumber && $0 != "0" }) {
                    feeText = fiat
                }
            }
            text += " (\(feeText))"
        }
        text += L.wallet.transactionControllerNetworkFeeGasless(Int(WalletConfiguration.with(appConfiguration: context.appConfiguration).transferGaslessDailyLimit))
        environment.alert(for: window, header: L.wallet.transactionControllerNetworkFeesTitle, info: text)
    }

    func showWhatsGram(fromRow: Bool, originView: NSView?) {
        guard let controller = WalletInfoController(context: context, environment: environment, walletContext: walletContext, mode: .wallet) else {
            return
        }
        let morphSource: (() -> NSView?)? = fromRow ? { [weak originView] in
            (originView as? LoomView)?.interactionView(id: "whats_gram")
        } : nil
        showModal(with: controller, for: window, morphSource: morphSource)
    }
}

@available(macOS 10.15, *)
enum WalletTransactionLoomLibrary {
    struct Built {
        let environment: LoomUIEnvironment
        let libraries: LoomLibraries
        let images: LoomImageSource
        let media: LoomNativeControlFactory
        let layers: LoomHostedLayerFactory?
        let hostTextRegistry: LoomHostText
        let meta: [String: Value]
        let buttonTheme: () -> ModalViewController.Theme
        let onClose: () -> Void
    }

    static func makeModal(_ screen: LoomScreenController, interactions: ModalInteractions?, size: NSSize, subject: WalletTransactionSubject) -> LoomModalController {
        if walletTransactionUsesCollectibleModalHeader(subject) {
            screen.scrollElasticity = .none
            return WalletLoomModalController(screen, modalInteractions: interactions, size: size)
        }
        return WalletTransferLoomModalController(screen, modalInteractions: interactions, size: size)
    }

    static func modalMeta(subject: WalletTransactionSubject) -> [String: Value] {
        let usesGiftReceipt = walletTransactionUsesGiftReceipt(subject)
        let usesCollectibleModalHeader = walletTransactionUsesCollectibleModalHeader(subject)
        let wideCollectible = usesCollectibleModalHeader && !usesGiftReceipt
        let analytics: String
        switch subject {
        case .transaction:
            analytics = AnalyticsScreen.walletTransaction.rawValue
        case .preview:
            analytics = AnalyticsScreen.walletTransferConfirmation.rawValue
        case .collectiblePreview:
            analytics = AnalyticsScreen.walletCollectibleConfirmation.rawValue
        }
        return [
            "width": .int(wideCollectible ? 400 : 360),
            "header": .bool(!usesCollectibleModalHeader),
            "modalBackground": .string(wideCollectible ? "background" : "card"),
            "analytics": .string(analytics),
        ]
    }

    static func buttonTheme(subject: WalletTransactionSubject) -> () -> ModalViewController.Theme {
        let usesGiftReceipt = walletTransactionUsesGiftReceipt(subject)
        return {
            if usesGiftReceipt {
                return .init(accent: walletGramColor(for: theme.colors), listBackground: theme.colors.background)
            }
            return walletModalTheme
        }
    }

    static func record(
        _ state: WalletTransactionLegacyState,
        subject: WalletTransactionSubject,
        origin: WalletTransactionOrigin,
        environment: WalletUIEnvironment,
        previewTimestamp: Int32,
        transferGaslessMinAmount: Int64,
        explorerUrlBase: String,
        myPeer: Peer?,
        myPeerId: PeerId?,
        submittedTransferHash: String?,
        longComment: WalletTransactionLongCommentLoom,
        amountAppearanceRevision: Int = 0
    ) -> Value {
        let isPreview = walletTransactionIsPreview(subject)
        let usesGiftReceipt = walletTransactionUsesGiftReceipt(subject)
        let usesCollectibleModalHeader = walletTransactionUsesCollectibleModalHeader(subject)
        let transaction = walletTransactionDisplay(state, subject: subject, previewTimestamp: previewTimestamp, transferGaslessMinAmount: transferGaslessMinAmount)
        let giftAction = transaction.onchainGiftAction
        let offer = giftAction?.offer
        let heroCollectible = walletTransactionHeroCollectible(state, subject: subject, transaction: transaction)
        let showsAmount = transaction.kind != .keyChange && (offer != nil || (giftAction == nil ? heroCollectible == nil : giftAction == .buy && transaction.amount != 0))
        let showsTransactionDetails = !isPreview || state.previewOperation.isTerminal

        let walletAddress: String?
        if case let .wallet(info) = state.walletState?.phase {
            walletAddress = info.address
        } else {
            walletAddress = nil
        }
        let isSelfTransfer = transaction.isSelfTransfer(walletAddress: walletAddress)
        let displayedDirection: WalletContext.Transaction.Direction
        if offer != nil {
            displayedDirection = transaction.amount == 0 ? .unknown : (transaction.amount > 0 ? .incoming : .outgoing)
        } else if giftAction != nil, transaction.amount == 0 {
            displayedDirection = .unknown
        } else {
            displayedDirection = isSelfTransfer && showsTransactionDetails ? .incoming : transaction.direction
        }

        let fiatCurrency = state.walletState?.fiat.selectedCurrency ?? .usd
        let fiatRate = state.walletState?.fiat.selectedRate
        var fiatText: String? = nil
        if let fiatRate {
            switch transaction.currency {
            case .ton:
                fiatText = formatTonFiatValue(abs(transaction.amount), rate: fiatRate.unitsPerGram, currencySymbol: fiatCurrency.symbol)
            case .usdt:
                fiatText = formatFiatValue(Double(abs(transaction.amount)) / 1_000_000 * fiatRate.unitsPerUsd, currencySymbol: fiatCurrency.symbol)
            }
        }

        let headerTitle: String
        if usesCollectibleModalHeader {
            headerTitle = ""
        } else if case let .transaction(initialTx) = subject, let initialGiftAction = initialTx.onchainGiftAction {
            headerTitle = walletOnchainGiftActionTitle(initialGiftAction, direction: initialTx.direction)
        } else if isPreview {
            headerTitle = L.wallet.transactionControllerConfirmation
        } else {
            headerTitle = L.wallet.transactionControllerTransaction
        }

        let heroCollectibleValue: Value
        if transaction.kind != .keyChange, let collectible = heroCollectible {
            let displaysGift = collectible.nft?.gift != nil || collectible.giftSlug != nil
            let operation = transaction.onchainGiftAction.map { walletTransactionGiftStatus($0, direction: transaction.direction) }
            var subtitle = operation ?? (collectible.kind == .other ? collectible.collectionName : nil)
            if case .telegramGift(true) = transaction.peer {
                subtitle = displayedDirection == .incoming ? L.wallet.transactionRowItemMovedFromProfile : L.wallet.transactionRowItemMovedToProfile
            }
            let collectionURL = usesGiftReceipt ? "" : (collectible.collectionUrl ?? "")
            heroCollectibleValue = .record([
                "name": .string(collectible.name),
                "appearanceRevision": .int(amountAppearanceRevision),
                "gift": .bool(displaysGift),
                "subtitle": .string(subtitle ?? ""),
                "description": .string(collectible.description ?? ""),
                "pill": .bool(usesGiftReceipt),
                "close": .bool(usesCollectibleModalHeader),
                "subtitleTap": .bool(!collectionURL.isEmpty),
                "collectionUrl": .string(collectionURL),
            ])
        } else {
            heroCollectibleValue = .null
        }

        let amountValue: Value
        if showsAmount {
            let isPending = !isPreview && transaction.status == .pending && transaction.collectible == nil
            let isFailed = !isPreview && transaction.status == .failed
            let directionField: String
            switch displayedDirection {
            case .incoming: directionField = "incoming"
            case .outgoing: directionField = "outgoing"
            case .unknown: directionField = "unknown"
            }
            amountValue = .record([
                "fields": .record([
                    "amount": .string(String(abs(transaction.amount))),
                    "direction": .string(directionField),
                    "currency": .string(transaction.currency == .usdt ? "usdt" : "ton"),
                    "fiat": fiatText.map(Value.string) ?? .null,
                    "appearanceRevision": .int(amountAppearanceRevision),
                    "pending": .bool(isPending),
                    "failed": .bool(isFailed),
                    "showsHero": .bool(!usesGiftReceipt),
                ]),
            ])
        } else {
            amountValue = .null
        }

        let isCommentEncrypted = transaction.commentEncrypted && transaction.comment?.isEmpty == false
        let displayedComment = isCommentEncrypted ? state.decryptedComment : walletTransactionComment(transaction.comment)
        let hasEncryptedComment = isCommentEncrypted && state.decryptedComment == nil
        let isTelegramGift: Bool
        if case .telegramGift = transaction.peer {
            isTelegramGift = true
        } else {
            isTelegramGift = false
        }
        let commentBubbleValue: Value
        if showsTransactionDetails, !isTelegramGift, displayedComment != nil || hasEncryptedComment {
            let commentText = displayedComment ?? L.wallet.transactionControllerEncryptedComment
            let isSpoiler = displayedComment == nil
            let incoming = displayedDirection == .incoming
            let modalWidth: CGFloat = usesCollectibleModalHeader && !usesGiftReceipt ? 400 : 360
            commentBubbleValue = .record([
                "text": .string(commentText),
                "incoming": .bool(incoming),
                "isSpoiler": .bool(isSpoiler),
                "isDecrypting": .bool(state.isDecryptingComment),
                "longLayout": isSpoiler ? .null : longComment.record(text: commentText, modalWidth: modalWidth, incoming: incoming),
            ])
        } else {
            commentBubbleValue = .null
        }

        let counterpartyTitle = walletTransactionCounterpartyTitle(isUnfinishedPreview: isPreview && !state.previewOperation.isTerminal, peer: transaction.peer, direction: displayedDirection)
        var feeText: String? = nil
        var feeFiat: String? = nil
        var feeIsFree = false
        var feeIsLoading = false
        let feeDisplay = walletTransactionFeeDisplay(
            isPreview: isPreview,
            displayedFee: state.displayedFee,
            transactionFee: transaction.fee,
            isSelfTransfer: isSelfTransfer,
            isOutgoing: transaction.direction == .outgoing,
            gasless: transaction.gasless,
            isOnchainGift: giftAction != nil
        )
        switch feeDisplay {
        case let .fee(fee):
            feeText = formatTonAmountText(fee, maxDecimalPositions: transaction.onchainGiftAction == nil ? 5 : nil)
            if let fiatRate {
                feeFiat = "~ " + formatTonFiatValuePrecise(fee, rate: fiatRate.unitsPerGram, currencySymbol: fiatCurrency.symbol)
            }
        case .free:
            feeIsFree = true
        case .placeholder:
            feeIsLoading = true
        case .none:
            break
        }

        let counterpartyValue: String?
        var counterpartyPeerId: Int64? = nil
        var counterpartyAddress: String? = nil
        switch transaction.peer {
        case let .user(peer, address, _), let .channel(peer, address, _):
            counterpartyValue = environment.peerTitle(peer._asPeer(), compact: false)
            counterpartyPeerId = peer.id.toInt64()
            counterpartyAddress = address.isEmpty ? nil : address
        case let .address(address, _):
            counterpartyValue = transaction.peer.domain
            counterpartyAddress = address
        case let .onramp(address, _, providerName):
            counterpartyValue = providerName
            counterpartyAddress = address
        case let .telegramGift(ownProfile):
            counterpartyValue = ownProfile ? myPeer.map { environment.peerTitle($0, compact: false) } ?? L.wallet.transactionRowItemTelegram : L.wallet.transactionRowItemTelegram
            counterpartyPeerId = ownProfile ? myPeerId?.toInt64() : nil
        case .unsupported:
            counterpartyValue = nil
        }
        let isSoldLot = giftAction?.isSoldLot(direction: transaction.direction) == true
        if counterpartyAddress == nil, isSoldLot, case let .address(owner) = transaction.collectible?.nft?.gift?.owner, !owner.isEmpty,
           !WalletContext.isSelfTransfer(recipient: owner, walletAddress: walletAddress) {
            counterpartyAddress = owner
        }
        let canSendToPeer: Bool
        switch transaction.peer {
        case .user:
            canSendToPeer = true
        case .address:
            canSendToPeer = transaction.peer.address != nil
        case .channel, .onramp, .telegramGift, .unsupported:
            canSendToPeer = false
        }
        let canSend = !isPreview && transaction.kind != .keyChange && canSendToPeer && displayedDirection != .unknown
        let hasSendAction = canSend && (counterpartyPeerId != nil || counterpartyAddress != nil)
        let avatarIconName: String = {
            if case .telegramGift(true) = transaction.peer, state.accountAvatar != nil {
                return walletTransactionAvatarPrefix + "owner"
            }
            return ""
        }()

        var detailsRows: [Value] = []
        func appendDetailRow(
            id: String,
            label: String,
            value: String,
            isAddress: Bool = false,
            icon: String = "",
            secondaryValue: String = "",
            valueColor: String = "text",
            clickKind: String = "",
            clickArg: String = "",
            actionTitle: String = "",
            actionKind: String = "",
            actionPeerId: String = "",
            actionAddress: String = "",
            isLoading: Bool = false
        ) {
            detailsRows.append(.record([
                "id": .string(id),
                "label": .string(label),
                "value": .string(value),
                "address": .bool(isAddress),
                "tap": .bool(!clickKind.isEmpty),
                "icon": .string(icon),
                "secondary": .string(secondaryValue),
                "valueColor": .string(valueColor),
                "clickKind": .string(clickKind),
                "clickArg": .string(clickArg),
                "action": .string(actionTitle),
                "actionKind": .string(actionKind),
                "actionPeerId": .string(actionPeerId),
                "actionAddress": .string(actionAddress),
                "loading": .bool(isLoading),
            ]))
        }

        let addressTitle = L.wallet.transactionControllerAddress
        func appendAddressRow(id: String, label: String, withSend: Bool) -> Bool {
            guard let address = counterpartyAddress else { return false }
            appendDetailRow(
                id: id,
                label: label,
                value: address,
                isAddress: true,
                clickKind: "copy",
                clickArg: address,
                actionTitle: withSend && hasSendAction ? L.wallet.transactionControllerSend : "",
                actionKind: withSend && hasSendAction ? "send" : "",
                actionPeerId: withSend && hasSendAction ? (counterpartyPeerId.map(String.init) ?? "") : "",
                actionAddress: withSend && hasSendAction ? address : ""
            )
            return true
        }

        let giftOffer = giftAction.flatMap {
            WalletOnchainGiftOfferDetails($0, giftOwner: transaction.collectible?.nft?.gift?.owner, walletAddress: walletAddress)
        }
        switch giftAction {
        case .buy, .list, .delist:
            break
        case let .changePrice(oldPrice, newPrice):
            if let oldPrice {
                appendDetailRow(id: "old_price", label: L.wallet.transactionControllerPreviousPrice, value: formatTonAmountText(oldPrice, maxDecimalPositions: nil), icon: "icon.walletTransactionGram")
            }
            let label = oldPrice == nil ? L.wallet.transactionControllerPrice : L.wallet.transactionControllerNewPrice
            appendDetailRow(id: "new_price", label: label, value: formatTonAmountText(newPrice, maxDecimalPositions: nil), icon: "icon.walletTransactionGram")
        case .offerCreate, .offerAccept, .offerCancel, .offerDecline, .offerExpire:
            if let offer = giftOffer {
                let monetaryRows: [(String, String, Int64?)] = [
                    ("offer_price", L.wallet.transactionControllerPrice, offer.price),
                    ("offer_funded", L.wallet.transactionControllerFundedAmount, offer.fundedAmount),
                    ("offer_service_fee", L.wallet.transactionControllerServiceFee, offer.serviceFee),
                    ("offer_refund", L.wallet.transactionControllerRefund, offer.refundAmount),
                    ("offer_fine", L.wallet.transactionControllerCancellationFine, offer.fine),
                ]
                for (id, label, amount) in monetaryRows {
                    if let amount {
                        appendDetailRow(id: id, label: label, value: formatTonAmountText(amount, maxDecimalPositions: nil), icon: "icon.walletTransactionGram")
                    }
                }
                if let expiresAt = offer.expiresAt {
                    appendDetailRow(id: "offer_expires", label: L.wallet.transactionControllerExpires, value: walletTransactionDateText(expiresAt, environment: environment))
                }
                if let counterparty = offer.counterpartyAddress {
                    appendDetailRow(id: "offer_counterparty", label: offer.counterpartyTitle, value: counterparty, isAddress: true, clickKind: "copy", clickArg: counterparty)
                }
                appendDetailRow(id: "offer_address", label: L.wallet.transactionControllerOfferAddress, value: offer.address, isAddress: true, clickKind: "copy", clickArg: offer.address)
            }
        case nil:
            if let counterpartyValue {
                if let peerId = counterpartyPeerId {
                    appendDetailRow(
                        id: "counterparty",
                        label: counterpartyTitle,
                        value: counterpartyValue,
                        icon: avatarIconName,
                        valueColor: "accent",
                        clickKind: "chat",
                        clickArg: String(peerId),
                        actionTitle: hasSendAction ? L.wallet.transactionControllerSend : "",
                        actionKind: hasSendAction ? "send" : "",
                        actionPeerId: hasSendAction ? String(peerId) : "",
                        actionAddress: hasSendAction ? (counterpartyAddress ?? "") : ""
                    )
                } else {
                    appendDetailRow(
                        id: "counterparty",
                        label: counterpartyTitle,
                        value: counterpartyValue,
                        actionTitle: hasSendAction ? L.wallet.transactionControllerSend : "",
                        actionKind: hasSendAction ? "send" : "",
                        actionPeerId: "",
                        actionAddress: hasSendAction ? (counterpartyAddress ?? "") : ""
                    )
                }
                _ = appendAddressRow(id: "address", label: addressTitle, withSend: false)
            } else if !appendAddressRow(id: "counterparty", label: counterpartyTitle, withSend: true) {
                appendDetailRow(id: "counterparty", label: counterpartyTitle, value: L.wallet.transactionControllerUnknownAddress)
            }
        }

        let feeTitle = giftAction != nil ? L.wallet.transactionControllerNetworkFee : L.wallet.transactionControllerFee
        if feeIsLoading {
            appendDetailRow(id: "fee", label: feeTitle, value: "", isLoading: true)
        } else if feeIsFree || feeText != nil {
            appendDetailRow(
                id: "fee",
                label: feeTitle,
                value: feeText ?? L.wallet.transactionControllerFeeFree,
                icon: "icon.walletTransactionGram",
                secondaryValue: feeFiat ?? "",
                actionTitle: feeIsFree ? "?" : "",
                actionKind: feeIsFree ? "feeInfo" : ""
            )
        }

        if let giftAction, giftAction.offer == nil {
            let roleTitle = isSoldLot ? L.wallet.transactionControllerBuyer : L.wallet.transactionControllerSeller
            if !appendAddressRow(id: "gift_counterparty", label: roleTitle, withSend: false) {
                appendDetailRow(id: "gift_counterparty", label: roleTitle, value: "—")
            }
        }

        appendDetailRow(id: "date", label: L.wallet.transactionControllerDate, value: walletTransactionDateText(transaction.timestamp, environment: environment))

        var explorerUrl = ""
        if let stateTransaction = state.transaction, let url = walletTransactionExplorerUrl(explorerUrl: explorerUrlBase, transaction: stateTransaction) {
            explorerUrl = url
        } else if let hash = submittedTransferHash, let url = walletTransactionExplorerUrl(explorerUrl: explorerUrlBase, hash: hash) {
            explorerUrl = url
        }
        let showsWhatIsGramMenu: Bool
        if let stateTransaction = state.transaction, stateTransaction.currency == .ton, stateTransaction.collectible == nil, !usesGiftReceipt {
            showsWhatIsGramMenu = true
        } else {
            showsWhatIsGramMenu = false
        }

        let primaryButtonTitle: String
        let primaryButtonEnabled: Bool
        if isPreview {
            let canSign: Bool
            if case let .wallet(info) = state.walletState?.phase {
                canSign = info.canSign
            } else {
                canSign = false
            }
            primaryButtonEnabled = (state.previewOperation == .ready && canSign) || state.previewOperation.isTerminal
            if state.previewOperation.isTerminal {
                primaryButtonTitle = L.wallet.transactionControllerOk
            } else {
                switch subject {
                case .collectiblePreview:
                    primaryButtonTitle = L.wallet.transactionControllerSendCollectible
                case let .preview(_, amount, sendAll, _, _):
                    let previewAmount = walletPreviewAmount(preparedAmount: state.preparedTransfer?.amount, amount: amount, sendAll: sendAll, displayedFee: state.displayedFee)
                    primaryButtonTitle = L.wallet.transactionControllerSendAmount(formatGramsText(previewAmount, maxDecimalPositions: 9))
                case .transaction:
                    primaryButtonTitle = L.wallet.transactionControllerOk
                }
            }
        } else {
            primaryButtonEnabled = true
            primaryButtonTitle = origin == .chat ? L.wallet.transactionControllerOpenMyMoney : L.wallet.transactionControllerOk
        }

        let canEdit = state.previewOperation == .ready || state.previewOperation == .preparing
        let wideCollectible = usesCollectibleModalHeader && !usesGiftReceipt

        return .record([
            "ready": .bool(true),
            "isPreview": .bool(isPreview),
            "isTerminal": .bool(state.previewOperation.isTerminal),
            "usesGiftReceipt": .bool(usesGiftReceipt),
            "usesCollectibleModalHeader": .bool(usesCollectibleModalHeader),
            "isKeyChange": .bool(transaction.kind == .keyChange),
            "headerTitle": .string(headerTitle),
            "modalBackground": .string(wideCollectible ? "background" : "card"),
            "contentWidth": .int(wideCollectible ? 400 : 360),
            "showsTopGap": .bool(!usesCollectibleModalHeader),
            "topGapHeight": .int(showsAmount ? 8 : 20),
            "heroCollectible": heroCollectibleValue,
            "showsAmount": .bool(showsAmount),
            "amount": amountValue,
            "commentBubble": commentBubbleValue,
            "detailsGapHeight": .int(giftAction == .buy ? 4 : 16),
            "detailsRows": .list(detailsRows),
            "showsCommentInput": .bool(isPreview && !state.previewOperation.isTerminal),
            "hasCollectible": .bool(transaction.collectible != nil),
            "comment": .string(state.comment),
            "encryptComment": .bool(state.encryptComment),
            "lockEnabled": .bool(canEdit && !state.isAuthorizingComment),
            "lockDescription": .string(walletCommentPrivacyDescription(encrypted: state.encryptComment)),
            "footerGapHeight": .int(usesGiftReceipt ? 18 : 3),
            "showsWhatsGramLink": .bool(!usesGiftReceipt),
            "explorerUrl": .string(explorerUrl),
            "showsWhatIsGramMenu": .bool(showsWhatIsGramMenu),
            "primaryButtonTitle": .string(primaryButtonTitle),
            "primaryButtonEnabled": .bool(primaryButtonEnabled),
            "openWalletOnFinish": .bool(origin == .chat),
        ])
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
        let flow = WalletTransactionLoomFlow(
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
            LoomTelegramLibraries.walletTransaction, LoomTelegramLibraries.wallet, LoomTelegramLibraries.walletAmount,
            LoomTelegramLibraries.walletIntro, LoomTelegramLibraries.walletDetails, LoomTelegramLibraries.walletHero,
        ])
        let collectibleCaptions = WalletTransactionCollectibleCaptions(registry: flow.amountHero.hostTextRegistry)
        flow.collectibleHero.implement(libraries, decorate: collectibleCaptions.apply(to:))
        flow.amountHero.implement(libraries)
        WalletDetailsLoomLibrary.implementPure(libraries)
        flow.intro?.implement(libraries)
        libraries.implementSource("walletTransaction.state") { _, call, update in
            flow.attach(call)
            return flow.subscribe(update)
        }
        libraries.implementAction("walletTransaction.onAppear") { _, call in
            flow.attach(call)
            flow.handleAppear()
        }
        libraries.implementAction("walletTransaction.send") { _, call in
            flow.attach(call)
            flow.send()
        }
        libraries.implementAction("walletTransaction.openWallet") { _, call in
            flow.attach(call)
            flow.openWallet()
        }
        libraries.implement("walletTransaction.filterComment") { args in
            .string(walletCommentInputFilter(args.first?.text ?? ""))
        }
        libraries.implementAction("walletTransaction.updateComment") { args, call in
            flow.attach(call)
            flow.updateComment(args.first?.text ?? "")
        }
        libraries.implementAction("walletTransaction.toggleEncryptComment") { _, call in
            flow.attach(call)
            flow.toggleEncryptComment()
        }
        libraries.implementAction("walletTransaction.decryptComment") { _, call in
            flow.attach(call)
            flow.decryptComment()
        }
        libraries.implementAction("walletTransaction.copyAddress") { args, call in
            flow.attach(call)
            flow.copyAddress(args.first?.text ?? "")
        }
        libraries.implementAction("walletTransaction.openChat") { args, call in
            flow.attach(call)
            flow.openChat(args.first?.text ?? "")
        }
        libraries.implementAction("walletTransaction.sendToCounterparty") { args, call in
            flow.attach(call)
            flow.sendToCounterparty(peerIdText: args.count > 0 ? args[0].text : "", addressText: args.count > 1 ? args[1].text : "")
        }
        libraries.implementAction("walletTransaction.showFeeInfo") { _, call in
            flow.attach(call)
            flow.showFeeInfo()
        }
        libraries.implementAction("walletTransaction.showWhatsGram") { args, call in
            flow.attach(call)
            flow.showWhatsGram(fromRow: args.first?.isTruthy == true, originView: call.origin as? NSView)
        }
        libraries.implementAction("wallet.openUrl") { args, _ in
            environment.openExternalURL(args.first?.text ?? "")
        }
        let amountMedia = flow.amountHero.media
        let collectibleMedia = flow.collectibleHero.media
        let collectibleLayers = flow.collectibleHero.layers
        return Built(
            environment: walletTransactionLoomEnvironment(baseEnvironment),
            libraries: libraries,
            images: flow.images,
            media: { element, send in WalletCommentLockLoomControl.make(element, send) ?? collectibleMedia(element, send) ?? amountMedia(element, send) },
            layers: { element in
                guard element.style.image.hasPrefix("walletHero.statusPill:") else { return collectibleLayers(element) }
                return WalletCollectibleTransactionStatusPill {
                    let tint = flow.collectibleHero.artwork.styleSource.map {
                        theme.contentFilter.apply(NSColor(rgb: UInt32(bitPattern: $0.outer) & 0xffffff))
                    } ?? walletClassicAccent
                    return tint.withMultipliedBrightnessBy(0.8).withAlphaComponent(0.55)
                }
            },
            hostTextRegistry: flow.amountHero.hostTextRegistry,
            meta: modalMeta(subject: subject),
            buttonTheme: buttonTheme(subject: subject),
            onClose: { flow.cleanup() }
        )
    }
}
