import Foundation; import ChatWalletTransferMotion
import ChatCore
import PlatformServices; import FoundationUtils
import LoomUI
import Postbox
import TelegramTheme

public protocol ChatWalletTransferDiamond: AnyObject {
    var slot: LoomLayerSlot { get }
    var isRenderingEnabled: Bool { get set }
    func fly(width: CGFloat, rotationSpeed: Float, isDark: Bool, matchesCard: Bool)
}

@available(macOS 10.15, *)
public struct ChatWalletTransferFlightSource {
    public let diamond: any ChatWalletTransferDiamond
    public let window: PlatformWindow
    public let center: CGPoint
    public let width: CGFloat

    public init(diamond: any ChatWalletTransferDiamond, window: PlatformWindow, center: CGPoint, width: CGFloat) {
        self.diamond = diamond
        self.window = window
        self.center = center
        self.width = width
    }
}

@available(macOS 10.15, *)
public struct ChatWalletSendHandlers {
    public let transferAnimationWillStart: ((String) -> Void)?
    public let transferAnimation: ((String, ChatWalletTransferFlightSource?) -> Bool)?
    public let completed: () -> Void

    public init(transferAnimationWillStart: ((String) -> Void)?, transferAnimation: ((String, ChatWalletTransferFlightSource?) -> Bool)?, completed: @escaping () -> Void) {
        self.transferAnimationWillStart = transferAnimationWillStart
        self.transferAnimation = transferAnimation
        self.completed = completed
    }
}

@available(macOS 10.15, *)
public final class ChatWalletTransferAnimation {
    private static let dismissal = LoomKeyframePlayer(bundled: "chat.wallet.transfer.presentation", bundle: .module)
    private let findTransferViews: (PlatformHost, Bool) -> [ChatWalletTransferSurface]
    enum ArrivalState {
        case queued(rise: Bool)
        case playing(startTime: TimeInterval, rise: Bool)
        case finished
    }

    private final class Arrival {
        let id: MessageId
        let index: MessageIndex
        let rise: Bool
        var startTime: TimeInterval?
        weak var target: ChatWalletTransferSurface?

        init(id: MessageId, index: MessageIndex, rise: Bool) {
            self.id = id
            self.index = index
            self.rise = rise
        }
    }

    private final class Flight {
        let id: String
        let operationId: String
        var source: ChatWalletTransferFlightSource?
        var overlay: LoomPresentationHost?
        var createdAt: TimeInterval
        var startedAt: TimeInterval?
        var stableId: UInt32?
        var transactionHash: Data?
        weak var target: ChatWalletTransferSurface?

        init(id: String) {
            self.id = id
            self.operationId = String(id.dropFirst("pending:".count))
            self.createdAt = ProcessInfo.processInfo.systemUptime
        }

        func launch(source: ChatWalletTransferFlightSource) {
            guard let contentView = source.window.contentHost else { return }
            self.source = source
            self.createdAt = ProcessInfo.processInfo.systemUptime
            let overlay = LoomPresentationHost(frame: contentView.bounds)
            overlay.autoresizingMask = [.width, .height]
            overlay.layer?.masksToBounds = false
            contentView.attachSlot(overlay, below: nil)
            overlay.addSubview(source.diamond.slot.view)
            let center = overlay.convert(source.center, from: nil)
            source.diamond.slot.view.setFrameOrigin(CGPoint(x: center.x - source.diamond.slot.view.frame.width / 2, y: center.y - source.diamond.slot.view.frame.height / 2))
            source.diamond.isRenderingEnabled = true
            self.overlay = overlay
        }

        func matches(_ view: ChatWalletTransferSurface) -> Bool {
            guard !view.isIncomingTransfer else {
                return false
            }
            let matches = view.transferOperationId == self.operationId
                || (self.stableId != nil && view.messageStableId == self.stableId)
                || (self.transactionHash != nil && view.transferTransactionHash == self.transactionHash)
            if matches {
                self.stableId = view.messageStableId
            }
            return matches
        }
    }

    private weak var chatInteraction: ChatInteraction?
    private weak var tableView: ChatHistoryViewport?
    private var flights: [String: Flight] = [:]
    private var endedFlights = Set<String>()
    private var arrivals: [MessageId: Arrival] = [:]
    private var seenArrivals = Set<MessageId>()
    private var openReadStates: [PeerId: CombinedPeerReadState]?
    private var lastArrivalStartTime: TimeInterval?
    private let openTimestamp: Int32
    private var link: LoomFrameLink?
    private var scrollListener: TableScrollListener?
    private var activityObservers: [NSObjectProtocol] = []

    public init(chatInteraction: ChatInteraction, tableView: ChatHistoryViewport, findTransferViews: @escaping (PlatformHost, Bool) -> [ChatWalletTransferSurface]) {
        self.findTransferViews = findTransferViews
        self.chatInteraction = chatInteraction
        self.tableView = tableView
        self.openTimestamp = Int32(Date().timeIntervalSince1970 + chatInteraction.context.timeDifference)
        let scrollListener = TableScrollListener(dispatchWhenVisibleRangeUpdated: true, { [weak self] _ in
            self?.updateVisibleIncomingTransfers()
        })
        self.scrollListener = scrollListener
        tableView.addScroll(listener: scrollListener)
        let center = NotificationCenter.default
        self.activityObservers = [
            center.addObserver(forName: Platform.current.application.notification(.windowDidBecomeKey), object: nil, queue: nil, using: { [weak self] notification in
                guard let self, let window = self.tableView?.view.window, notification.object as? PlatformWindow === window else {
                    return
                }
                self.updateVisibleIncomingTransfers()
            }),
            center.addObserver(forName: Platform.current.application.notification(.didBecomeActive), object: nil, queue: nil, using: { [weak self] _ in
                self?.updateVisibleIncomingTransfers()
            })
        ]
    }

    deinit {
        if let scrollListener = self.scrollListener {
            self.tableView?.removeScroll(listener: scrollListener)
        }
        for observer in self.activityObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        self.link?.invalidate()
        for flight in self.flights.values {
            flight.source?.diamond.isRenderingEnabled = false
            flight.overlay?.removeFromSuperview()
        }
        for arrival in self.arrivals.values {
            arrival.target?.finishIncomingTransferAnimation()
        }
    }

    func arrivalState(_ id: MessageId) -> ArrivalState? {
        if let arrival = self.arrivals[id] {
            if let startTime = arrival.startTime {
                return .playing(startTime: startTime, rise: arrival.rise)
            }
            return .queued(rise: arrival.rise)
        }
        return self.seenArrivals.contains(id) ? .finished : nil
    }

    public func updateOpenReadStates(_ readStates: MessageHistoryViewReadState?) {
        guard self.openReadStates == nil, case let .peer(states)? = readStates else {
            return
        }
        self.openReadStates = states
    }

    func arrivalRise(_ message: Message) -> Bool? {
        guard self.chatInteraction?.mode != .preview else {
            return nil
        }
        let rise = message.timestamp >= self.openTimestamp
        let isUnread = self.openReadStates?[message.id.peerId].map { !$0.isIncomingMessageIndexRead(message.index) } ?? false
        guard !self.seenArrivals.contains(message.id), message.flags.contains(.Incoming), isUnread || rise else {
            return nil
        }
        return rise
    }

    func requestArrival(_ message: Message) {
        guard let rise = self.arrivalRise(message) else {
            return
        }
        self.seenArrivals.insert(message.id)
        guard !self.reduceMotion else {
            return
        }
        self.arrivals[message.id] = Arrival(id: message.id, index: message.index, rise: rise)
        self.ensureLink()
    }

    func cancelArrival(_ id: MessageId) {
        guard let arrival = self.arrivals.removeValue(forKey: id) else {
            return
        }
        arrival.target?.finishIncomingTransferAnimation()
        for view in self.transferViews() where view.messageId == id && view !== arrival.target {
            view.finishIncomingTransferAnimation()
        }
        if self.arrivals.isEmpty {
            self.lastArrivalStartTime = nil
        }
        self.stopLinkIfIdle()
    }

    private func updateArrivals(at now: TimeInterval, views: [ChatWalletTransferSurface]) {
        for arrival in self.arrivals.values.sorted(by: { $0.index < $1.index }) {
            let id = arrival.id
            guard !self.reduceMotion, let view = views.first(where: { $0.messageId == id && $0.canPlayIncomingTransferAnimation }) else {
                self.cancelArrival(id)
                continue
            }
            if let previous = arrival.target, previous !== view {
                previous.finishIncomingTransferAnimation()
            }
            arrival.target = view
            if arrival.startTime == nil {
                if let previousStart = self.lastArrivalStartTime, now - previousStart < ChatWalletTransferArrivalMotion.spacing {
                    continue
                }
                arrival.startTime = now
                self.lastArrivalStartTime = now
            }
            guard let startTime = arrival.startTime else {
                continue
            }
            if let finish = view.updateIncomingTransferAnimation(startTime: startTime, rise: arrival.rise, at: now), finish >= ChatWalletTransferArrivalMotion.afterLanding {
                self.cancelArrival(id)
            }
        }
    }

    private var snapshot: ChatWalletTransferSnapshot? {
        guard let context = self.chatInteraction?.context else {
            return nil
        }
        return ChatHistoryUIHooks.shared.walletHooks.walletContext(context)?.chatTransferSnapshot
    }

    private var reduceMotion: Bool {
        return Platform.current.accessibility.reduceMotion
    }

    func isAwaitingFlight(_ view: ChatWalletTransferSurface) -> Bool {
        let snapshot = self.snapshot
        for flight in self.flights.values {
            if let snapshot {
                self.refresh(flight, snapshot: snapshot)
            }
            if flight.matches(view) {
                return true
            }
        }
        return false
    }

    public func prepare(id: String) {
        guard !self.reduceMotion, id.hasPrefix("pending:"), self.flights[id] == nil, !self.endedFlights.contains(id),
              let snapshot = self.snapshot,
              let transaction = snapshot.transactions.first(where: { $0.presentationId == id }),
              transaction.status != .failed else {
            return
        }
        self.register(Flight(id: id), snapshot: snapshot, source: nil)
        self.ensureLink()
    }

    public func receive(id: String, source: ChatWalletTransferFlightSource?) -> Bool {
        guard !self.reduceMotion, id.hasPrefix("pending:"), self.flights[id]?.source == nil, !self.endedFlights.contains(id),
              let window = self.tableView?.view.window, let snapshot = self.snapshot,
              let transaction = snapshot.transactions.first(where: { $0.presentationId == id }),
              transaction.status != .failed, let source, source.window === window, source.window.contentHost != nil else {
            self.cancel(id: id, animated: true)
            self.stopLinkIfIdle()
            return false
        }
        self.register(self.flights[id] ?? Flight(id: id), snapshot: snapshot, source: source)
        self.chatInteraction?.scrollToLatest(true)
        self.update()
        self.ensureLink()
        return true
    }

    private func register(_ flight: Flight, snapshot: ChatWalletTransferSnapshot, source: ChatWalletTransferFlightSource?) {
        Platform.current.compositor.batch(animated: false) {
            if let source {
                flight.launch(source: source)
            }
            self.refresh(flight, snapshot: snapshot)
            self.flights[flight.id] = flight
            for view in self.transferViews() where flight.matches(view) {
                view.setAwaitingTransferFlight(true)
            }
        }
    }

    public func cancelAll() {
        for id in Array(self.arrivals.keys) {
            self.cancelArrival(id)
        }
        for id in Array(self.flights.keys) {
            self.cancel(id: id, animated: false)
        }
        self.stopLinkIfIdle()
    }

    private func ensureLink() {
        if (!self.flights.isEmpty || !self.arrivals.isEmpty) && self.link == nil {
            self.link = LoomScreenFrames.shared.link(maxFps: 0, { [weak self] _ in
                self?.update()
            })
        }
    }

    private func stopLinkIfIdle() {
        if self.flights.isEmpty && self.arrivals.isEmpty {
            self.link?.invalidate()
            self.link = nil
        }
    }

    private func refresh(_ flight: Flight, snapshot: ChatWalletTransferSnapshot) {
        if let pending = snapshot.pendingTransfers.first(where: { $0.id == flight.operationId }) {
            flight.transactionHash = chatWalletTransferTransactionHash(pending.transactionHash) ?? flight.transactionHash
        }
        if let transaction = snapshot.transactions.first(where: { $0.presentationId == flight.id }) {
            flight.transactionHash = chatWalletTransferTransactionHash(transaction.transactionHash ?? transaction.id) ?? flight.transactionHash
        }
    }

    private func updateVisibleIncomingTransfers() {
        for view in self.transferViews(visibleOnly: true) {
            view.updateIncomingTransferVisibility()
        }
    }

    private func transferViews(visibleOnly: Bool = false) -> [ChatWalletTransferSurface] {
        guard let tableView = self.tableView else { return [] }
        return findTransferViews(tableView.view, visibleOnly)
    }

    private func update() {
        guard let tableView = self.tableView, tableView.view.window != nil else {
            self.cancelAll()
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        let views = self.transferViews(visibleOnly: true)
        Platform.current.compositor.batch(animated: false) {
            self.updateArrivals(at: now, views: views)
            let snapshot = self.snapshot
            for id in Array(self.flights.keys) {
                guard let flight = self.flights[id] else { continue }
                guard let snapshot else {
                    self.cancel(id: id, animated: false)
                    continue
                }
                self.refresh(flight, snapshot: snapshot)
                let transaction = snapshot.transactions.first(where: { $0.presentationId == id })
                let hasPending = snapshot.pendingTransfers.contains(where: { $0.id == flight.operationId })
                guard !self.reduceMotion, transaction?.status != .failed, transaction != nil || hasPending else {
                    self.cancel(id: id, animated: true)
                    continue
                }
                guard let source = flight.source, let overlay = flight.overlay else {
                    if now - flight.createdAt >= ChatWalletTransferFlightMotion.handOverTimeout {
                        self.cancel(id: id, animated: true)
                    }
                    continue
                }
                let target = views.first { flight.matches($0) && $0.transferDiamondTarget(in: overlay) != nil }
                if let previous = flight.target, previous !== target, flight.matches(previous) {
                    previous.setAwaitingTransferFlight(false)
                }
                flight.target = target
                guard let target, let slot = target.transferDiamondTarget(in: overlay), overlay.bounds.contains(slot.center) else {
                    if flight.startedAt != nil || now - flight.createdAt >= ChatWalletTransferFlightMotion.cardTimeout {
                        self.cancel(id: id, animated: true)
                    }
                    continue
                }
                target.setAwaitingTransferFlight(true)
                if flight.startedAt == nil {
                    flight.startedAt = now
                }
                let t = ChatWalletTransferFlightMotion.progress(now: now, start: flight.startedAt ?? now)
                let center = ChatWalletTransferFlightMotion.center(origin: overlay.convert(source.center, from: nil), target: slot.center, t: t)
                let diamond = source.diamond
                diamond.slot.view.setFrameOrigin(CGPoint(x: center.x - diamond.slot.view.frame.width / 2, y: center.y - diamond.slot.view.frame.height / 2))
                let width = ChatWalletTransferFlightMotion.width(sourceWidth: source.width, targetWidth: slot.width, t: t)
                diamond.fly(width: width, rotationSpeed: ChatWalletTransferFlightMotion.rotationSpeed(t: t), isDark: theme.colors.isDark, matchesCard: ChatWalletTransferFlightMotion.usesCardAppearance(t: t))
                if t >= 1.0 {
                    self.flights.removeValue(forKey: id)
                    self.endedFlights.insert(id)
                    target.acceptTransferDiamond(diamond)
                    flight.overlay?.removeFromSuperview()
                }
            }
        }
        self.stopLinkIfIdle()
    }

    private func cancel(id: String, animated: Bool) {
        guard let flight = self.flights.removeValue(forKey: id) else {
            return
        }
        self.endedFlights.insert(id)
        for view in self.transferViews() where flight.matches(view) {
            view.setAwaitingTransferFlight(false, animated: animated)
        }
        flight.source?.diamond.isRenderingEnabled = false
        if animated, let overlay = flight.overlay {
            Self.dismissal.play("dismissFlight", [], [.hold("flight", on: overlay.layer)]) { overlay.removeFromSuperview() }
        } else {
            flight.overlay?.removeFromSuperview()
        }
    }
}

extension ChatInteraction {
    @available(macOS 10.15, *)
    public var walletTransferAnimation: ChatWalletTransferAnimation? {
        get { walletTransferAnimationStorage as? ChatWalletTransferAnimation }
        set { walletTransferAnimationStorage = newValue }
    }
}
