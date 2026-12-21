import InlineStickerLayer
import ChatCore
import Cocoa
import HostedRows
import LoomAppKit; import FoundationUtils; import Colors
import Postbox
import SwiftSignalKit
import TelegramMediaPlayer
import InputDataUI
import InputTextView
import LoomCore
import LoomUI
import Localization
import Strings
import TelegramContext
import TelegramTheme
import TelegramUtils
import SceneEffects

private enum ChatWalletTransferStatus: String {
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

@available(macOS 10.15, *)
public final class ChatWalletTransferSurface {
    private struct BadgeState: Equatable {
        var status = ""
        var morph = 0
        var glint = 0
        var arrival: Double = 0
        var hidden = false
        var fade = 0

        var value: Value {
            .record(["status": .string(status), "morph": .int(morph), "glint": .int(glint), "arrival": .double(arrival),
                     "hidden": .bool(hidden), "fade": .int(fade)])
        }
    }

    private struct MotionState: Equatable {
        var kind = ""
        var serial = 0
        var landing = 0
        var power: Double = 0

        var value: Value {
            .record(["kind": .string(kind), "serial": .int(serial), "landing": .int(landing), "power": .double(power)])
        }
    }

    private static let environment = LoomUIEnvironment {
        LoomUIContext(theme: theme.colors.isDark ? .dark : .light, localize: { translate(key: $0, []) })
    }
    private let screen: LoomEmbeddedScreen
    private let registry: LoomHostText
    private let card: Card
    private var badge = BadgeState() {
        didSet { if badge != oldValue { view.runtime.set("badge", badge.value) } }
    }
    private var motion = MotionState() {
        didSet { if motion != oldValue { view.runtime.set("motion", motion.value) } }
    }
    private var caption: TelegramTextLayout?
    private var captionPalette: Int?
    private var scale: CGFloat = 0
    private var layoutSize: CGSize?

    public var view: LoomView { screen.view }
    public var openTransfer: ((Bool) -> Void)?
    private var window: NSWindow? { view.window }
    private var layer: CALayer? { view.layer }
    private var frame: CGRect { view.frame }
    private var cardView: any ChatWalletCardView { card.cardView }

    private final class Card: LoomNativeControl {
        let cardView: any ChatWalletCardView = ChatHistoryUIHooks.shared.walletHooks.makeCardView(
            CGRect(origin: .zero, size: ChatServicePayloads.WalletTransferData.cardSize)
        )

        var view: NSView { cardView.slot.view }
        var followsAncestorOpacity: Bool { true }
        var followsAncestorMotion: Bool { true }
        var followsAncestorTransforms: Bool { true }

        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    private var walletContext: (any ChatWalletContext)?
    private let walletStateDisposable = MetaDisposable()
    private var isObservingWalletState = false
    private weak var item: (any ChatServiceCardRow)?
    private(set) var messageId: MessageId?
    private(set) var messageStableId: UInt32?
    private(set) var transferOperationId: String?
    private(set) var transferTransactionHash: Data?
    private var transferStatus: ChatWalletTransferStatus?
    public private(set) var isIncomingTransfer = false
    private(set) var isAwaitingTransferFlight = false
    private var isPreparedForArrival = false
    private var arrivalDidGlint = false

    public init?(frame: CGRect) {
        let card = Card()
        let registry = LoomHostText(limit: 1, keepsTextForRegistration: true)
        guard let screen = LoomEmbeddedScreen(
            .bundled(id: "chat.wallet.transfer.presentation", bundle: .module),
            environment: Self.environment, account: nil, frame: frame, media: { element, _ in
                element.style.image == "wallet.card" ? card : nil
            }, automaticallyUpdatesAppearance: false, prefetchImages: false, rendersInitially: false,
            hostTextRegistry: registry
        ) else { return nil }
        self.card = card
        self.registry = registry
        self.screen = screen
        view.onWindowChange = { [weak self] change in
            switch change {
            case .attachment:
                self?.windowChanged()
            case .backingProperties:
                self?.updateScale()
            }
        }
        view.passesThroughNonInteractive = true
        screen.onEvent = { [weak self] name, arguments in
            if name == "openTransfer" { self?.openTransfer?(arguments.first?.isTruthy == true) }
        }
        cardView.onDiamondLanding = { [weak self] power in
            self?.animateDiamondLandingBump(power: power)
        }
        cardView.onArrivalInterrupted = { [weak self] in
            self?.cancelIncomingTransferAnimation()
        }
        updateSize(frame.size)
        updateScale()
    }

    deinit {
        walletStateDisposable.dispose()
    }

    private func windowChanged() {
        updateScale()
        if window == nil {
            stopBadgeAnimations()
            stopCardMotion()
            cancelIncomingTransferAnimation()
        }
        updateShimmer(animated: false)
        if window != nil {
            updateIncomingTransferVisibility()
        }
    }

    public func updateSize(_ size: CGSize) {
        guard layoutSize != size else { return }
        layoutSize = size
        if view.frame.size != size { view.setFrameSize(size) }
        view.runtime.set("size", .list([.double(size.width), .double(size.height)]))
    }

    public func setSelecting(_ selecting: Bool) {
        view.runtime.set("selecting", .bool(selecting))
    }

    private func updateScale() {
        let scale = window?.backingScaleFactor ?? System.backingScale
        guard self.scale != scale else { return }
        self.scale = scale
        view.runtime.set("scale", .double(scale))
    }

    public func update(item: any ChatServiceCardRow, data: ChatServicePayloads.WalletTransferData, animated _: Bool) {
        cardView.update(amount: data.amount, isIncoming: data.isIncoming, name: data.name, address: data.peerAddress)

        isIncomingTransfer = data.isIncoming

        screen.presentationOverride = item.presentation
        updateCaption(data.captionLayout)
        typealias Metrics = ChatServicePayloads.WalletTransferData
        view.runtime.set("card", .record([
            "service": item.servicePill, "dark": .bool(item.presentation.colors.isDark),
            "encrypted": .bool(data.hasEncryptedComment),
            "label": .string((item as? HostedRowItem)?.accessibilityLabel ?? ""),
            "inset": .double(Metrics.outerInset),
            "cardWidth": .double(Metrics.cardSize.width), "cardHeight": .double(Metrics.cardSize.height),
            "captionSpacing": .double(Metrics.captionSpacing)
        ]))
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

        view.updateNow()
    }

    private func updateCaption(_ layout: TelegramTextLayout?) {
        let palette = view.theme.identity
        guard caption !== layout || captionPalette != palette else { return }
        caption = layout
        captionPalette = palette
        let result: Value
        if let layout, let host = ChatPlainLabel.hostLayout(layout) {
            let text = layout.value
            let generation = registry.register("wallet-caption", host.withPaletteIdentity(palette))
            result = .record([
                "width": .double(layout.layoutSize.width), "height": .double(layout.layoutSize.height),
                "spans": LoomHostText.spans(id: "wallet-caption", generation: generation, text: text.string),
                "spoken": .string(String.spokenLabel(text.spoken))
            ])
        } else {
            registry.unregister("wallet-caption")
            result = .null
        }
        view.runtime.set("caption", result)
    }

    private func updateWalletSubscription(walletContext: (any ChatWalletContext)?, data: ChatServicePayloads.WalletTransferData, isSameMessage: Bool) {
        if !isSameMessage {
            walletStateDisposable.set(nil)
            isObservingWalletState = false
            transferOperationId = nil
            transferTransactionHash = nil
            transferStatus = nil
            stopCardMotion()
            isAwaitingTransferFlight = false
            badge.hidden = false
            cardView.updateShimmer(visible: false, repeating: true, animated: false, completion: nil)
            cardView.resetTransferState()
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
        }
        let status = ChatWalletTransferPresentation.resolve("status", [
            transferStatus.map { .string($0.rawValue) } ?? .null,
            state.map { .string($0.status.rawValue) } ?? .null,
            .bool(transferOperationId != nil)
        ])?.asString.flatMap(ChatWalletTransferStatus.init(rawValue:))
        if let status { updateTransferStatus(status, animated: animated) }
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
        guard let plan = ChatWalletTransferPresentation.record("appearance", [.record([
            "status": transferStatus.map { .string($0.rawValue) } ?? .null,
            "previous": previousStatus.map { .string($0.rawValue) } ?? .null,
            "arriving": .bool(isPreparedForArrival),
            "awaiting": .bool(isAwaitingTransferFlight),
            "visible": .bool(window != nil),
            "animated": .bool(animated),
            "incoming": .bool(isIncomingTransfer),
            "reducedMotion": .bool(Platform.current.accessibility.reduceMotion)
        ])]) else { return }

        if case let .record(shimmer)? = plan["shimmer"] { applyShimmer(shimmer) }
        guard plan["apply"]?.isTruthy == true,
              let badgeStatus = plan["badge"]?.asString else { return }
        cardView.updateTransferState(isSending: badgeStatus == "sending", isPending: plan["pending"]?.isTruthy == true,
                                     animateCompletion: plan["animateCard"]?.isTruthy == true)
        let animateBadge = plan["animateBadge"]?.isTruthy == true
        updateBadge(status: badgeStatus, animated: animateBadge)
        if animateBadge { animateSentBounce() }
    }

    func setAwaitingTransferFlight(_ awaiting: Bool, animated: Bool = false) {
        guard isAwaitingTransferFlight != awaiting else {
            return
        }
        isAwaitingTransferFlight = awaiting
        cardView.setAwaitingTransferFlight(awaiting, animated: animated)
        if awaiting {
            if motion.kind == "flight" { motion.kind = "" }
            badge.hidden = true
            updateShimmer(animated: false)
        } else {
            badge.hidden = false
            updateTransferAppearance(previousStatus: nil, animated: false)
            if animated {
                badge.fade += 1
            }
        }
    }

    func transferDiamondTarget(in view: NSView) -> (center: NSPoint, width: CGFloat)? {
        guard let window, view.window === window, card.view.window === window, let target = cardView.transferDiamondTarget() else { return nil }
        let left = view.convert(target.left, from: nil), right = view.convert(target.right, from: nil)
        return (view.convert(target.center, from: nil), hypot(right.x - left.x, right.y - left.y))
    }

    func acceptTransferDiamond(_ diamond: InteractiveDiamondView) {
        isAwaitingTransferFlight = false
        cardView.acceptTransferDiamond(LoomViewSlot(diamond.slot.view, owner: diamond))
        badge.hidden = false
        updateTransferAppearance(previousStatus: .pending, animated: true)
        animateTransferFlightLanding()
    }

    public var morphRegion: ModalMorphRegion? {
        guard window != nil else { return nil }
        return ModalMorphRegion(view: view, rect: view.bounds, cornerRadius: ChatWalletTransferPresentation.cornerRadius,
                                onHold: { [weak self] held in self?.setHeld(held) })
    }

    private func setHeld(_ held: Bool) {
        cardView.setCovered(held)
        view.runtime.set("held", .bool(held))
        view.updateNow()
    }

    private func animateTransferFlightLanding() {
        guard window != nil, !Platform.current.accessibility.reduceMotion else {
            return
        }
        var next = motion
        next.kind = "flight"
        next.serial += 1
        motion = next
    }

    var canPlayIncomingTransferAnimation: Bool {
        guard isIncomingTransfer, let window, window.isKeyWindow, Platform.current.application.isActive, frame.width > 0, let item, let table = item.chatHistory else {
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
        if Platform.current.accessibility.reduceMotion {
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
        view.superview?.layer?.masksToBounds = false
        view.superview?.layer?.zPosition = 1
        stopCardMotion()
        cardView.prepareIncomingTransferAnimation()
        badge.arrival = -1
        layer?.opacity = rise ? 0 : 1
        CATransaction.commit()
    }

    @discardableResult
    func updateIncomingTransferAnimation(startTime: CFTimeInterval, rise: Bool, at timestamp: CFTimeInterval) -> Double? {
        guard canPlayIncomingTransferAnimation else {
            return nil
        }
        if Platform.current.accessibility.reduceMotion {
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
        layer?.transform = Self.cardTransform(center: center, offset: motion.offset, scale: motion.scale)
        if finish >= 0, badge.arrival <= 0 {
            badge.arrival = timestamp - finish
        }
        if finish >= ChatWalletTransferArrivalMotion.glintDelay && !arrivalDidGlint {
            arrivalDidGlint = true
            badge.glint += 1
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
        view.superview?.layer?.masksToBounds = true
        view.superview?.layer?.zPosition = 0
        var next = badge
        next.arrival = 0
        next.glint = 0
        badge = next
        updateShimmer(animated: false)
        CATransaction.commit()
    }

    private func updateShimmer(animated: Bool) {
        guard let plan = ChatWalletTransferPresentation.record("shimmer", [
            transferStatus.map { .string($0.rawValue) } ?? .null, .bool(isAwaitingTransferFlight),
            .bool(window != nil), .bool(animated)
        ]) else { return }
        applyShimmer(plan)
    }

    private func applyShimmer(_ plan: LoomRecord) {
        cardView.updateShimmer(visible: plan["visible"]?.isTruthy == true, repeating: true,
                               animated: plan["animated"]?.isTruthy == true, completion: nil)
    }

    private func animateSentBounce() {
        var next = motion
        next.kind = "bounce"
        next.serial += 1
        motion = next
    }

    private func animateDiamondLandingBump(power: CGFloat) {
        guard window != nil, !Platform.current.accessibility.reduceMotion else {
            return
        }
        var next = motion
        next.power = Double(power)
        next.landing += 1
        motion = next
    }

    private func stopCardMotion() {
        guard motion.kind != "" || motion.landing != 0 else { return }
        var next = motion
        next.kind = ""
        next.landing = 0
        motion = next
    }

    private func stopBadgeAnimations() {
        guard badge.morph != 0 || badge.glint != 0 else { return }
        var next = badge
        next.morph = 0
        next.glint = 0
        badge = next
    }

    private func updateBadge(status: String, animated: Bool) {
        guard badge.status != status,
              let plan = ChatWalletTransferPresentation.record("badge", [
                .string(status), badge.status.isEmpty ? .null : .string(badge.status), .bool(animated), .bool(window != nil)
              ]) else { return }
        var next = badge
        next.status = status
        if plan["morph"]?.isTruthy == true {
            next.morph += 1
            next.glint += 1
        } else {
            next.morph = 0
            next.glint = 0
        }
        badge = next
    }

    private static func cardTransform(center: CGPoint, offset: CGFloat, scale: CGFloat) -> CATransform3D {
        let translation = CATransform3DMakeTranslation(center.x, center.y + offset, 0)
        let scaled = CATransform3DScale(translation, scale, scale, 1)
        return CATransform3DTranslate(scaled, -center.x, -center.y, 0)
    }


}

private enum ChatWalletTransferPresentation {
    private static let document = try? LoomScreenSource.bundled(id: "chat.wallet.transfer.presentation", bundle: .module).bundledDocument()
    static let cornerRadius = CGFloat(document?.meta["walletCornerRadius"]?.asFiniteDouble ?? 24)

    static func resolve(_ handler: String, _ arguments: [Value]) -> Value? {
        guard let document else { return nil }
        let runtime = LoomRuntime(document: document, environment: Language(), trust: .app)
        guard runtime.handle(handler, arguments) else { return nil }
        return runtime.value(of: "output")
    }

    static func record(_ handler: String, _ arguments: [Value]) -> LoomRecord? {
        guard case let .record(record)? = resolve(handler, arguments) else { return nil }
        return record
    }

    private final class Language: LoomEnvironment {
        func localized(_ key: String) -> String { translate(key: key, []) }
    }
}
