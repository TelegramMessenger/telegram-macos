import Cocoa
import CurrencyFormat
import AlertsUI
import GeneralRows
import InputDataUI
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramTheme
import TelegramUtils
import TGUIKit

public enum StarGiftOnchainOfferDecision {
    case accept
    case decline
    case cancel
}

public struct StarGiftOnchainOfferCard {
    public static let artworkSize: CGFloat = 116
    public static let artworkStickerSize: CGFloat = 100
    public static let artworkCornerRadius: CGFloat = 16

    public let offer: StarGiftOnchainOffer
    public let messageId: MessageId
    private let replyMessageId: MessageId?

    public var originalMessageId: MessageId? {
        guard !offer.flags.intersection([.accepted, .declined, .expired, .cancelled]).isEmpty,
              let replyMessageId, replyMessageId.peerId == messageId.peerId,
              replyMessageId.namespace == messageId.namespace, replyMessageId.id > 0,
              replyMessageId != messageId else {
            return nil
        }
        return replyMessageId
    }

    public init?(message: Message) {
        let peerId = message.id.peerId
        guard message.id.namespace == Namespaces.Message.Cloud, message.id.id > 0,
              peerId.namespace == Namespaces.Peer.CloudUser, peerId.id._internalGetInt64Value() == 777000,
              message.author?.id == peerId, message.flags.contains(.Incoming), message.forwardInfo == nil else {
            return nil
        }
        guard let offer = message.media.compactMap({ media -> StarGiftOnchainOffer? in
            guard let action = media as? TelegramMediaAction, case let .starGiftOnchainOffer(offer) = action.action else {
                return nil
            }
            return offer
        }).first else {
            return nil
        }
        self.offer = offer
        self.messageId = message.id
        self.replyMessageId = message.attributes.lazy.compactMap { ($0 as? ReplyMessageAttribute)?.messageId }.first
    }

    public func allows(_ decision: StarGiftOnchainOfferDecision, at timestamp: Int32) -> Bool {
        return replyMessageId == nil && starGiftOnchainOfferAllows(decision, flags: offer.flags, expiresAt: offer.expiresAt, timestamp: timestamp)
    }
}

func starGiftOnchainOfferAllows(_ decision: StarGiftOnchainOfferDecision, flags: StarGiftOnchainOffer.Flags, expiresAt: Int32, timestamp: Int32) -> Bool {
    guard expiresAt > timestamp, flags.intersection([.accepted, .declined, .cancelled, .expired, .settled, .cancelling, .accepting]).isEmpty else {
        return false
    }
    switch decision {
    case .accept, .decline:
        return !flags.contains(.buyer)
    case .cancel:
        return flags.contains(.buyer)
    }
}

func starGiftOnchainOfferStatus(_ offer: StarGiftOnchainOffer, timestamp: Int32) -> String {
    let flags = offer.flags
    if flags.contains(.accepted) {
        if flags.contains(.buyer) {
            return strings().starGiftOnchainOfferGiftPurchased
        }
        return strings().starGiftOnchainOfferOfferAccepted
    }
    if flags.contains(.declined) {
        return flags.contains(.buyer) ? strings().chatServiceOfferRejected : strings().starGiftOnchainOfferOfferDeclined
    }
    if flags.contains(.cancelled) {
        return strings().starGiftOnchainOfferOfferWithdrawn
    }
    if flags.contains(.expired) {
        return strings().chatServiceOfferExpired
    }
    if flags.contains(.settled) {
        return strings().starGiftOnchainOfferAwaitingGiftDelivery
    }
    if flags.contains(.accepting) {
        return strings().walletUIIntegrationAwaitOnchainConfirmation
    }
    if flags.contains(.cancelling) {
        return strings().starGiftOnchainOfferCancellationProcessing
    }
    if offer.expiresAt <= timestamp {
        return strings().starGiftOnchainOfferAwaitingExpiryConfirmation
    }
    let remaining = Int(offer.expiresAt) - Int(timestamp)
    let countdown = String(format: "%02d:%02d:%02d", remaining / 3600, (remaining / 60) % 60, remaining % 60)
    return strings().starGiftOnchainOfferOfferExpiresIn(countdown)
}

public func starGiftOnchainOfferDetails(_ offer: StarGiftOnchainOffer, timestamp: Int32) -> String {
    var details = [starGiftOnchainOfferStatus(offer, timestamp: timestamp)]
    if !offer.flags.intersection([.cancelled, .declined, .expired]).isEmpty {
        if let refund = offer.buyerRefund {
            details.append(strings().starGiftOnchainOfferBuyerRefund(walletGramsUnitText(formatTonAmountText(refund, maxDecimalPositions: nil))))
        }
        if let fine = offer.fine {
            details.append(strings().starGiftOnchainOfferCancellationFee(walletGramsUnitText(formatTonAmountText(fine, maxDecimalPositions: nil))))
        }
    }
    return details.joined(separator: "\n")
}

public func starGiftOnchainPlatformFee(_ grossAmount: Int64, basisPoints: Int32) -> Int64 {
    let rate = Int64(min(10_000, max(0, basisPoints)))
    return grossAmount / 10_000 * rate + grossAmount % 10_000 * rate / 10_000
}

public func starGiftOnchainOfferFiatEstimate(_ amount: Int64, context: any AccountContextProtocol) -> String? {
    let rate = context.appConfiguration.getGeneralValueDouble("ton_usd_rate", orElse: 0)
    guard rate.isFinite, rate > 0, (Double(amount) / 1_000_000_000 * rate).isFinite else { return nil }
    return formatTonFiatValue(amount, rate: rate, currencySymbol: "$", maxDecimalPositions: 0)
}

private let offerAmountId = InputDataIdentifier("onchain_offer_amount")
private let offerDurationId = InputDataIdentifier("onchain_offer_duration")
let starGiftOnchainOfferDurations: [Int32] = [21600, 43200, 86400, 129600, 172800, 259200]

private let starGiftOnchainOfferDefaultMinimum: Int64 = 1_000_000_000
private let starGiftOnchainOfferMaximum: Int64 = 1_000_000_000_000_000

func starGiftOnchainOfferMinimum(_ giftMinimum: Int64?) -> Int64 {
    let minimum = max(starGiftOnchainOfferDefaultMinimum, giftMinimum ?? 0)
    guard minimum < starGiftOnchainOfferMaximum else {
        return minimum
    }
    let step: Int64 = 100_000_000
    return (minimum + step - 1) / step * step
}

func starGiftOnchainOfferAmount(_ text: String, minimum: Int64 = starGiftOnchainOfferDefaultMinimum) -> Int64? {
    guard let amount = fragmentGiftPriceNanotons(text), amount >= minimum, amount <= starGiftOnchainOfferMaximum else {
        return nil
    }
    return amount
}

private final class OnchainOfferAmountLabel: View {
    private let prefixView = TextView()
    private let diamondView = ImageView()
    private let valueView = TextView()
    private let nextView = ImageView()

    required init(frame: NSRect) {
        super.init(frame: frame)
        isEventLess = true
        for view in [prefixView, valueView] {
            view.isEventLess = true
            view.isAccessibilityDecorative = true
            addSubview(view)
        }
        for view in [diamondView, nextView] {
            view.isEventLess = true
            view.isAccessibilityDecorative = true
            addSubview(view)
        }
        prefixView.isSelectable = false
        valueView.isSelectable = false
        diamondView.contentGravity = .resizeAspect
        nextView.contentGravity = .resizeAspect
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(prefix: String, value: String, diamond: CGImage?, color: NSColor, showsNext: Bool = false) {
        let prefixLayout = TextViewLayout(.initialize(string: prefix, color: color, font: showsNext ? .normal(.text) : .medium(.title)), maximumNumberOfLines: 1)
        let valueFont = NSFont.medium(showsNext ? .text : .title)
        let valueText = NSMutableAttributedString(string: value, attributes: [.font: valueFont, .foregroundColor: color])
        if showsNext, let separator = value.range(of: walletDecimalSeparator) {
            let fraction = NSRange(separator.lowerBound..<value.endIndex, in: value)
            valueText.addAttribute(.font, value: NSFont.medium(valueFont.pointSize * 2 / 3), range: fraction)
        }
        let valueLayout = TextViewLayout(valueText, maximumNumberOfLines: 1)
        prefixLayout.measure(width: .greatestFiniteMagnitude)
        valueLayout.measure(width: .greatestFiniteMagnitude)
        prefixView.update(prefixLayout)
        valueView.update(valueLayout)
        diamondView.image = diamond
        diamondView.isHidden = diamond == nil
        nextView.image = showsNext ? theme.icons.generalNext : nil
        nextView.isHidden = !showsNext
        setFrameSize(NSMakeSize(prefixView.frame.width + (diamond == nil ? 5 : 25) + valueView.frame.width + (showsNext ? 12 : 0), 18))
        prefixView.centerY(x: 0)
        diamondView.setFrameSize(NSMakeSize(16, 16))
        diamondView.centerY(x: prefixView.frame.maxX + 5)
        valueView.centerY(x: prefixView.frame.maxX + (diamond == nil ? 5 : 25))
        nextView.setFrameSize(NSMakeSize(9, 9))
        nextView.centerY(x: valueView.frame.maxX + 3)
    }
}

public struct StarGiftOnchainOfferFundingForm {
    public let close: () -> Void
    public let reopen: () -> Void
    public let isCurrent: () -> Bool
    public let finishPreparation: () -> Void
}

public func StarGiftOnchainOfferController(
    context: any AccountContextProtocol, window: Window, gift: StarGift.UniqueGift,
    initialAmount: String = "", initialDuration: Int32 = 172800,
    submit: @escaping (_ amount: Int64, _ duration: Int32, _ fundingForm: StarGiftOnchainOfferFundingForm?) -> Void
) -> InputDataModalController {
    let duration = ValuePromise<Int32>(initialDuration, ignoreRepeated: true)
    let input = ValuePromise<String>(initialAmount, ignoreRepeated: true)
    let balance = ValuePromise<Int64?>(nil, ignoreRepeated: true)
    let title = strings().starGiftNftOfferToBuy
    let amountTitle = strings().starGiftOnchainOfferGramsToOffer
    let balanceTitle = strings().starGiftOnchainOfferBalance
    let explanation = strings().starGiftOnchainOfferOfferAmountExplanation
    let durationHelp = strings().starGiftOnchainOfferOfferDurationHelp
    let minimum = starGiftOnchainOfferMinimum(gift.minOfferNanotons)
    let minimumText = formatTonAmountText(minimum, maxDecimalPositions: nil)
    let maximumText = formatTonAmountText(starGiftOnchainOfferMaximum, maxDecimalPositions: nil)
    let limits = strings().starGiftOnchainOfferOfferAmountLimits(minimumText, maximumText)
    let validAmount: (String) -> Int64? = { starGiftOnchainOfferAmount($0, minimum: minimum) }
    let depositTitle = strings().walletSendControllerDepositFunds
    let offerTitle = strings().starGiftOfferOfferLabel
    let icon = NSImage(named: "Wallet_TransactionGram")
    let diamond = icon?.precomposed()
    let buttonDiamond: CGImage? = icon.map { $0.precomposed(.white) }.flatMap { body in
        guard let highlight = NSImage(named: "Wallet_TransactionGramHighlight")?.precomposed() else { return body }
        return generateImage(NSMakeSize(18, 18), contextGenerator: { size, context in
            context.clear(size.bounds)
            context.draw(body, in: size.bounds)
            context.setBlendMode(.destinationOut)
            context.draw(highlight, in: size.bounds)
        })
    }
    let actions = DisposableSet()
    let balancePositionObserver = MetaDisposable()
    actions.add(balancePositionObserver)
    if let walletBalance = StarsHooks.shared.onchainGiftOfferBalance?(context) {
        actions.add((walletBalance |> deliverOnMainQueue).start(next: balance.set))
    }
    var currentText = initialAmount
    var selectedDuration = initialDuration
    var currentBalance: Int64?
    var closeForm: () -> Void = {}
    var updateOfferButton: () -> Void = {}
    var closed = false
    var preparing = false
    let prepare: (Int64) -> Void = { amount in
        guard !closed, !preparing else { return }
        let draftAmount = currentText
        let draftDuration = selectedDuration
        preparing = true
        updateOfferButton()
        var handedOff = false
        let form = StarGiftOnchainOfferFundingForm(close: {
            guard !handedOff else { return }
            handedOff = true
            closeForm()
        }, reopen: { [weak window] in
            guard handedOff, let window, window.isVisible else { return }
            handedOff = false
            let controller = StarGiftOnchainOfferController(context: context, window: window, gift: gift,
                                                            initialAmount: draftAmount, initialDuration: draftDuration, submit: submit)
            showModal(with: controller, for: window)
        }, isCurrent: {
            return handedOff || (!closed && validAmount(currentText) == amount && selectedDuration == draftDuration)
        }, finishPreparation: {
            preparing = false
            updateOfferButton()
        })
        submit(amount, draftDuration, form)
    }
    let signal = combineLatest(duration.get(), input.get(), balance.get()) |> deliverOnMainQueue
    let controller = InputDataController(dataSignal: signal |> map { selected, text, balance in
        let amount = validAmount(text)
        let fiat = amount.flatMap { starGiftOnchainOfferFiatEstimate($0, context: context) }
        let options = starGiftOnchainOfferDurations.map { value in
            ContextMenuItem(strings().timerHoursOther(Int(value) / 3600), handler: { duration.set(value) }, state: value == selected ? .on : nil)
        }
        let help: GeneralRowTextType
        let helpColor: NSColor
        if let balance, let amount, amount > balance {
            help = .markdown(strings().starGiftOnchainOfferInsufficientFunds(depositTitle), linkHandler: { _ in prepare(amount) })
            helpColor = theme.colors.redUI
        } else if !text.isEmpty && amount == nil {
            help = .plain(limits)
            helpColor = theme.colors.redUI
        } else {
            let text = NSMutableAttributedString(string: explanation, attributes: [.font: NSFont.normal(11.5), .foregroundColor: theme.colors.listGrayText])
            text.append(.initialize(string: "\(gift.title) #\(gift.number).", color: theme.colors.listGrayText, font: .medium(11.5)))
            let feeExplanation = " The offer amount includes the service fee." //TODOLANG
            text.append(.initialize(string: feeExplanation, color: theme.colors.listGrayText, font: .normal(11.5)))
            if let amount {
                let proceeds = amount - starGiftOnchainPlatformFee(amount, basisPoints: gift.feeBps ?? 200)
                let formatted = walletGramsUnitText(formatTonAmountText(proceeds, maxDecimalPositions: nil))
                let ownerReceives = "\nThe owner will receive \(formatted)." //TODOLANG
                text.append(.initialize(string: ownerReceives, color: theme.colors.listGrayText, font: .normal(11.5)))
            }
            help = .attributed(text)
            helpColor = theme.colors.listGrayText
        }
        return InputDataSignalValue(entries: [
            .sectionId(0, type: .customModern(14)),
            .desc(sectionId: 1, index: 0, text: .plain(amountTitle.uppercased()), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)),
            .input(sectionId: 1, index: 1, value: .string(text), error: nil, identifier: offerAmountId, mode: .plain,
                   data: .init(viewType: .singleItem, trailingText: fiat, allowsReplacementText: FragmentGiftPriceLimits.allowsReplacementText),
                   placeholder: .init(icon: diamond, centersIconVertically: true), inputPlaceholder: amountTitle, filter: { $0 }, limit: 17),
            .desc(sectionId: 1, index: 2, text: help, data: .init(color: helpColor, viewType: .textBottomItem)),
            .sectionId(1, type: .customModern(16)),
            .general(sectionId: 2, index: 0, value: .none, error: nil, identifier: offerDurationId,
                     data: .init(name: strings().starGiftOfferDuration, color: theme.colors.text,
                                 type: .contextSelector(strings().timerHoursOther(Int(selected) / 3600), options), viewType: .singleItem)),
            .desc(sectionId: 2, index: 3, text: .plain(durationHelp), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem)),
            .sectionId(2, type: .customModern(10)),
        ])
    }, title: title)
    controller.autoInputAction = true
    controller.analyticsScreen = .giftsOffer
    controller.updateDatas = { values in
        input.set(values[offerAmountId]?.stringValue ?? "")
        return .none
    }
    let interactions = ModalInteractions(acceptTitle: title, accept: { [weak controller] in
        controller?.validateInputValues()
    }, height: 68, singleButton: true)
    let modal = InputDataModalController(controller, modalInteractions: interactions, size: NSMakeSize(360, 0))
    closeForm = { [weak modal] in modal?.close(animationType: .noneDelayed(duration: 0)) }
    controller.leftModalHeader = ModalHeaderData(image: theme.icons.modalClose, handler: { [weak modal] in modal?.close() })

    let balanceButton = ImageButton()
    let balanceLabel = OnchainOfferAmountLabel(frame: .zero)
    balanceButton.addSubview(balanceLabel)
    balanceButton.setGlassEffect(forceAppearance: theme.colors.isDark ? .forceDark : .forceLight)
    balanceButton.set(handler: { _ in
        if let amount = validAmount(currentText), let currentBalance, amount > currentBalance {
            prepare(amount)
        } else if !preparing {
            StarsHooks.shared.depositForOnchainGiftOffer?(context, context.window, 0)
        }
    }, for: .Click)
    balanceButton.isHidden = true
    let positionBalance = { [weak modal] in
        guard let frame = modal?.modal?.containerView.frame, let parent = balanceButton.superview else { return }
        let y = parent.isFlipped ? frame.minY - balanceButton.frame.height - 6 : frame.maxY + 6
        balanceButton.setFrameOrigin(NSMakePoint(round(frame.midX - balanceButton.frame.width / 2), y))
    }
    controller.didAppear = { [weak modal] _ in
        guard let container = modal?.modal?.containerView, let parent = container.superview else { return }
        parent.addSubview(balanceButton, positioned: .above, relativeTo: container)
        container.postsFrameChangedNotifications = true
        let observer = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: container, queue: .main) { _ in positionBalance() }
        balancePositionObserver.set(ActionDisposable { NotificationCenter.default.removeObserver(observer) })
        positionBalance()
    }
    controller.willDisappear = { _ in
        closed = true
        balancePositionObserver.set(nil)
        balanceButton.removeFromSuperview()
    }

    let offerLabel = OnchainOfferAmountLabel(frame: .zero)
    updateOfferButton = { [weak interactions] in
        let amount = validAmount(currentText)
        let enabled = !preparing && (amount.map { $0 <= (currentBalance ?? Int64.max) } ?? false)
        interactions?.updateDone { button in
            if preparing {
                let preparingTitle = "Preparing…" //TODOLANG
                button.set(text: preparingTitle, for: .Normal)
                button.setAccessibilityLabel(preparingTitle)
                offerLabel.isHidden = true
            } else if let amount {
                button.set(text: "", for: .Normal)
                button.setAccessibilityLabel("\(offerTitle) \(formatGramsText(amount, maxDecimalPositions: 9))")
                if offerLabel.superview !== button {
                    button.addSubview(offerLabel)
                    offerLabel.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
                }
                offerLabel.update(prefix: offerTitle, value: formatTonAmountText(amount, maxDecimalPositions: nil), diamond: buttonDiamond, color: .white)
                offerLabel.center()
                offerLabel.alphaValue = enabled ? 1 : 0.45
                offerLabel.isHidden = false
            } else {
                button.set(text: title, for: .Normal)
                button.setAccessibilityLabel(title)
                offerLabel.isHidden = true
            }
            button.isEnabled = enabled
        }
    }
    actions.add(signal.start(next: { selected, text, balance in
        selectedDuration = selected
        if balance != currentBalance {
            balanceButton.isHidden = balance == nil
            if let balance {
                balanceLabel.update(prefix: balanceTitle, value: formatTonAmountText(balance), diamond: diamond, color: theme.colors.text, showsNext: true)
                balanceButton.setFrameSize(NSMakeSize(balanceLabel.frame.width + 16, 24))
                balanceLabel.center()
                balanceButton.setAccessibilityLabel("\(balanceTitle) \(formatGramsText(balance, maxDecimalPositions: 2))")
                positionBalance()
            }
        }
        currentBalance = balance
        currentText = text
        updateOfferButton()
    }))
    controller.afterTransaction = { _ in updateOfferButton() }
    controller.onDeinit = { actions.dispose() }
    controller.validateData = { values in
        guard let text = values[offerAmountId]?.stringValue, let amount = validAmount(text) else {
            return .fail(.fields([offerAmountId: .shake]))
        }
        currentText = text
        prepare(amount)
        return .none
    }
    return modal
}
