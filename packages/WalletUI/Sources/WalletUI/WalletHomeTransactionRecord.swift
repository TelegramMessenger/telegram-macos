import Cocoa
import TGUIKit
import TelegramTheme
import TelegramCore
import Postbox
import Localization
import WalletContext
import CurrencyFormat
import LoomCore
import LoomTelegram
import PeerAvatarHooks
import InputDataUI

let walletHomeModalWidth: CGFloat = 400
let walletHomeRowWidth: CGFloat = walletHomeModalWidth - 40

private let walletHomeLeftInset: CGFloat = 14
private let walletHomeChipMinimumHeight: CGFloat = 44

let walletHomeTransferStars: Value = .list(walletPendingTransferStars.map { star in
    .record(["a": .double(star.angle), "v": .double(star.speed), "s": .double(star.size), "l": .double(star.life), "d": .double(star.delay), "p": .double(star.phase), "t": .int(star.tone)])
})

let walletHomeTransferSheen: Value = {
    func sheenAt(_ tau: Double) -> (x: Double, o: Double) {
        let u = (tau + 0.2).truncatingRemainder(dividingBy: 2.5) / 1.5
        guard u <= 1 else { return (-0.25, 0) }
        return (-0.25 + 1.5 * (0.5 - 0.5 * cos(.pi * u)), sin(.pi * u))
    }
    var taus: [Double] = (0 ..< 52).map { 1.3 * Double($0) / 51 }
    taus += (0 ..< 10).map { 2.3 + 0.2 * Double($0) / 9 }
    var times: [Value] = []
    var positions: [Value] = []
    var opacities: [Value] = []
    for tau in taus {
        let sample: (x: Double, o: Double)
        if tau >= 2.3 && tau < 2.5 {
            let u = (tau - 2.3) / 1.5
            sample = (-0.25 + 1.5 * (0.5 - 0.5 * cos(.pi * u)), sin(.pi * u))
        } else {
            sample = tau == 2.5 ? sheenAt(0) : sheenAt(tau)
        }
        times.append(.double(tau / 2.5))
        positions.append(.double(sample.x))
        opacities.append(.double(sample.o))
    }
    return .record(["times": .list(times), "x": .list(positions), "o": .list(opacities)])
}()

struct WalletPendingTransferGeometry {
    let size: NSSize
    let iconMid: NSPoint
    let amountFrame: NSRect
    let rightInset: CGFloat
}

private func walletHomeMeasured(_ text: NSAttributedString, lines: Int?, width: CGFloat) -> NSSize {
    var layout = WalletPassiveText(text, maximumNumberOfLines: lines)
    layout.measure(width: width)
    return layout.layoutSize
}

private func walletHomeFloorPixel(_ value: CGFloat) -> CGFloat {
    let scale = max(1, System.backingScale)
    return floor(value * scale) / scale
}

private func walletHomeColorSuffix(_ token: String) -> String {
    switch token {
    case "green", "red", "text": return ":" + token
    case "secondary": return ":gray"
    default: return ""
    }
}

@available(macOS 10.15, *)
func walletHomeTransactionRecord(_ transaction: WalletContext.Transaction, elementId: String, walletAddress: String?, environment: WalletUIEnvironment, animation: WalletPendingTransferAnimation? = nil) -> Value {
    let isPending = transaction.status == .pending && transaction.kind != .keyChange && animation == nil
    let isFailed = transaction.status == .failed
    let giftAction = transaction.onchainGiftAction
    let showsGiftPriceChange: Bool
    if case .changePrice = giftAction {
        showsGiftPriceChange = true
    } else {
        showsGiftPriceChange = false
    }
    let offer = giftAction?.offer
    let displayedDirection: WalletContext.Transaction.Direction
    if offer != nil {
        displayedDirection = transaction.amount == 0 ? .unknown : (transaction.amount > 0 ? .incoming : .outgoing)
    } else {
        displayedDirection = transaction.isSelfTransfer(walletAddress: walletAddress) ? .incoming : transaction.direction
    }
    let usesGiftLayout = transaction.kind == .transfer && transaction.status == .completed
        && transaction.collectible?.kind == .gift && (giftAction != nil || displayedDirection != .unknown)
    let itemDirection: WalletContext.Transaction.Direction
    switch giftAction {
    case .buy, .delist:
        itemDirection = .incoming
    case .list, .changePrice(oldPrice: nil, newPrice: _):
        itemDirection = .outgoing
    case .changePrice:
        itemDirection = .unknown
    case .offerCreate, .offerAccept, .offerCancel, .offerDecline, .offerExpire, nil:
        itemDirection = displayedDirection
    }

    let titleText: String
    var titleAddress: String? = nil
    var peerId: PeerId? = nil
    switch transaction.peer {
    case let .user(peer, _, _):
        let displayName = environment.peerTitle(peer._asPeer(), compact: false)
        titleText = displayName.isEmpty ? L.wallet.transactionRowItemTelegramUser : displayName
        peerId = peer.id
    case let .channel(peer, _, _):
        titleText = environment.peerTitle(peer._asPeer(), compact: false)
        peerId = peer.id
    case let .address(address, _):
        if offer != nil, let giftAction {
            titleText = walletOnchainGiftActionTitle(giftAction, direction: transaction.direction)
        } else {
            let addressTitle = walletTransactionAddressTitle(address: address, domain: transaction.peer.domain)
            titleText = addressTitle.title
            titleAddress = addressTitle.chipAddress
        }
    case let .onramp(_, _, providerName):
        titleText = providerName == "MoonPay" ? L.wallet.transactionRowItemCardTopUp : L.wallet.transactionRowItemCryptoTopUp
    case .telegramGift:
        titleText = L.wallet.transactionRowItemTelegram
    case .unsupported:
        if transaction.stakingAction != nil {
            titleText = ""
        } else if offer != nil {
            titleText = giftAction.map { walletOnchainGiftActionTitle($0, direction: transaction.direction) } ?? L.wallet.transactionRowItemUnknownAddress
        } else if usesGiftLayout && giftAction != nil {
            titleText = L.wallet.transactionRowItemOnChainGift
        } else {
            titleText = giftAction.map { walletOnchainGiftActionTitle($0, direction: transaction.direction) } ?? L.wallet.transactionRowItemUnknownAddress
        }
    }

    var subtitleText = ""
    var amountPrefix: String
    var amountColor: String
    switch displayedDirection {
    case .incoming:
        if transaction.stakingAction == nil {
            if transaction.collectible != nil {
                subtitleText = L.wallet.transactionRowItemIncomingCollectible
            } else if case .user = transaction.peer {
                subtitleText = L.wallet.transactionRowItemIncomingTransfer
            } else {
                subtitleText = L.wallet.transactionRowItemDeposit
            }
        }
        amountPrefix = "+"
        switch transaction.currency {
        case .ton: amountColor = "green"
        case .usdt: amountColor = "#0B9696"
        }
    case .outgoing:
        if transaction.stakingAction == nil {
            if transaction.collectible != nil {
                subtitleText = L.wallet.transactionRowItemOutgoingCollectible
            } else if case .user = transaction.peer {
                subtitleText = L.wallet.transactionRowItemOutgoingTransfer
            } else {
                subtitleText = L.wallet.transactionRowItemWithdrawal
            }
        }
        amountPrefix = "–"
        amountColor = "text"
    case .unknown:
        subtitleText = ""
        amountPrefix = ""
        amountColor = "text"
    }
    if case let .onramp(_, _, providerName) = transaction.peer {
        subtitleText = providerName
    }
    if case .telegramGift(true) = transaction.peer {
        switch displayedDirection {
        case .incoming: subtitleText = L.wallet.transactionRowItemMovedFromProfile
        case .outgoing: subtitleText = L.wallet.transactionRowItemMovedToProfile
        case .unknown: break
        }
    }
    if let giftAction {
        subtitleText = showsGiftPriceChange ? walletOnchainGiftActionTitle(giftAction, direction: transaction.direction) : L.wallet.transactionRowItemOnChainGift
        if transaction.amount == 0 {
            amountPrefix = ""
        }
    }
    if transaction.kind == .keyChange {
        subtitleText = L.wallet.transactionRowItemKeyUpdate
        amountPrefix = "–"
        amountColor = "text"
    }
    if isPending {
        amountColor = "secondary"
    }
    if isFailed {
        amountColor = "red"
    }
    let displayedSubtitleText = isFailed ? L.wallet.transactionRowItemFailed : transaction.stakingAction == nil ? subtitleText : ""

    let dateText = walletTransactionDateText(transaction.timestamp, environment: environment)

    let showsGiftCount: Bool
    switch giftAction {
    case .buy, .offerAccept: showsGiftCount = usesGiftLayout
    default: showsGiftCount = false
    }
    let collectibleIncoming = giftAction?.isSoldLot(direction: transaction.direction) != true && giftAction?.movedCollectibleDirection == .incoming
    let leadsWithGrams = showsGiftCount && !collectibleIncoming

    let amountText: String
    let amountIcon: String
    let isRepricing = showsGiftPriceChange && itemDirection == .unknown
    let showsCurrencyAmount = offer != nil || transaction.collectible == nil || (giftAction != nil && (!usesGiftLayout || giftAction == .buy || isRepricing))
    if (transaction.stakingAction != nil && animation == nil) || isRepricing || (showsGiftCount && transaction.amount == 0) {
        amountText = ""
        amountIcon = ""
    } else if !showsCurrencyAmount {
        let direction = usesGiftLayout ? itemDirection : displayedDirection
        amountText = direction == .incoming ? L.wallet.transactionRowItemIncomingItem : L.wallet.transactionRowItemOutgoingItem
        if usesGiftLayout {
            amountColor = direction == .incoming ? "green" : "text"
        } else if direction != .incoming {
            amountColor = "secondary"
        }
        amountIcon = "walletHome:asset:Wallet_TransactionCollectible" + walletHomeColorSuffix(amountColor)
    } else {
        let isKeyChange = transaction.kind == .keyChange
        let absoluteAmount = isKeyChange ? abs(transaction.amount) + transaction.fee : Int64(clamping: transaction.amount.magnitude)
        switch transaction.currency {
        case .ton:
            amountText = amountPrefix + formatTonAmountText(absoluteAmount, maxDecimalPositions: transaction.onchainGiftAction != nil ? nil : (isKeyChange ? 5 : 3))
            amountIcon = isPending ? "walletHome:asset:pendingGram" : "walletHome:asset:Wallet_TransactionGram" + (isFailed ? ":red" : "")
        case .usdt:
            amountText = amountPrefix + formatWalletTokenAmountText(absoluteAmount, decimalDigits: 6, showPlus: false, maxDecimalPositions: 2)
            amountIcon = "walletHome:asset:Wallet_TransactionUsdt" + (isPending ? ":gray" : isFailed ? ":red" : "")
        }
    }
    let amountAttributed = tonAmountAttributedString(amountText, integralFont: .semibold(15), fractionalFont: .semibold(12), color: .black)
    let amountSeparator = amountText.range(of: walletDecimalSeparator)
    let integral = amountSeparator.map { String(amountText[..<$0.lowerBound]) } ?? amountText
    let fraction = amountSeparator.map { String(amountText[$0.lowerBound...]) } ?? ""

    var giftCountText = ""
    var giftCountColor = "text"
    var giftCountIcon = ""
    if showsGiftCount {
        giftCountColor = collectibleIncoming ? "green" : "text"
        giftCountText = collectibleIncoming ? L.wallet.transactionRowItemIncomingItem : L.wallet.transactionRowItemOutgoingItem
        giftCountIcon = "walletHome:asset:Wallet_TransactionCollectible" + walletHomeColorSuffix(giftCountColor)
    }

    var collectibleTitle = ""
    var collectibleSubtitle = ""
    var collectibleImage = ""
    var collectibleSubtitleLines = 1
    if let collectible = transaction.collectible {
        collectibleTitle = collectible.name.isEmpty ? walletTransactionCollectibleKindText(collectible.kind) : collectible.name
        if isRepricing, case let .changePrice(_, newPrice) = giftAction {
            let newValue = formatTonAmountText(newPrice, maxDecimalPositions: nil)
            collectibleSubtitle = L.wallet.transactionRowItemRepricedTo(newValue)
        } else if let giftAction {
            collectibleSubtitle = walletOnchainGiftActionTitle(giftAction, direction: transaction.direction)
        } else if usesGiftLayout {
            if case .telegramGift(true) = transaction.peer {
                collectibleSubtitle = subtitleText
            } else {
                collectibleSubtitle = itemDirection == .incoming ? L.wallet.transactionRowItemReceived : L.wallet.transactionRowItemSent
            }
        } else {
            collectibleSubtitle = walletTransactionCollectibleKindText(collectible.kind)
        }
        collectibleSubtitleLines = showsGiftPriceChange ? 99 : 1
        collectibleImage = (collectible.kind == .gift ? "walletHome:giftArt:" : "walletHome:collectible:") + collectible.address
    }

    let avatar: String
    if transaction.kind == .keyChange {
        avatar = "walletHome:avatar:keyChange"
    } else if case let .onramp(_, _, providerName) = transaction.peer, walletTransactionOnrampImage(providerName: providerName) != nil {
        avatar = "walletHome:avatar:onramp:" + providerName
    } else if let peerId {
        avatar = FeaturePeerAvatars.name(peerId)
    } else {
        let direction: WalletContext.Transaction.Direction = showsGiftCount ? (collectibleIncoming ? .outgoing : .incoming) : (usesGiftLayout ? itemDirection : displayedDirection)
        let suffix = showsGiftCount ? ":exchange" : ""
        switch direction {
        case .incoming: avatar = "walletHome:avatar:incoming" + suffix
        case .outgoing: avatar = "walletHome:avatar:outgoing" + suffix
        case .unknown: avatar = "walletHome:avatar:unknown"
        }
    }

    let hasCollectible = transaction.collectible != nil
    let iconSpacing: CGFloat = hasCollectible ? 1 : 3
    let amountSize = walletHomeMeasured(amountAttributed, lines: 1, width: .greatestFiniteMagnitude)
    let giftCountSize = showsGiftCount ? walletHomeMeasured(.initialize(string: giftCountText, color: .black, font: .semibold(15)), lines: 1, width: .greatestFiniteMagnitude) : .zero
    let amountZone = max(amountSize.width, giftCountSize.width) + iconSpacing + 18
    let textWidth = walletHomeRowWidth - walletHomeLeftInset - 40 - 10 - walletHomeLeftInset
    let titleWidth = max(0, textWidth - amountZone - 12)
    let chipScale = min(walletTransactionAddressTitleScale, titleWidth / walletTransactionAddressTitleContentSize.width)
    let chipMax = max(0, textWidth - (showsGiftCount ? amountZone + 8 : 0))
    let chipSubtitleHeight = hasCollectible ? walletHomeMeasured(.initialize(string: collectibleSubtitle, color: .black, font: usesGiftLayout ? .semibold(13) : .normal(13)), lines: showsGiftPriceChange ? nil : 1, width: max(0, chipMax - 58)).height : 0
    let chipHeight = max(walletHomeChipMinimumHeight, 28 + chipSubtitleHeight)

    let amountSpoken: String
    switch (showsCurrencyAmount && !amountText.isEmpty, transaction.currency) {
    case (true, .ton): amountSpoken = walletTonAccessibilityText(amountText)
    case (true, .usdt): amountSpoken = amountText + " " + L.wallet.transactionAmountRowItemUsdt
    case (false, _): amountSpoken = amountText
    }
    let status = isPending ? L.wallet.transactionRowItemSending : dateText
    var spokenParts: [String]
    if usesGiftLayout {
        let counts = [giftCountText, amountSpoken]
        spokenParts = (leadsWithGrams ? Array(counts.reversed()) : counts) + [collectibleTitle, collectibleSubtitle, status]
    } else {
        spokenParts = [displayedSubtitleText, amountSpoken, collectibleTitle, status]
    }
    let accessibilityValue = spokenParts.filter { !$0.isEmpty }.joined(separator: ", ")

    var fields: [String: Value] = [
        "id": .string(elementId),
        "tx": .string(transaction.presentationId),
        "stakingAction": transaction.stakingAction.map { .int(Int($0.rawValue)) } ?? .null,
        "rawAmount": .int(Int(transaction.amount)),
        "title": .string(titleText),
        "chip": .list(titleAddress.map { walletTransactionAddressTitleGroups($0).map { .string($0) } } ?? []),
        "chipScale": .double(Double(chipScale)),
        "chipMuted": .bool(usesGiftLayout),
        "subtitle": .string(displayedSubtitleText),
        "subtitleLines": .int(showsGiftPriceChange ? 99 : 1),
        "titleWidth": .double(Double(titleWidth)),
        "failed": .bool(isFailed),
        "pending": .bool(isPending),
        "date": .string(dateText),
        "sending": .string(L.wallet.transactionRowItemSending),
        "avatar": .string(avatar),
        "integral": .string(integral),
        "fraction": .string(fraction),
        "amountColor": .string(amountColor),
        "amountIcon": .string(amountIcon),
        "iconSpacing": .double(Double(iconSpacing)),
        "hasGiftCount": .bool(showsGiftCount),
        "giftCount": .string(giftCountText),
        "giftCountColor": .string(giftCountColor),
        "giftCountIcon": .string(giftCountIcon),
        "leadsWithGrams": .bool(leadsWithGrams),
        "gift": .bool(usesGiftLayout),
        "hasCollectible": .bool(hasCollectible),
        "collectibleTitle": .string(collectibleTitle),
        "collectibleSubtitle": .string(collectibleSubtitle),
        "collectibleSubtitleLines": .int(collectibleSubtitleLines),
        "collectibleImage": .string(collectibleImage),
        "chipWidth": .double(Double(chipMax)),
        "chipHeight": .double(Double(chipHeight)),
        "accessibilityLabel": .string(titleText),
        "accessibilityValue": .string(accessibilityValue),
        "fx": .null,
    ]

    if let animation {
        let titleSize = walletHomeMeasured(.initialize(string: titleText, color: .black, font: .medium(.title)), lines: 1, width: titleWidth)
        let measuredSubtitleText = transaction.stakingAction == nil || isFailed ? displayedSubtitleText : L.wallet.stakingDeposit
        let subtitleSize = walletHomeMeasured(.initialize(string: measuredSubtitleText, color: .black, font: .normal(.text)), lines: showsGiftPriceChange ? nil : 1, width: textWidth)
        let dateSize = walletHomeMeasured(.initialize(string: dateText, color: .black, font: .normal(.text)), lines: 1, width: textWidth)
        let titleHeight = transaction.stakingAction == nil ? titleSize.height : max(titleSize.height, walletTransactionAddressTitleContentSize.height * chipScale)
        let height: CGFloat
        if hasCollectible {
            height = 132 + chipHeight - walletHomeChipMinimumHeight
        } else {
            height = max(58, 7 + titleHeight + 2 + subtitleSize.height + 3 + dateSize.height + 7)
        }
        let width = walletHomeRowWidth
        let avatarY = hasCollectible ? 7 : walletHomeFloorPixel((height - 40) / 2)
        let iconX = width - walletHomeLeftInset - 18
        let amountX = iconX - iconSpacing - amountSize.width
        let amountY = 7 + walletHomeFloorPixel((titleSize.height - amountSize.height) / 2)
        let iconY = amountY + walletHomeFloorPixel((amountSize.height - 18) / 2) - 2
        let iconMid = NSMakePoint(iconX + 9, iconY + 9)
        let amountFrame = NSMakeRect(amountX, amountY, amountSize.width, amountSize.height)
        let displayedAmountMidY = 7 + walletHomeFloorPixel((titleHeight - amountSize.height) / 2) + amountSize.height / 2
        let verticalOffset = height / 2 - displayedAmountMidY
        var pending = NSMakePoint(width - walletHomeLeftInset - 18.5, height * 0.5)
        if animation.isCollectible {
            let transform = walletPendingTransferAmountTransform(expansion: 1, width: amountFrame.width, verticalOffset: verticalOffset, isCollectible: true)
            let size = NSMakeSize(amountFrame.width * transform.scale, amountFrame.height * transform.scale)
            let transformed = NSMakeRect(amountFrame.midX - size.width / 2 + transform.translation.x, amountFrame.midY - size.height / 2 + transform.translation.y, size.width, size.height)
            pending = NSMakePoint(transformed.maxX + 2 + (NSImage(named: "Wallet_TransactionCollectibleLarge")?.size.width ?? 0) / 2, transformed.midY)
        }
        animation.geometry = WalletPendingTransferGeometry(size: NSMakeSize(width, height), iconMid: iconMid, amountFrame: amountFrame, rightInset: walletHomeLeftInset)
        #if arch(arm64)
        let moves = true
        #else
        let moves = animation.isCollectible
        #endif
        let fxFields: [String: Value] = [
            "phase": .string(animation.completion == nil ? "pending" : "finishing"),
            "since": .double(animation.since),
            "doneAt": .double(animation.completion ?? 0),
            "flight": .bool(animation.hasFlight),
            "reduced": .bool(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion),
            "moves": .bool(moves),
            "collectible": .bool(animation.isCollectible),
            "w": .double(Double(width)),
            "h": .double(Double(height)),
            "vOff": .double(Double(verticalOffset)),
            "shift": .double(animation.isCollectible ? -19 : -23),
            "iconMidX": .double(Double(iconMid.x)),
            "iconMidY": .double(Double(iconMid.y)),
            "pendingX": .double(Double(pending.x)),
            "pendingY": .double(Double(pending.y)),
            "clockX": .double(Double(walletHomeLeftInset + 40 - 5.5 - 8.5)),
            "clockY": .double(Double(avatarY + 40 - 5.5 - 8.5)),
        ]
        fields["fx"] = .record(fxFields)
    }
    return .record(fields)
}

@available(macOS 10.15, *)
final class WalletHomeTransactionRecordCache {
    private struct Entry {
        let transaction: WalletContext.Transaction
        let walletAddress: String?
        let theme: ObjectIdentifier
        let language: ObjectIdentifier
        let value: Value
    }

    private var entries: [String: Entry] = [:]

    func record(_ transaction: WalletContext.Transaction, elementId: String, walletAddress: String?, environment: WalletUIEnvironment, animation: WalletPendingTransferAnimation?) -> Value {
        guard animation == nil else {
            entries[elementId] = nil
            return walletHomeTransactionRecord(transaction, elementId: elementId, walletAddress: walletAddress, environment: environment, animation: animation)
        }
        let themeId = ObjectIdentifier(theme)
        let language = ObjectIdentifier(appAppearance.language)
        if let entry = entries[elementId], entry.transaction == transaction, entry.walletAddress == walletAddress, entry.theme == themeId, entry.language == language {
            return entry.value
        }
        let value = walletHomeTransactionRecord(transaction, elementId: elementId, walletAddress: walletAddress, environment: environment)
        entries[elementId] = Entry(transaction: transaction, walletAddress: walletAddress, theme: themeId, language: language, value: value)
        return value
    }

    func prune(keeping ids: Set<String>) {
        entries = entries.filter { ids.contains($0.key) }
    }
}
