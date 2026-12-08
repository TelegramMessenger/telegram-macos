import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import InAppSettings
import CurrencyFormat
import ThemeSettings
import TelegramMedia
import TelegramMediaPlayer
import AlertsUI
import AvatarUI
import ChatHistoryModel
import InputDataUI
import LocalAnimations
import Localization
import MessageTextUtils
import MessageUtils
import PremiumUI
import StarsUI
import Strings
import TelegramContext
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import InlineStickerLayer
import SceneEffects
import UniqueGiftBackground

private enum ChatWalletTransferStatus: Equatable {
    case waiting
    case pending
    case completed
    case unavailable
}

private struct ChatWalletTransferWalletState: Equatable {
    let status: ChatWalletTransferStatus
    let operationId: String?
    let transactionHash: Data?
}

func chatWalletTransferTransactionHash(_ value: String?) -> Data? {
    guard let value else {
        return nil
    }
    let parts = value.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
    if parts.count == 2 && UInt64(parts[0]) == nil {
        return nil
    }
    guard let hash = parts.last.flatMap({ Data(base64Encoded: String($0)) }), hash.count == 32 else {
        return nil
    }
    return hash
}

@available(macOS 10.15, *)
private func chatWalletTransferWalletState(_ state: ChatWalletTransferSnapshot, operationId: String?, transactionHash: Data?) -> ChatWalletTransferWalletState? {
    if let transaction = state.transactions.first(where: { transaction in
        guard transaction.isOutgoingTransfer else {
            return false
        }
        return operationId.map { transaction.presentationId == "pending:\($0)" } == true
            || (transactionHash != nil && chatWalletTransferTransactionHash(transaction.transactionHash ?? transaction.id) == transactionHash)
    }) {
        let status: ChatWalletTransferStatus
        switch transaction.status {
        case .pending:
            status = .pending
        case .completed:
            status = .completed
        case .failed:
            status = .unavailable
        }
        return ChatWalletTransferWalletState(
            status: status,
            operationId: operationId ?? (transaction.presentationId.hasPrefix("pending:") ? String(transaction.presentationId.dropFirst("pending:".count)) : nil),
            transactionHash: chatWalletTransferTransactionHash(transaction.transactionHash ?? transaction.id) ?? transactionHash
        )
    }
    if let pending = state.pendingTransfers.first(where: { pending in
        !pending.isCollectible && (pending.id == operationId
            || (transactionHash != nil && chatWalletTransferTransactionHash(pending.transactionHash) == transactionHash))
    }) {
        let status: ChatWalletTransferStatus
        switch pending.status {
        case .broadcasting:
            status = .waiting
        case .pending, .submissionUnknown:
            status = .pending
        case .confirmed:
            status = .completed
        }
        return ChatWalletTransferWalletState(status: status, operationId: pending.id, transactionHash: chatWalletTransferTransactionHash(pending.transactionHash) ?? transactionHash)
    }
    return nil
}

private let chatWalletTransferRibbonSize = NSMakeSize(54.8, 54.8)
private let chatWalletTransferRibbonCenter = NSMakePoint(33.057, 21.744)
private let chatWalletTransferRibbonOverhang: CGFloat = 2

private let chatWalletTransferRibbonPath: CGPath = {
    let path = CGMutablePath()
    path.move(to: NSMakePoint(50.115, 24.659))
    path.addLine(to: NSMakePoint(30.142, 4.686))
    path.addCurve(to: NSMakePoint(26.539, 1.474), control1: NSMakePoint(28.413, 2.957), control2: NSMakePoint(27.548, 2.092))
    path.addCurve(to: NSMakePoint(23.648, 0.276), control1: NSMakePoint(25.644, 0.925), control2: NSMakePoint(24.669, 0.521))
    path.addCurve(to: NSMakePoint(18.828, 0), control1: NSMakePoint(22.497, 0), control2: NSMakePoint(21.274, 0))
    path.addLine(to: NSMakePoint(4.897, 0))
    path.addCurve(to: NSMakePoint(0.701, 0.479), control1: NSMakePoint(2.474, 0), control2: NSMakePoint(1.262, 0))
    path.addCurve(to: NSMakePoint(0.006, 2.157), control1: NSMakePoint(0.214, 0.895), control2: NSMakePoint(-0.044, 1.519))
    path.addCurve(to: NSMakePoint(2.634, 5.463), control1: NSMakePoint(0.064, 2.892), control2: NSMakePoint(0.921, 3.749))
    path.addLine(to: NSMakePoint(49.338, 52.166))
    path.addCurve(to: NSMakePoint(52.644, 54.795), control1: NSMakePoint(51.052, 53.880), control2: NSMakePoint(51.908, 54.737))
    path.addCurve(to: NSMakePoint(54.322, 54.100), control1: NSMakePoint(53.282, 54.845), control2: NSMakePoint(53.906, 54.586))
    path.addCurve(to: NSMakePoint(54.8, 49.904), control1: NSMakePoint(54.8, 53.539), control2: NSMakePoint(54.8, 52.327))
    path.addLine(to: NSMakePoint(54.8, 35.972))
    path.addCurve(to: NSMakePoint(54.525, 31.153), control1: NSMakePoint(54.8, 33.526), control2: NSMakePoint(54.8, 32.303))
    path.addCurve(to: NSMakePoint(53.327, 28.262), control1: NSMakePoint(54.280, 30.132), control2: NSMakePoint(53.876, 29.157))
    path.addCurve(to: NSMakePoint(50.115, 24.659), control1: NSMakePoint(52.709, 27.253), control2: NSMakePoint(51.844, 26.388))
    path.closeSubpath()
    return path
}()

private let chatWalletTransferRibbonImage: CGImage? = generateImage(chatWalletTransferRibbonSize, rotatedContext: { size, ctx in
    ctx.clear(size.bounds)
    ctx.setFillColor(NSColor.white.cgColor)
    ctx.addPath(chatWalletTransferRibbonPath)
    ctx.fillPath()
})

private func chatWalletTransferRibbon(color: NSColor) -> CGImage? {
    return generateGradientTintedImage(image: chatWalletTransferRibbonImage, colors: [color])
}

private func chatWalletTransferRibbonText(_ text: String) -> CGImage? {
    let maxWidth: CGFloat = 52
    var line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont.semibold(11), .foregroundColor: NSColor.white]))
    let width = ceil(CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)))
    if width > maxWidth {
        line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont.semibold(11 * maxWidth / width), .foregroundColor: NSColor.white]))
    }
    let glyphBounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
    return generateImage(chatWalletTransferRibbonSize, rotatedContext: { size, ctx in
        ctx.clear(size.bounds)
        ctx.translateBy(x: chatWalletTransferRibbonCenter.x, y: chatWalletTransferRibbonCenter.y)
        ctx.rotate(by: .pi / 4)
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = NSMakePoint(-glyphBounds.midX, glyphBounds.midY)
        CTLineDraw(line, ctx)
    })
}

private final class ChatWalletTransferBadgeView: View {
    enum Status: Equatable {
        case sending
        case sent
        case received
    }

    private static let clockRadius: CGFloat = 7
    private static let clockInset: CGFloat = 12 + (1 - 1 / System.backingScale)
    private static let clockCenter = NSMakePoint(chatWalletTransferRibbonSize.width - chatWalletTransferRibbonOverhang - clockInset - clockRadius, clockInset + clockRadius + chatWalletTransferRibbonOverhang)
    private static let clockLineWidth: CGFloat = 4 / 3
    private static let clockColor = NSColor.white
    private static let morphRadius: CGFloat = 43
    private static let morphFrameDuration: Double = 1 / 60
    private static let textSlideOffset = NSMakePoint(-14.5 / sqrt(2), 14.5 / sqrt(2))

    private let clockLayer = SimpleLayer()
    private let ringLayer = SimpleShapeLayer()
    private let handsLayer = SimpleLayer()
    private let minuteHandLayer = SimpleShapeLayer()
    private let hourHandLayer = SimpleShapeLayer()
    private let ribbonClipLayer = SimpleLayer()
    private let ribbonMaskLayer = SimpleLayer()
    private let morphLayer = SimpleLayer()
    private let morphMaskLayer = SimpleShapeLayer()
    private let ribbonLayer = SimpleLayer()
    private let tintLayer = SimpleLayer()
    private let glintLayer = SimpleGradientLayer()
    private let textLayer = SimpleLayer()

    private var status: Status?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isEventLess = true

        let clockBounds = NSMakeRect(0, 0, Self.clockRadius * 2, Self.clockRadius * 2)
        let clockMid = NSMakePoint(clockBounds.midX, clockBounds.midY)
        let minutePath = CGMutablePath()
        minutePath.move(to: clockMid)
        minutePath.addLine(to: NSMakePoint(clockMid.x, clockMid.y - 11 / 3))
        let hourPath = CGMutablePath()
        hourPath.move(to: clockMid)
        hourPath.addLine(to: NSMakePoint(clockMid.x + 3, clockMid.y))
        let ringPath = CGPath(ellipseIn: clockBounds.insetBy(dx: Self.clockLineWidth / 2, dy: Self.clockLineWidth / 2), transform: nil)
        let shapes: [(SimpleShapeLayer, CGPath)] = [(ringLayer, ringPath), (minuteHandLayer, minutePath), (hourHandLayer, hourPath)]
        for (shape, path) in shapes {
            shape.frame = clockBounds
            shape.path = path
            shape.fillColor = nil
            shape.strokeColor = Self.clockColor.cgColor
            shape.lineWidth = Self.clockLineWidth
            shape.lineCap = .round
        }
        handsLayer.frame = clockBounds
        handsLayer.addSublayer(minuteHandLayer)
        handsLayer.addSublayer(hourHandLayer)
        clockLayer.frame = clockBounds.offsetBy(dx: Self.clockCenter.x - Self.clockRadius, dy: Self.clockCenter.y - Self.clockRadius)
        clockLayer.addSublayer(ringLayer)
        clockLayer.addSublayer(handsLayer)

        let ribbonBounds = chatWalletTransferRibbonSize.bounds
        ribbonMaskLayer.frame = ribbonBounds
        ribbonMaskLayer.contents = chatWalletTransferRibbonImage
        ribbonClipLayer.frame = ribbonBounds
        ribbonClipLayer.mask = ribbonMaskLayer
        morphMaskLayer.frame = ribbonBounds
        morphMaskLayer.fillRule = .evenOdd
        morphLayer.frame = ribbonBounds
        tintLayer.backgroundColor = Self.clockColor.cgColor
        glintLayer.colors = [NSColor.white.withAlphaComponent(0).cgColor, NSColor.white.withAlphaComponent(0.7).cgColor, NSColor.white.withAlphaComponent(0).cgColor]
        glintLayer.locations = [0, 0.5, 1]
        glintLayer.opacity = 0
        glintLayer.compositingFilter = "plusL"
        for sublayer in [ribbonLayer, tintLayer, glintLayer, textLayer] {
            sublayer.frame = ribbonBounds
            morphLayer.addSublayer(sublayer)
        }
        ribbonClipLayer.addSublayer(morphLayer)

        clockLayer.isHidden = true
        ribbonClipLayer.isHidden = true
        layer?.addSublayer(ribbonClipLayer)
        layer?.addSublayer(clockLayer)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            glintLayer.removeAllAnimations()
            applyStatus()
        } else {
            updateClockAnimation()
        }
    }

    func update(status: Status, animated: Bool) {
        guard self.status != status else {
            return
        }
        let previousStatus = self.status
        self.status = status
        glintLayer.removeAllAnimations()
        if status != .sending {
            ribbonLayer.contents = chatWalletTransferRibbon(color: status == .received ? NSColor(rgb: 0x42b0ff) : NSColor(rgb: 0x00cf00))
            textLayer.contents = chatWalletTransferRibbonText(status == .received ? L.chat.serviceItemRibbonReceived : L.chat.serviceItemRibbonSent)
        }
        if animated, previousStatus == .sending, status == .sent, window != nil {
            removeSentAnimations()
            animateSent()
        } else {
            applyStatus()
        }
    }

    func updateArrival(finish: Double) {
        guard finish >= 0 else {
            ribbonClipLayer.opacity = 0
            return
        }
        let ribbon = ChatWalletTransferArrivalMotion.ribbon(finish: finish)
        let pivot = NSMakePoint(200 - frame.minX, 24 - frame.minY)
        ribbonClipLayer.setAffineTransform(ChatWalletTransferArrivalMotion.ribbonTransform(length: ribbon.length, width: ribbon.width, pivot: pivot, center: ribbonClipLayer.position))
        ribbonClipLayer.opacity = Float(ChatWalletTransferArrivalMotion.ribbonAlpha(length: ribbon.length))
        textLayer.opacity = Float(ChatWalletTransferArrivalMotion.ribbonTextAlpha(length: ribbon.length))
    }

    func resetArrival() {
        glintLayer.removeAllAnimations()
        ribbonClipLayer.setAffineTransform(.identity)
        ribbonClipLayer.opacity = 1
        textLayer.opacity = 1
    }

    func playArrivalGlint() {
        glintLayer.removeAllAnimations()
        animateGlint()
    }

    private func applyStatus() {
        removeSentAnimations()
        clockLayer.isHidden = status != .sending
        ringLayer.isHidden = false
        ribbonClipLayer.isHidden = status == nil || status == .sending
        morphLayer.mask = nil
        tintLayer.opacity = 0
        updateClockAnimation()
    }

    private func removeSentAnimations() {
        let layers: [CALayer] = [morphMaskLayer, handsLayer, tintLayer, textLayer]
        for sublayer in layers {
            sublayer.removeAllAnimations()
        }
    }

    private func updateClockAnimation() {
        let hands: [(SimpleShapeLayer, Double)] = [(minuteHandLayer, 2 / 3), (hourHandLayer, 2)]
        if status == .sending, window != nil {
            for (hand, duration) in hands where hand.animation(forKey: "rotation") == nil {
                let rotation = CABasicAnimation(keyPath: "transform.rotation.z")
                rotation.fromValue = 0
                rotation.toValue = Double.pi * 2
                rotation.duration = duration
                rotation.repeatCount = .infinity
                rotation.timingFunction = CAMediaTimingFunction(name: .linear)
                hand.add(rotation, forKey: "rotation")
            }
        } else {
            for (hand, _) in hands {
                hand.removeAnimation(forKey: "rotation")
            }
        }
    }

    private func animateSent() {
        let frameDuration = Self.morphFrameDuration
        let holeRadius = Self.clockRadius - Self.clockLineWidth
        let paths = (0 ... 11).map { index -> CGPath in
            let radius = Self.clockRadius + (Self.morphRadius - Self.clockRadius) * bezierPoint(0.2, 0.05, 0.8, 1, CGFloat(index) / 11)
            return Self.morphPath(radius: radius, holeRadius: holeRadius * max(0, 1 - CGFloat(index) / 3))
        }

        clockLayer.isHidden = false
        ringLayer.isHidden = true
        ribbonClipLayer.isHidden = false
        morphMaskLayer.path = paths.last
        morphLayer.mask = morphMaskLayer
        tintLayer.opacity = 0

        morphMaskLayer.animateKeyframes(values: paths, duration: 11 * frameDuration, keyPath: "path", timingFunction: .linear)
        handsLayer.animateScale(from: 1, to: 0, duration: 3 * frameDuration, timingFunction: .linear, removeOnCompletion: false)
        textLayer.animatePosition(from: Self.textSlideOffset, to: .zero, duration: 11 * frameDuration, timingFunction: .default, additive: true)
        textLayer.animate(from: NSNumber(value: 0), to: NSNumber(value: 1), keyPath: "opacity", timingFunction: .default, duration: 12 * frameDuration, delay: frameDuration)
        tintLayer.animateAlpha(from: 1, to: 0, duration: 13 * frameDuration, timingFunction: .easeOut, completion: { [weak self] completed in
            if completed {
                self?.applyStatus()
            }
        })
        animateGlint()
    }

    private func animateGlint() {
        let size = chatWalletTransferRibbonSize
        let origin = NSMakePoint(ChatServicePayloads.WalletTransferData.outerInset + ChatServicePayloads.WalletTransferData.cardSize.width - size.width + chatWalletTransferRibbonOverhang, ChatServicePayloads.WalletTransferData.outerInset - chatWalletTransferRibbonOverhang)
        func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
            return NSMakePoint((x - origin.x) / size.width, (y - origin.y) / size.height)
        }
        let delay = 0.6
        let duration = 0.55
        glintLayer.startPoint = point(226, 0)
        glintLayer.endPoint = point(254, 12)
        glintLayer.animate(from: NSValue(point: point(136, 0)), to: NSValue(point: glintLayer.startPoint), keyPath: "startPoint", timingFunction: .linear, duration: duration, delay: delay)
        glintLayer.animate(from: NSValue(point: point(164, 12)), to: NSValue(point: glintLayer.endPoint), keyPath: "endPoint", timingFunction: .linear, duration: duration, delay: delay)

        let frameCount = Int(ceil(duration * 120))
        var values: [NSNumber] = [0]
        var keyTimes: [NSNumber] = [0]
        for index in 0 ... frameCount {
            let progress = Double(index) / Double(frameCount)
            values.append(NSNumber(value: index == frameCount ? 0 : sin(.pi * progress)))
            keyTimes.append(NSNumber(value: (delay + duration * progress) / (delay + duration)))
        }
        let opacity = CAKeyframeAnimation(keyPath: "opacity")
        opacity.values = values
        opacity.keyTimes = keyTimes
        opacity.duration = delay + duration
        opacity.timingFunction = CAMediaTimingFunction(name: .linear)
        glintLayer.add(opacity, forKey: "opacity")
    }

    private static func morphPath(radius: CGFloat, holeRadius: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.addEllipse(in: NSMakeRect(clockCenter.x - radius, clockCenter.y - radius, radius * 2, radius * 2))
        path.addEllipse(in: NSMakeRect(clockCenter.x - holeRadius, clockCenter.y - holeRadius, holeRadius * 2, holeRadius * 2))
        return path
    }
}

@available(macOS 10.15, *)
final class ChatWalletTransferView: Control, MorphHoldObserving {
    private static let bounceKey = "bounce"
    private static let landingKey = "landing"
    private static let flightLandingKey = "flightLanding"

    private var visualEffect: VisualEffect?
    private let cardView: any ChatWalletCardView = ChatHistoryUIHooks.shared.walletHooks.makeCardView(CGRect(origin: .zero, size: ChatServicePayloads.WalletTransferData.cardSize))
    // Morph from the whole transfer view (card + ribbon + background), not just the inner card: holding
    // only the card left the ribbon and background on screen while the card morphed away, and on close the
    // card came back dark under a still-visible ribbon. The snapshot crossfade and the removed modal border
    // absorb the `outerInset` margin, so the card no longer overshoots at the hand-off.
    var morphSourceView: NSView? { return self }
    var isMouseInsideCaption: Bool {
        guard let captionView, let window else { return false }
        return captionView.frame.insetBy(dx: -3, dy: -3).contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }
    private let badgeView = ChatWalletTransferBadgeView(frame: chatWalletTransferRibbonSize.bounds)
    private var captionView: TextView?

    private var walletContext: (any ChatWalletContext)?
    private let walletStateDisposable = MetaDisposable()
    private var isObservingWalletState = false
    private weak var item: (any ChatServiceCardRow)?
    private(set) var messageId: MessageId?
    private(set) var messageStableId: UInt32?
    private(set) var transferOperationId: String?
    private(set) var transferTransactionHash: Data?
    private var transferStatus: ChatWalletTransferStatus?
    private(set) var isIncomingTransfer = false
    private(set) var isAwaitingTransferFlight = false
    private var isPreparedForArrival = false
    private var arrivalDidGlint = false

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(cardView)
        addSubview(badgeView)
        cardView.isEventLess = true
        cardView.onDiamondLanding = { [weak self] power in
            self?.animateDiamondLandingBump(power: power)
        }
        cardView.onArrivalInterrupted = { [weak self] in
            self?.cancelIncomingTransferAnimation()
        }
        scaleOnClick = true
        layer?.cornerRadius = 24
        layer?.masksToBounds = true
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        walletStateDisposable.dispose()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            layer?.removeAnimation(forKey: Self.bounceKey)
            layer?.removeAnimation(forKey: Self.landingKey)
            layer?.removeAnimation(forKey: Self.flightLandingKey)
            cancelIncomingTransferAnimation()
        }
        updateShimmer(animated: false)
        if window != nil {
            updateIncomingTransferVisibility()
        }
    }

    func update(item: any ChatServiceCardRow, data: ChatServicePayloads.WalletTransferData, animated: Bool) {
        cardView.update(amount: data.amount, isIncoming: data.isIncoming, name: data.name, address: data.peerAddress)

        isIncomingTransfer = data.isIncoming

        if let captionLayout = data.captionLayout {
            let current: TextView
            if let view = self.captionView {
                current = view
            } else {
                current = TextView()
                current.userInteractionEnabled = false
                current.isSelectable = false
                current.isEventLess = true
                self.captionView = current
                addSubview(current)
            }
            current.update(captionLayout)
        } else if let view = self.captionView {
            performSubviewRemoval(view, animated: animated)
            self.captionView = nil
        }

        if item.shouldBlurService {
            let current: VisualEffect
            if let view = self.visualEffect {
                current = view
            } else {
                current = VisualEffect(frame: bounds)
                self.visualEffect = current
                addSubview(current, positioned: .below, relativeTo: self.subviews.first)
            }
            current.bgColor = item.presentation.blurServiceColor
            current.layer?.opacity = item.presentation.colors.isDark ? 0.6 : 1.0
            self.backgroundColor = .clear
        } else {
            if let view = self.visualEffect {
                performSubviewRemoval(view, animated: animated)
                self.visualEffect = nil
            }
            self.backgroundColor = item.serviceBackgroundColor
        }

        let walletContext = ChatHistoryUIHooks.shared.walletHooks.walletContext(item.context)
        let stableId = item.message?.stableId
        let isSameMessage = stableId != nil && self.messageStableId == stableId && self.walletContext === walletContext
        if !isSameMessage {
            cancelIncomingTransferAnimation()
        }
        self.item = item
        self.messageId = item.message?.id
        self.messageStableId = stableId
        updateWalletSubscription(walletContext: walletContext, data: data, isSameMessage: isSameMessage)
        setAwaitingTransferFlight(!data.isIncoming && item.chatInteraction.walletTransferAnimation?.isAwaitingFlight(self) == true)
        updateIncomingTransferVisibility()

        needsLayout = true
    }

    private func updateWalletSubscription(walletContext: (any ChatWalletContext)?, data: ChatServicePayloads.WalletTransferData, isSameMessage: Bool) {
        if !isSameMessage {
            walletStateDisposable.set(nil)
            isObservingWalletState = false
            transferOperationId = nil
            transferTransactionHash = nil
            transferStatus = nil
            layer?.removeAnimation(forKey: Self.bounceKey)
            layer?.removeAnimation(forKey: Self.landingKey)
            layer?.removeAnimation(forKey: Self.flightLandingKey)
            isAwaitingTransferFlight = false
            badgeView.isHidden = false
            cardView.updateShimmer(visible: false, repeating: true, animated: false, completion: nil)
            cardView.resetTransferState()
        }
        if self.walletContext !== walletContext {
            walletStateDisposable.set(nil)
            isObservingWalletState = false
            self.walletContext = walletContext
        }

        if data.isIncoming {
            updateTransferStatus(.completed, animated: false)
            return
        }
        transferOperationId = data.operationId ?? transferOperationId
        transferTransactionHash = chatWalletTransferTransactionHash(data.pendingTransactionId)
            ?? chatWalletTransferTransactionHash(data.transactionId)
            ?? transferTransactionHash
        applyWalletState(walletContext.flatMap {
            chatWalletTransferWalletState($0.chatTransferSnapshot, operationId: transferOperationId, transactionHash: transferTransactionHash)
        }, animated: isSameMessage)

        guard !isObservingWalletState, transferStatus != .completed, let walletContext else {
            return
        }
        isObservingWalletState = true
        walletStateDisposable.set((walletContext.chatTransferState
        |> deliverOnMainQueue).start(next: { [weak self] state in
            guard let self, self.transferStatus != .completed else {
                return
            }
            self.applyWalletState(
                chatWalletTransferWalletState(state, operationId: self.transferOperationId, transactionHash: self.transferTransactionHash),
                animated: true
            )
        }))
    }

    private func applyWalletState(_ state: ChatWalletTransferWalletState?, animated: Bool) {
        if let state {
            transferOperationId = state.operationId ?? transferOperationId
            transferTransactionHash = state.transactionHash ?? transferTransactionHash
            updateTransferStatus(state.status, animated: animated)
        } else if transferStatus == .pending || transferStatus == .unavailable {
            updateTransferStatus(.unavailable, animated: animated)
        } else {
            updateTransferStatus(transferOperationId == nil ? .completed : .waiting, animated: animated)
        }
    }

    private func updateTransferStatus(_ status: ChatWalletTransferStatus, animated: Bool) {
        guard transferStatus != .completed else {
            return
        }
        let previousStatus = transferStatus
        transferStatus = status
        updateTransferAppearance(previousStatus: previousStatus, animated: animated)
    }

    private func updateTransferAppearance(previousStatus: ChatWalletTransferStatus?, animated: Bool) {
        let status = transferStatus
        if isPreparedForArrival {
            return
        }
        if isAwaitingTransferFlight {
            updateShimmer(animated: false)
            return
        }
        if previousStatus == status {
            if status == .pending {
                updateShimmer(animated: false)
            }
            return
        }
        updateShimmer(animated: animated && previousStatus != nil)
        let badgeStatus = self.badgeStatus
        cardView.updateTransferState(isSending: badgeStatus == .sending, isPending: status == .pending, animateCompletion: !isIncomingTransfer && status == .completed && previousStatus != nil && animated && window != nil)
        let animateSent = status == .completed && previousStatus != nil && animated && window != nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        badgeView.update(status: badgeStatus, animated: animateSent)
        if animateSent {
            animateSentBounce()
        }
    }

    private var badgeStatus: ChatWalletTransferBadgeView.Status {
        if isIncomingTransfer {
            return .received
        } else if transferStatus == .completed {
            return .sent
        } else {
            return .sending
        }
    }

    func setAwaitingTransferFlight(_ awaiting: Bool, animated: Bool = false) {
        guard isAwaitingTransferFlight != awaiting else {
            return
        }
        isAwaitingTransferFlight = awaiting
        cardView.setAwaitingTransferFlight(awaiting, animated: animated)
        if awaiting {
            layer?.removeAnimation(forKey: Self.flightLandingKey)
            badgeView.isHidden = true
            updateShimmer(animated: false)
        } else {
            badgeView.isHidden = false
            updateTransferAppearance(previousStatus: nil, animated: false)
            if animated {
                badgeView.layer?.animateAlpha(from: 0, to: 1, duration: 0.15)
            }
        }
    }

    func transferDiamondTarget(in view: NSView) -> (center: NSPoint, width: CGFloat)? {
        guard window != nil else {
            return nil
        }
        return cardView.transferDiamondTarget(in: view)
    }

    func acceptTransferDiamond(_ diamond: InteractiveDiamondView) {
        isAwaitingTransferFlight = false
        cardView.acceptTransferDiamond(diamond)
        badgeView.isHidden = false
        updateTransferAppearance(previousStatus: .pending, animated: true)
        animateTransferFlightLanding()
    }

    func morphHoldDidChange(_ isHeld: Bool) {
        cardView.setCovered(isHeld)
    }

    private func animateTransferFlightLanding() {
        guard window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            return
        }
        let center = NSMakePoint(frame.width / 2, frame.height / 2)
        let duration = ChatWalletTransferFlightMotion.landingDuration
        let frameCount = Int(duration * 120)
        let landing = CAKeyframeAnimation(keyPath: "transform")
        landing.values = (0 ... frameCount).map { index -> NSValue in
            let impact = ChatWalletTransferFlightMotion.landing(at: duration * Double(index) / Double(frameCount), isLast: index == frameCount)
            var transform = CATransform3DMakeTranslation(center.x, center.y + impact.offset, 0)
            transform = CATransform3DScale(transform, impact.scale, impact.scale, 1)
            transform = CATransform3DTranslate(transform, -center.x, -center.y, 0)
            return NSValue(caTransform3D: transform)
        }
        landing.duration = duration
        landing.timingFunction = CAMediaTimingFunction(name: .linear)
        layer?.add(landing, forKey: Self.flightLandingKey)
    }

    var canPlayIncomingTransferAnimation: Bool {
        guard isIncomingTransfer, let window, window.isKeyWindow, NSApp.isActive, frame.width > 0, let item, let table = item.chatHistory else {
            return false
        }
        return NSLocationInRange(item.index, table.visibleRows()) && !cardView.isDiamondExpanded
    }

    func updateIncomingTransferVisibility() {
        guard let item, let message = item.message, isIncomingTransfer, frame.width > 0, let animation = item.chatInteraction.walletTransferAnimation else {
            return
        }
        var state = animation.arrivalState(message.id)
        if state == nil, canPlayIncomingTransferAnimation {
            animation.requestArrival(message)
            state = animation.arrivalState(message.id)
        }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            finishIncomingTransferAnimation()
            return
        }
        switch state {
        case let .queued(rise):
            prepareIncomingTransferAnimation(rise: rise)
        case let .playing(startTime, rise):
            prepareIncomingTransferAnimation(rise: rise)
            updateIncomingTransferAnimation(startTime: startTime, rise: rise, at: CACurrentMediaTime())
        case .finished:
            finishIncomingTransferAnimation()
        case nil:
            if let rise = animation.arrivalRise(message), !cardView.isDiamondExpanded {
                prepareIncomingTransferAnimation(rise: rise)
            } else {
                finishIncomingTransferAnimation()
            }
        }
    }

    private func prepareIncomingTransferAnimation(rise: Bool) {
        guard !isPreparedForArrival else {
            return
        }
        isPreparedForArrival = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        superview?.layer?.masksToBounds = false
        superview?.layer?.zPosition = 1
        layer?.removeAnimation(forKey: Self.bounceKey)
        layer?.removeAnimation(forKey: Self.landingKey)
        cardView.prepareIncomingTransferAnimation()
        badgeView.updateArrival(finish: -1)
        layer?.opacity = rise ? 0 : 1
        CATransaction.commit()
    }

    @discardableResult
    func updateIncomingTransferAnimation(startTime: CFTimeInterval, rise: Bool, at timestamp: CFTimeInterval) -> Double? {
        guard canPlayIncomingTransferAnimation else {
            return nil
        }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            cancelIncomingTransferAnimation()
            return nil
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer {
            CATransaction.commit()
        }
        prepareIncomingTransferAnimation(rise: rise)
        let finish = cardView.updateIncomingTransferAnimation(startTime: startTime, at: timestamp)
        let motion = ChatWalletTransferArrivalMotion.card(time: max(0, timestamp - startTime), finish: finish, rise: rise, height: frame.height)
        layer?.opacity = Float(motion.opacity)
        let center = NSMakePoint(frame.width / 2, frame.height / 2)
        var transform = CATransform3DMakeTranslation(center.x, center.y + motion.offset, 0)
        transform = CATransform3DScale(transform, motion.scale, motion.scale, 1)
        transform = CATransform3DTranslate(transform, -center.x, -center.y, 0)
        layer?.transform = transform
        badgeView.updateArrival(finish: finish)
        if finish >= ChatWalletTransferArrivalMotion.glintDelay && !arrivalDidGlint {
            arrivalDidGlint = true
            badgeView.playArrivalGlint()
        }
        return finish
    }

    private func cancelIncomingTransferAnimation() {
        guard isPreparedForArrival, let messageId else {
            return
        }
        item?.chatInteraction.walletTransferAnimation?.cancelArrival(messageId)
        finishIncomingTransferAnimation()
    }

    func finishIncomingTransferAnimation() {
        guard isPreparedForArrival else {
            return
        }
        isPreparedForArrival = false
        arrivalDidGlint = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cardView.finishIncomingTransferAnimation()
        layer?.opacity = 1
        layer?.transform = CATransform3DIdentity
        superview?.layer?.masksToBounds = true
        superview?.layer?.zPosition = 0
        badgeView.resetArrival()
        updateShimmer(animated: false)
        CATransaction.commit()
    }

    private func updateShimmer(animated: Bool) {
        let visible = !isAwaitingTransferFlight && transferStatus == .pending && window != nil
        cardView.updateShimmer(visible: visible, repeating: true, animated: animated && window != nil, completion: nil)
    }

    private func animateSentBounce() {
        let center = NSMakePoint(frame.width / 2, frame.height / 2)
        let duration = 1.2
        let frameCount = Int(duration * 120)
        let bounce = CAKeyframeAnimation(keyPath: "transform")
        bounce.values = (0 ... frameCount).map { index -> NSValue in
            let time = duration * Double(index) / Double(frameCount)
            let offset = index == frameCount ? 0 : -sin(2 * Double.pi * 2 * time) * exp(-time / 0.25)
            let scale = CGFloat(1 + 0.045 * offset)
            var transform = CATransform3DMakeTranslation(center.x, center.y, 0)
            transform = CATransform3DScale(transform, scale, scale, 1)
            transform = CATransform3DTranslate(transform, -center.x, -center.y, 0)
            return NSValue(caTransform3D: transform)
        }
        bounce.duration = duration
        bounce.timingFunction = CAMediaTimingFunction(name: .linear)
        layer?.add(bounce, forKey: Self.bounceKey)
    }

    private func animateDiamondLandingBump(power: CGFloat) {
        guard window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            return
        }
        let center = NSMakePoint(frame.width / 2, frame.height / 2)
        let duration = 1.0
        let frameCount = Int(duration * 120)
        let bump = CAKeyframeAnimation(keyPath: "transform")
        bump.values = (0 ... frameCount).map { index -> NSValue in
            let time = duration * Double(index) / Double(frameCount)
            let bounce = index == frameCount ? 0 : sin(2 * Double.pi * 2.4 * time) * exp(-time / 0.2)
            let scale = 1 - 0.05 * power * CGFloat(bounce)
            var transform = CATransform3DMakeTranslation(center.x, center.y, 0)
            transform = CATransform3DScale(transform, scale, scale, 1)
            transform = CATransform3DTranslate(transform, -center.x, -center.y, 0)
            return NSValue(caTransform3D: transform)
        }
        bump.duration = duration
        bump.timingFunction = CAMediaTimingFunction(name: .linear)
        bump.isAdditive = true
        layer?.add(bump, forKey: Self.landingKey)
    }

    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        typealias Metrics = ChatServicePayloads.WalletTransferData
        if let visualEffect {
            transition.updateFrame(view: visualEffect, frame: size.bounds)
        }
        let cardFrame = CGRect(origin: CGPoint(x: Metrics.outerInset, y: Metrics.outerInset), size: Metrics.cardSize)
        transition.updateFrame(view: cardView, frame: cardFrame)
        let ribbonSize = chatWalletTransferRibbonSize
        transition.updateFrame(view: badgeView, frame: CGRect(origin: CGPoint(x: cardFrame.maxX - ribbonSize.width + chatWalletTransferRibbonOverhang, y: cardFrame.minY - chatWalletTransferRibbonOverhang), size: ribbonSize))
        if let captionView {
            let captionOrigin = CGPoint(
                x: floorToScreenPixels(backingScaleFactor, (size.width - captionView.frame.width) / 2),
                y: cardFrame.maxY + Metrics.captionSpacing
            )
            transition.updateFrame(view: captionView, frame: CGRect(origin: captionOrigin, size: captionView.frame.size))
        }
    }

    override func layout() {
        super.layout()
        updateLayout(size: frame.size, transition: .immediate)
    }
}
