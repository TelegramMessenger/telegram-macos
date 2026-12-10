import AppKit
import Foundation
import LoomCompilerXPC
import LoomCore
import LoomStore
import LoomTelegramAddons
import LoomTelegramAPI
import LoomUI

public struct LoomPluginGesture: Equatable {
    public let token: UUID
    public let pluginID: String
}

public final class LoomPluginRuntime {
    public static let gestureLifetime: TimeInterval = 1
    public static let reopenCooldown: TimeInterval = 1
    public let registry: LoomPluginRegistry
    fileprivate let eventBus = TelegramEventBus()
    public let sharedHub = TelegramSharedSubscriptionHub()
    public let writeJournal = TelegramWriteJournal()
    public var requestPermission: ((LoomPluginRecord, String, @escaping (Bool) -> Void) -> Void)?
    public var confirmWrite: ((TelegramWriteProposal, TelegramWriteHostAuthority, @escaping (TelegramWriteConfirmationReceipt?) -> Void) -> Void)?
    var cancelWriteConfirmation: ((UUID) -> Void)?
    public var confirmAction: ((LoomPluginRecord, String, String, String, Bool, @escaping (Bool) -> Void) -> Void)?
    public var confirmLocalWrite: ((LoomPluginRecord, [TelegramWritePreviewField], @escaping (Bool) -> Void) -> Void)?
    public var openChatAction: ((LoomPluginPeer, LoomPluginMessage?) -> Bool)?
    public var openURLAction: ((LoomPluginRecord, URL, @escaping (Bool) -> Void) -> Void)?
    public var openApprovedURL: ((URL, LoomCall) -> Void)?
    public var telegramLinkAllowed: ((URL) -> Bool)?
    public var copyTextAction: ((String) -> Bool)?
    public var shareAction: ((LoomPluginRecord, LoomPluginShareRequest, @escaping (Bool) -> Void) -> Void)?
    public var paymentBackend: LoomPluginPaymentBackend?
    public var authorizeMuteScheduleAction: ((LoomPluginRecord, [LoomPluginPeer], Int, Int, @escaping (Bool) -> Void) -> Void)?
    public var showNotification: ((String, String) -> Void)?
    public var showPanel: ((LoomPluginContribution, LoomPluginContext) -> Void)?
    public var showSurface: ((LoomPluginContribution, LoomPluginContext, LoomPluginGesture) -> Void)?
    public var uptime: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    public weak var hostImageProvider: LoomPluginHostImageProvider?
    public var composerBackend: (() -> LoomPluginComposerBackend?)?
    public var currentEvent: () -> NSEvent? = { NSApp.currentEvent }
    var composerLayoutChanged: (() -> Void)?
    public var inputCaptureHint: String?
    public var nowProvider: () -> Date = Date.init
    public var isPeerVisible: (LoomPluginPeer) -> Bool
    public var didInvalidate: ((String) -> Void)?
    public var appLibraries: (() -> LoomLibraries)?
    public var didChange: (() -> Void)?
    public var botTransport: LoomPluginBotTransport?
    public var appLocale: () -> Locale = { .current }
    public let sockets = LoomPluginSockets()
    private var botLimiter = LoomPluginBotLimiter()
    private let backend: () -> TelegramReadBackend?
    private let writeBackend: () -> TelegramWriteBackend?
    private lazy var sharedUpstream = PluginSharedUpstreamBackend(owner: self)
    let allowsNetwork: Bool
    private var sessions: [WeakSession] = []
    private var timers: [String: Timer] = [:]
    private var scheduledNotificationTimer: Timer?
    private var background: [String: LoomPluginSession] = [:]
    private var lastMessageDispatch: [String: TimeInterval] = [:]
    private var pendingNewMessages: [String: (item: LoomPluginContribution, events: [TelegramEvent])] = [:]
    private var pendingNewMessageTimers: [String: DispatchWorkItem] = [:]
    private var backgroundEventHistory: [String: [TimeInterval]] = [:]
    private var pendingPrompt: UUID?
    private var gestures: [UUID: (pluginID: String, issued: TimeInterval)] = [:]
    private var lastSurfaceClose: [String: TimeInterval] = [:]
    private weak var modalSession: LoomPluginSession?
    private struct LocalWrite {
        let fields: [TelegramWritePreviewField]
        let complete: (Bool) -> Void
    }
    private weak var localWriteSession: LoomPluginSession?
    private var localWrites: [LocalWrite] = []
    private var lastPrompt: [String: TimeInterval] = [:]
    private var lastNotification: [String: Date] = [:]
    private var lastPluginNotification: Date?
    private var lastClipboardCopy: [String: TimeInterval] = [:]
    let snapshots = LoomPluginSnapshotStore()
    private var lastShareCancel: [String: TimeInterval] = [:]
    private var lastPaymentCancel: [String: TimeInterval] = [:]
    private var overlaySignals: [String: [TimeInterval]] = [:]
    private var suspended = false
    private var eventVisibility = TelegramReadVisibility(hiddenPeerIds: [], isPrivate: false)
    fileprivate private(set) var privacyGeneration = 0
    public private(set) var available = true

    public init(registry: LoomPluginRegistry, backend: @escaping () -> TelegramReadBackend?,
                writeBackend: @escaping () -> TelegramWriteBackend? = { nil },
                isPeerVisible: @escaping (LoomPluginPeer) -> Bool, allowsNetwork: Bool = true) {
        self.registry = registry
        self.backend = backend
        self.writeBackend = writeBackend
        self.isPeerVisible = isPeerVisible
        self.allowsNetwork = allowsNetwork
        registry.didInvalidate = { [weak self] in self?.invalidate($0) }
        registry.didChange = { [weak self] in
            self?.refreshTimers()
            self?.didChange?()
        }
        writeJournal.onEntry = { [weak registry] entry in
            let allowed = entry.decision == .executed || entry.decision == .undone
            let record = { [weak registry] in
                registry?.access(entry.pluginId, permission: entry.permission.rawValue, operation: entry.operation.rawValue, allowed: allowed)
            }
            if Thread.isMainThread { record() }
            else { DispatchQueue.main.async { record() } }
        }
        refreshTimers()
    }

    deinit {
        for timer in timers.values { timer.invalidate() }
        scheduledNotificationTimer?.invalidate()
        for work in pendingNewMessageTimers.values { work.cancel() }
        for session in sessions { session.value?.cancel() }
    }

    public var activePoints: Set<LoomPluginPoint> {
        guard available else { return [] }
        return Set(registry.activeRecords.lazy.flatMap { $0.manifest.extensions.map(\.point) })
    }

    public func contributions(_ point: LoomPluginPoint) -> [LoomPluginContribution] {
        guard available else { return [] }
        return registry.activeRecords.flatMap { record in
            record.manifest.extensions.filter { $0.point == point }.prefix(8).map {
                LoomPluginContribution(pluginID: record.manifest.id, entry: $0)
            }
        }.prefix(16).map { $0 }
    }

    public func contributions(_ context: LoomPluginContext) -> [LoomPluginContribution] {
        guard canExpose(context) else { return [] }
        return contributions(context.point)
    }

    public func chatHeaderContributions(_ peer: LoomPluginPeer, kind: LoomPluginChatKind?) -> [LoomPluginContribution] {
        guard available, canExpose(.chatHeader(peer)) else { return [] }
        return registry.activeRecords.flatMap { record -> [LoomPluginContribution] in
            let plugin = record.manifest.id
            let matchingIds = registry.allows("chats.read", plugin: plugin, digest: record.digest) ||
                registry.allows("messages.read", plugin: plugin, digest: record.digest)
            return record.manifest.extensions.filter {
                $0.point == .chatHeader && $0.shows(in: peer, kind: kind, matchingIds: matchingIds)
            }.prefix(8).map { LoomPluginContribution(pluginID: plugin, entry: $0) }
        }.prefix(16).map { $0 }
    }

    public var emptyChat: LoomPluginContribution? {
        guard available, !eventVisibility.isPrivate, let record = registry.emptyChatOwner, let entry = record.manifest.emptyChatEntry,
              registry.allows(LoomPluginManifest.pagePermission, plugin: record.manifest.id, digest: record.digest) else { return nil }
        return LoomPluginContribution(pluginID: record.manifest.id, entry: entry)
    }

    public func overlays(_ target: LoomPluginOverlayTarget) -> [LoomPluginContribution] {
        guard available, !eventVisibility.isPrivate else { return [] }
        let grant = LoomPluginManifest.overlayPermission
        var found: [LoomPluginContribution] = []
        for record in registry.activeRecords where registry.allows(grant, plugin: record.manifest.id, digest: record.digest) {
            for entry in record.manifest.extensions where entry.point == .overlay && entry.overlayTarget == target {
                guard found.count < LoomPluginLimits.overlaysPerTarget else { return found }
                found.append(LoomPluginContribution(pluginID: record.manifest.id, entry: entry))
            }
        }
        return found
    }

    fileprivate func canExpose(_ context: LoomPluginContext) -> Bool {
        guard !eventVisibility.isPrivate else { return false }
        if let peer = context.peer, !canExpose(peer) { return false }
        return context.message.map { $0.peer == context.peer } ?? true
    }

    fileprivate func canExpose(_ peer: LoomPluginPeer) -> Bool {
        isPeerVisible(peer) && isVisibleForPlugin(peer.id)
    }

    public func badgeTitle(for peer: LoomPluginPeer) -> String? {
        for item in contributions(.chatListBadge(peer)) {
            guard let record = registry.record(item.pluginID) else { continue }
            if let badges = record.badges {
                if let label = badges[peer.id], !label.isEmpty { return label }
            } else {
                return item.title
            }
        }
        return nil
    }

    public func link(_ text: String) -> (LoomPluginContribution, LoomPluginContext)? {
        guard available, text.utf8.count <= 4096, let parts = URLComponents(string: text),
              parts.scheme == "tg", parts.host == "plugin", parts.path.isEmpty,
              parts.fragment == nil, parts.user == nil, parts.password == nil, parts.port == nil,
              let query = parts.queryItems, query.count <= 3, Set(query.map(\.name)).count == query.count,
              query.allSatisfy({ ["id", "route", "payload"].contains($0.name) }),
              let id = query.first(where: { $0.name == "id" })?.value,
              let route = query.first(where: { $0.name == "route" })?.value else { return nil }
        let context = LoomPluginContext.link(route: route, payload: query.first(where: { $0.name == "payload" })?.value ?? "")
        guard let record = registry.record(id), registry.isReady(record),
              let entry = record.manifest.extensions.first(where: { $0.point == .link && $0.trigger == route }) else { return nil }
        return (LoomPluginContribution(pluginID: id, entry: entry), context)
    }

    public func command(_ text: String, peer: LoomPluginPeer) -> (LoomPluginContribution, LoomPluginContext)? {
        guard available, text.utf8.count <= 4096, text.hasPrefix("/"), canExpose(peer) else { return nil }
        let pieces = text.dropFirst().split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
        guard let first = pieces.first, LoomPluginManifest.identifier(String(first)) else { return nil }
        let name = String(first)
        for record in registry.activeRecords {
            if let entry = record.manifest.extensions.first(where: { $0.point == .command && $0.trigger == name }) {
                return (LoomPluginContribution(pluginID: record.manifest.id, entry: entry),
                        .command(name: name, arguments: pieces.count == 2 ? String(pieces[1]) : "", peer: peer))
            }
        }
        return nil
    }

    public func userGesture(plugin id: String) -> LoomPluginGesture {
        let now = uptime()
        gestures = gestures.filter { now - $0.value.issued <= Self.gestureLifetime }
        if gestures.count >= 16, let oldest = gestures.min(by: { $0.value.issued < $1.value.issued })?.key {
            gestures.removeValue(forKey: oldest)
        }
        let token = UUID()
        gestures[token] = (id, now)
        return LoomPluginGesture(token: token, pluginID: id)
    }

    func consume(_ gesture: LoomPluginGesture?, plugin id: String) -> Bool {
        guard let gesture, let issued = gestures.removeValue(forKey: gesture.token) else { return false }
        return issued.pluginID == id && gesture.pluginID == id && uptime() - issued.issued <= Self.gestureLifetime
    }

    public var hasOpenModal: Bool { modalSession?.active == true }

    fileprivate func surfaceClosed(_ session: LoomPluginSession) {
        lastSurfaceClose[session.id + ":" + session.context.point.rawValue] = uptime()
        if modalSession === session { modalSession = nil }
    }

    public func open(_ contribution: LoomPluginContribution, context: LoomPluginContext,
                     gesture: LoomPluginGesture? = nil) throws -> LoomPluginSession {
        let id = contribution.pluginID
        guard LoomPlatform.supportsUntrustedContent else { throw LoomPluginError.unavailable(LoomPlatform.untrustedContentUnavailable) }
        guard available, context.point == contribution.point, canExpose(context),
              let record = registry.record(id), record.enabled,
              let entry = record.manifest.extensions.first(where: { $0.id == contribution.entryID && $0.point == context.point }),
              !context.point.background || !suspended else { throw LoomPluginError.denied("Extension is unavailable") }
        switch context {
        case let .link(route, _), let .command(route, _, _):
            guard entry.trigger == route else { throw LoomPluginError.denied("Wrong plugin route") }
        case .emptyChat:
            guard emptyChat == contribution else { throw LoomPluginError.denied("Another plugin shows when no chat is open") }
        default: break
        }
        if let grant = context.point.surfacePermission, !context.point.requiresGesture {
            guard registry.allows(grant, plugin: id, digest: record.digest) else {
                throw LoomPluginError.denied("Permission \(grant) is off")
            }
        } else if let grant = context.point.surfacePermission {
            let operation = "open." + context.point.rawValue
            guard consume(gesture, plugin: id) else {
                registry.access(id, permission: grant, operation: operation, allowed: false)
                throw LoomPluginError.denied("Pages and windows open only from a user action")
            }
            guard registry.allows(grant, plugin: id, digest: record.digest) else {
                registry.access(id, permission: grant, operation: operation, allowed: false)
                throw LoomPluginError.denied("Permission \(grant) is off")
            }
            if let closed = lastSurfaceClose[id + ":" + context.point.rawValue], uptime() - closed < Self.reopenCooldown {
                throw LoomPluginError.budget("Wait a moment before reopening")
            }
            if context.point == .modal, hasOpenModal {
                throw LoomPluginError.budget("Close the open plugin window first")
            }
            registry.access(id, permission: grant, operation: operation, allowed: true)
        }
        sessions.removeAll { $0.value == nil || $0.value?.active == false }
        guard sessions.count < 24, sessions.lazy.filter({ $0.value?.id == id }).prefix(6).count < 6 else {
            throw LoomPluginError.budget("Close a plugin panel before opening another")
        }
        let package = try registry.package(id)
        guard let doc = package.document(entry.document) else {
            throw LoomPluginError.invalid("Missing extension document")
        }
        try registry.beginExecution(id)
        let session = LoomPluginSession(owner: self, package: package, document: doc, context: context)
        sessions.append(WeakSession(session))
        if context.point == .modal { modalSession = session }
        return session
    }

    public func sessions(plugin id: String) -> [LoomPluginSession] {
        sessions.compactMap(\.value).filter { $0.id == id && $0.active }
    }

    func grantFromSettings(_ grant: String, record: LoomPluginRecord) throws {
        guard available else { throw LoomPluginError.unavailable("Plugins are unavailable") }
        try registry.allow(grant, plugin: record.manifest.id, digest: record.digest, whileDisabled: true)
        for session in sessions(plugin: record.manifest.id) { session.permissionsChanged() }
    }

    public func requestGrant(_ id: String, grant: String, completion: @escaping (Bool) -> Void) {
        guard available, let record = registry.record(id), record.enabled, record.manifest.requestedGrants.contains(grant) else {
            completion(false)
            return
        }
        if record.grants.contains(grant) { completion(true); return }
        guard pendingPrompt == nil, let requestPermission else { completion(false); return }
        let prompt = UUID()
        pendingPrompt = prompt
        requestPermission(record, grant) { [weak self] allowed in
            guard let self, self.pendingPrompt == prompt else { completion(false); return }
            self.pendingPrompt = nil
            guard allowed, self.available else { completion(false); return }
            do { try self.registry.allow(grant, plugin: id, digest: record.digest) } catch { completion(false); return }
            for item in self.sessions where item.value?.id == id { item.value?.permissionsChanged() }
            completion(true)
        }
    }

    public func setAvailable(_ available: Bool) {
        guard self.available != available else { return }
        self.available = available
        if !available {
            privacyGeneration += 1
            for item in sessions { item.value?.cancel() }
            background.removeAll()
            clearPendingEventBatches()
        }
        refreshTimers()
        didChange?()
    }

    public func setBackgroundSuspended(_ suspended: Bool) {
        guard self.suspended != suspended else { return }
        self.suspended = suspended
        sockets.setSuspended(suspended)
        if suspended {
            for session in background.values { session.cancel() }
            background.removeAll()
            clearPendingEventBatches()
        }
        refreshTimers()
    }

    public func newMessage(_ message: LoomPluginMessage) {
        let timestamp = Int(Date().timeIntervalSince1970)
        dispatchEvent(TelegramEvent(
            kind: .newMessage, timestamp: timestamp, peerId: TelegramReadPeerID(message.peer.id),
            messageId: TelegramReadMessageID(message.id),
            payload: TelegramEventRecords.newMessage(timestamp: timestamp, peerId: message.peer.id,
                                                     messageId: message.id, message: .null)
        ))
    }

    public func dispatchEvent(_ event: TelegramEvent) {
        guard available, !suspended else { return }
        if let peerId = event.peerId {
            if peerId.namespace == 3 { return }
            guard let peer = LoomPluginPeer(peerId.string), isPeerVisible(peer) else { return }
        }
        if let messageId = event.messageId {
            if messageId.namespace == 2 || messageId.peer.namespace == 3 { return }
            guard let peer = LoomPluginPeer(messageId.peer.string), isPeerVisible(peer) else { return }
        }
        guard LoomRuntimeLimits.fitsValueBudget([event.payload], maximum: 64 * 1024),
              let filtered = eventVisibility.filterEventPayload(event.payload, kind: event.kind),
              let payload = PluginReadBackend.visible(filtered, canSeePeer: { identifier in
                  LoomPluginPeer(identifier).map(isPeerVisible) ?? false
              }) else { return }
        let visibleEvent = TelegramEvent(kind: event.kind, timestamp: event.timestamp, peerId: event.peerId,
                                         messageId: event.messageId, payload: payload, metadata: event.metadata)
        eventBus.publish(visibleEvent)
        let point = LoomPluginPoint.from(eventKind: event.kind)
        let now = ProcessInfo.processInfo.systemUptime
        for item in contributions(point) {
            guard let record = registry.record(item.pluginID),
                  point.requiredEventPermission.map({ record.grants.contains($0) }) ?? true,
                  let entry = record.manifest.extensions.first(where: { $0.id == item.entryID && $0.point == point }) else { continue }
            if let entryFilter = entry.filter {
                let filter: TelegramEventFilter
                switch point {
                case .newMessage: filter = TelegramEventFilter(filter: entryFilter)
                case .call: filter = TelegramEventFilter(scope: entryFilter)
                case .chatListChange: filter = TelegramEventFilter(folder: entryFilter)
                default: filter = TelegramEventFilter()
                }
                guard filter.matches(event) else { continue }
            }
            let dispatchKey = item.pluginID + ":" + item.entryID
            let elapsed = now - (lastMessageDispatch[dispatchKey] ?? -.infinity)
            if point == .newMessage && elapsed < 1 {
                var entryBatch = pendingNewMessages[dispatchKey] ?? (item, [])
                if entryBatch.events.count < 16 {
                    entryBatch.events.append(visibleEvent)
                    pendingNewMessages[dispatchKey] = entryBatch
                }
                if pendingNewMessageTimers[dispatchKey] == nil {
                    let delay = max(0.05, 1.0 - elapsed)
                    let work = DispatchWorkItem { [weak self] in
                        self?.flushEventBatch(for: dispatchKey)
                    }
                    pendingNewMessageTimers[dispatchKey] = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
                }
                continue
            }
            guard elapsed >= 1 else { continue }
            var history = (backgroundEventHistory[item.pluginID] ?? []).filter { now - $0 < 60 }
            guard history.count < 30 else { continue }
            history.append(now)
            backgroundEventHistory[item.pluginID] = history
            lastMessageDispatch[dispatchKey] = now
            let batch = point == .newMessage ? [visibleEvent] : []
            runBackground(item, context: .event(point, visibleEvent, batch: batch))
        }
    }

    public func flushPendingEventBatches() {
        for key in Array(pendingNewMessages.keys) {
            flushEventBatch(for: key)
        }
    }

    private func flushEventBatch(for dispatchKey: String) {
        pendingNewMessageTimers.removeValue(forKey: dispatchKey)?.cancel()
        guard available, !suspended, let queued = pendingNewMessages.removeValue(forKey: dispatchKey) else { return }
        let visibleEvents = queued.events.filter { event in
            if let peerId = event.peerId, let peer = LoomPluginPeer(peerId.string), !isPeerVisible(peer) { return false }
            if let msgId = event.messageId, let peer = LoomPluginPeer(msgId.peer.string), !isPeerVisible(peer) { return false }
            return true
        }
        guard let first = visibleEvents.first else { return }
        let now = ProcessInfo.processInfo.systemUptime
        var history = (backgroundEventHistory[queued.item.pluginID] ?? []).filter { now - $0 < 60 }
        guard history.count < 30 else { return }
        history.append(now)
        backgroundEventHistory[queued.item.pluginID] = history
        lastMessageDispatch[dispatchKey] = now
        runBackground(queued.item, context: .event(.newMessage, first, batch: Array(visibleEvents.prefix(16))))
    }

    private func clearPendingEventBatches(pluginID: String? = nil) {
        let keys = pluginID.map { id in pendingNewMessages.keys.filter { $0.hasPrefix(id + ":") } } ?? Array(pendingNewMessages.keys)
        for key in keys {
            pendingNewMessageTimers.removeValue(forKey: key)?.cancel()
            pendingNewMessages.removeValue(forKey: key)
        }
    }

    public private(set) var currentScreen: (peer: LoomPluginPeer, screen: String)?

    public func setCurrentScreen(_ peer: LoomPluginPeer?, screen: String) {
        let next = peer.map { (peer: $0, screen: screen) }
        guard next?.peer != currentScreen?.peer || next?.screen != currentScreen?.screen else { return }
        currentScreen = next
        for item in sessions {
            item.value?.currentChatChanged()
        }
    }

    public func privacyDidChange(visibility: TelegramReadVisibility? = nil) {
        privacyGeneration += 1
        clearPendingEventBatches()
        if let visibility {
            eventVisibility = visibility
            eventBus.updateVisibility(visibility)
        }
        for item in sessions {
            guard let session = item.value, session.usesTelegram || session.usesImages || session.context.point.background ||
                    !canExpose(session.context) else {
                item.value?.composer?.revalidate()
                continue
            }
            session.cancel()
        }
    }

    func composerFrames(in window: NSWindow) -> [NSRect] {
        sessions.flatMap { item -> [NSRect] in
            var frames: [NSRect] = []
            if let chrome = item.value?.hostChrome, chrome.badge.window === window { frames.append(contentsOf: chrome.controlFrames) }
            guard let composer = item.value?.composer, composer.isEmbedded ? composer.showsEmbedded : composer.isShown else { return frames }
            let view = composer.activeView
            guard view.window === window, !view.isHiddenOrHasHiddenAncestor else { return frames }
            return frames + [view.convert(view.bounds, to: nil)]
        }
    }

    static func isComposerFocusGesture(_ event: NSEvent?, window: NSWindow?) -> Bool {
        guard let event, let window, event.windowNumber == window.windowNumber else { return false }
        switch event.type {
        case .leftMouseDown, .leftMouseUp:
            return true
        case .keyDown:
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
            return flags == .control && event.charactersIgnoringModifiers?.lowercased() == "j" && !event.isARepeat
        default:
            return false
        }
    }

    fileprivate func composeTo(_ session: LoomPluginSession, peerId: String, focus requested: Bool) {
        let grant = LoomPluginManifest.composePermission
        let direct = session.liveView?.runtime.isHandlingDirectInput == true
        guard available, direct, !session.context.point.background, session.active, let composer = session.composer,
              session.checkCallBudget() else {
            registry.access(session.id, permission: grant, operation: "composer.target", allowed: false)
            return
        }
        guard !peerId.isEmpty else {
            composer.setTarget(nil, focus: false)
            return
        }
        guard let parsed = TelegramReadPeerID(peerId), parsed.namespace != 3, let peer = LoomPluginPeer(parsed.string),
              session.authorize(grant, "composer.target"), session.canSeePeer(peer.id) else {
            registry.access(session.id, permission: grant, operation: "composer.target", allowed: false)
            return
        }
        let focus = requested && Self.isComposerFocusGesture(currentEvent(), window: session.liveView?.window)
        if requested, !focus {
            registry.access(session.id, permission: grant, operation: "composer.focus", allowed: false)
        }
        composer.setTarget(peer, focus: focus)
    }

    fileprivate func isVisibleForPlugin(_ peerId: String) -> Bool {
        !eventVisibility.isPrivate && !eventVisibility.hidesPeer(peerId)
    }

    fileprivate func makeBackend() -> TelegramReadBackend? { backend() }
    fileprivate func makeWriteBackend() -> TelegramWriteBackend? { writeBackend() }

    fileprivate func callBot(_ session: LoomPluginSession, args: [Value], call: LoomCall) {
        let pluginID = session.id
        guard allowsNetwork, !session.context.point.background, session.manifest.bot != nil,
              session.authorize(LoomPluginManifest.botPermission, "bot.call") else {
            call.fail(LoomPluginBotFailure(.denied, "bot.call needs the bot.call permission and runs only in foreground entries").value)
            return
        }
        let request: LoomPluginBotRequest
        switch LoomPluginBot.request(manifest: session.manifest, name: args.first, input: args.count > 1 ? args[1] : nil) {
        case let .success(value): request = value
        case let .failure(failure): call.fail(failure.value); return
        }
        guard let transport = botTransport else {
            call.fail(LoomPluginBotFailure(.network, "Bot calls are unavailable right now").value)
            return
        }
        if let refusal = botLimiter.admit(pluginID, now: uptime()) {
            call.fail(refusal.value)
            return
        }
        var finished = false
        var cancelTransport: (() -> Void)?
        let finish: (Result<Value, LoomPluginBotFailure>) -> Void = { [weak self] result in
            guard !finished else { return }
            finished = true
            cancelTransport?()
            cancelTransport = nil
            self?.botLimiter.finish(pluginID)
            switch result {
            case let .success(value): call.reply(value)
            case let .failure(failure): call.fail(failure.value)
            }
        }
        let cancel = transport.call(request) { result in
            if Thread.isMainThread { finish(result) } else { DispatchQueue.main.async { finish(result) } }
        }
        if finished { cancel() } else { cancelTransport = cancel }
        DispatchQueue.main.asyncAfter(deadline: .now() + request.timeout) {
            finish(.failure(LoomPluginBotFailure(.network, "The bot didn't answer in \(Int(request.timeout)) seconds")))
        }
        call.onCancel {
            DispatchQueue.main.async { finish(.failure(LoomPluginBotFailure(.network, "Cancelled"))) }
        }
    }
    fileprivate func sharedBackend() -> TelegramReadBackend { sharedUpstream }

    fileprivate func ask(_ session: LoomPluginSession, grant: String, call: LoomCall) {
        guard !session.context.point.background, session.active, let record = registry.record(session.id),
              record.manifest.requestedGrants.contains(grant) else { call.fail(.string("undeclaredPermission")); return }
        if session.allows(grant) { call.reply(.bool(true)); return }
        let now = ProcessInfo.processInfo.systemUptime
        guard pendingPrompt == nil, now - (lastPrompt[session.id] ?? -.infinity) >= 15,
              let requestPermission else { call.fail(.string("promptUnavailable")); return }
        let prompt = UUID()
        lastPrompt[session.id] = now
        pendingPrompt = prompt
        requestPermission(record, grant) { [weak self, weak session] allowed in
            guard let self, self.pendingPrompt == prompt else { return }
            self.pendingPrompt = nil
            guard let session, session.active, !call.isCancelled else { return }
            if allowed {
                do { try self.registry.allow(grant, plugin: session.id, digest: session.digest) }
                catch { call.fail(.string("permissionUnavailable")); return }
                for item in self.sessions where item.value?.id == session.id { item.value?.permissionsChanged() }
            }
            call.reply(.bool(allowed))
        }
    }

    fileprivate func confirm(_ session: LoomPluginSession, title: String, message: String, button: String, destructive: Bool, call: LoomCall) {
        guard !session.context.point.background, session.active, let record = registry.record(session.id) else {
            call.fail(.string("confirmUnavailable"))
            return
        }
        guard LoomPluginManifest.display(title, limit: 120),
              LoomPluginManifest.multilineDisplay(message, limit: 400),
              LoomPluginManifest.display(button, limit: 40) else {
            call.fail(.string("invalidConfirmation"))
            return
        }
        guard pendingPrompt == nil, let confirmAction else {
            call.fail(.string("confirmUnavailable"))
            return
        }
        let prompt = UUID()
        pendingPrompt = prompt
        confirmAction(record, title, message, button, destructive) { [weak self, weak session] allowed in
            guard let self, self.pendingPrompt == prompt else { return }
            self.pendingPrompt = nil
            guard let session, session.active, !call.isCancelled else { return }
            self.registry.access(session.id, permission: "confirm", operation: "plugin.confirm", allowed: allowed)
            call.reply(.bool(allowed))
        }
    }

    fileprivate func confirmMutation(_ session: LoomPluginSession, fields: [TelegramWritePreviewField],
                                     complete: @escaping (Bool) -> Void) {
        guard available, !session.context.point.background, session.active, pendingPrompt == nil,
              confirmLocalWrite != nil, localWrites.isEmpty || localWriteSession === session,
              localWrites.count < 8,
              (localWrites.flatMap(\.fields) + fields).reduce(0, { $0 + $1.label.utf8.count + $1.value.utf8.count }) <= 24 * 1024
        else { complete(false); return }
        if localWrites.isEmpty {
            localWriteSession = session
            let generation = privacyGeneration
            DispatchQueue.main.async { [weak self] in self?.presentLocalWrites(generation: generation) }
        }
        localWrites.append(LocalWrite(fields: fields, complete: complete))
    }

    private func presentLocalWrites(generation: Int) {
        let writes = localWrites
        localWrites.removeAll()
        let session = localWriteSession
        localWriteSession = nil
        guard let session, session.active, available, privacyGeneration == generation, pendingPrompt == nil,
              let plugin = registry.record(session.id), let confirmLocalWrite else {
            for write in writes { write.complete(false) }
            return
        }
        let prompt = UUID()
        pendingPrompt = prompt
        confirmLocalWrite(plugin, writes.flatMap(\.fields)) { [weak self, weak session] allowed in
            guard let self, self.pendingPrompt == prompt else { return }
            self.pendingPrompt = nil
            let apply = allowed && session?.active == true && self.available && self.privacyGeneration == generation
            for write in writes { write.complete(apply) }
        }
    }

    fileprivate func setBadge(_ session: LoomPluginSession, peerId: String, label: String) {
        guard session.active,
              session.manifest.extensions.contains(where: { $0.point == .chatListBadge }),
              session.canSeePeer(peerId),
              label.isEmpty || LoomPluginManifest.display(label, limit: 24) else { return }
        let permission = session.allows("chats.read") ? "chats.read" : "messages.read"
        guard session.authorize(permission, "plugin.setBadge"),
              registry.record(session.id)?.badges?[peerId] != label else { return }
        let fields = [TelegramWritePreviewField(label: label.isEmpty ? "Remove chat badge" : "Set chat badge",
                                                value: label.isEmpty ? peerId : "\(peerId)\n\(label)")]
        confirmMutation(session, fields: fields) { [weak self, weak session] allowed in
            guard allowed, let session, session.allows(permission), session.canSeePeer(peerId) else { return }
            try? self?.registry.setBadge(label, peer: peerId, plugin: session.id, digest: session.digest)
        }
    }

    fileprivate func panel(_ session: LoomPluginSession, entryID: String, payload: Value?) {
        guard !session.context.point.background, session.active, let record = registry.record(session.id),
              let entry = record.manifest.extensions.first(where: { $0.id == entryID }) else { return }
        let sanitizedPayload: Value?
        if let payload, payload != .null {
            guard LoomRuntimeLimits.fitsValueBudget([payload], maximum: 4 * 1024),
                  let visible = PluginReadBackend.visible(payload, canSeePeer: session.canSeePeer) else { return }
            sanitizedPayload = visible
        } else {
            sanitizedPayload = nil
        }
        let message = session.context.message.flatMap { session.canSeePeer($0.peer.id) ? $0 : nil }
        let context: LoomPluginContext
        switch entry.point {
        case .floatingPanel:
            context = .floatingPanel(session.context.peer, message: message, payload: sanitizedPayload)
        case .sidePanel:
            guard let peer = session.context.peer else { return }
            context = .sidePanel(peer, message: message, payload: sanitizedPayload)
        default: return
        }
        showPanel?(LoomPluginContribution(pluginID: session.id, entry: entry), context)
    }

    fileprivate func surface(_ session: LoomPluginSession, point: LoomPluginPoint, entryID: String, payload: Value?,
                             gesture: LoomPluginGesture?) {
        guard let grant = point.surfacePermission else { return }
        guard let gesture, !session.context.point.background, session.active, session.checkCallBudget(),
              let record = registry.record(session.id),
              let entry = record.manifest.extensions.first(where: { $0.id == entryID && $0.point == point }) else {
            registry.access(session.id, permission: grant, operation: "open." + point.rawValue, allowed: false)
            return
        }
        var sanitizedPayload: Value?
        if let payload, payload != .null {
            guard LoomRuntimeLimits.fitsValueBudget([payload], maximum: 4 * 1024),
                  let visible = PluginReadBackend.visible(payload, canSeePeer: session.canSeePeer) else { return }
            sanitizedPayload = visible
        }
        let peer = session.context.peer.flatMap { session.canSeePeer($0.id) ? $0 : nil }
        let context: LoomPluginContext = point == .page ? .page(peer, payload: sanitizedPayload) : .modal(peer, payload: sanitizedPayload)
        showSurface?(LoomPluginContribution(pluginID: session.id, entry: entry), context, gesture)
    }

    fileprivate func openChat(_ session: LoomPluginSession, peerId: String, messageId: String?, call: LoomCall) {
        guard !session.context.point.background, session.active,
              session.context.point != .overlay || session.liveView?.runtime.isHandlingDirectInput == true else {
            call.reply(.bool(false))
            return
        }
        let wantsMessage = !(messageId ?? "").isEmpty
        let permission = wantsMessage || session.allows("messages.read") ? "messages.read" : "chats.read"
        guard session.authorize(permission, "plugin.openChat"),
              let parsedPeer = TelegramReadPeerID(peerId), parsedPeer.namespace != 3,
              let peer = LoomPluginPeer(parsedPeer.string), session.canSeePeer(peer.id) else {
            call.reply(.bool(false))
            return
        }
        let targetMessage: LoomPluginMessage?
        if let messageId, !messageId.isEmpty {
            guard let parsedMsg = TelegramReadMessageID(messageId),
                  parsedMsg.namespace != 2, parsedMsg.peer.namespace != 3,
                  parsedMsg.peer.string == peer.id else {
                call.reply(.bool(false))
                return
            }
            targetMessage = LoomPluginMessage(peer: peer, namespace: parsedMsg.namespace, id: parsedMsg.id)
        } else {
            targetMessage = nil
        }
        let opened = openChatAction?(peer, targetMessage) ?? false
        call.reply(.bool(opened))
    }

    fileprivate func openURL(_ session: LoomPluginSession, raw: String, call: LoomCall) {
        guard !session.context.point.background, session.checkCallBudget(), let record = registry.record(session.id),
              session.context.peer.map({ session.canSeePeer($0.id) }) ?? true, let url = Self.validatedExternalURL(raw),
              pendingPrompt == nil, let openURLAction else {
            call.reply(.bool(false))
            return
        }
        let linkGrant = Self.linkGrant(for: url, grants: record.grants)
        guard linkGrant.map({ session.authorize($0, "plugin.openURL.destination") }) == true,
              !Self.isTelegramLink(url) || telegramLinkAllowed?(url) == true else {
            call.reply(.bool(false))
            return
        }
        let prompt = UUID()
        pendingPrompt = prompt
        let generation = privacyGeneration
        openURLAction(record, url) { [weak self, weak session] allowed in
            guard let self, self.pendingPrompt == prompt else { return }
            self.pendingPrompt = nil
            guard let session, session.active, self.available, !call.isCancelled,
                  session.context.peer.map({ session.canSeePeer($0.id) }) ?? true,
                  self.privacyGeneration == generation else { call.reply(.bool(false)); return }
            self.registry.access(session.id, permission: "navigation", operation: "plugin.openURL", allowed: allowed)
            guard allowed, let openApprovedURL = self.openApprovedURL else { call.reply(.bool(false)); return }
            openApprovedURL(url, call)
        }
    }

    static func linkGrant(for url: URL, grants: Set<String>) -> String? {
        if url.scheme?.lowercased() == "tg" { return grants.contains("links:telegram") ? "links:telegram" : nil }
        guard let host = url.host?.lowercased() else { return nil }
        if telegramWebHost(host), grants.contains("links:telegram") { return "links:telegram" }
        let exact = "links:" + host
        if grants.contains(exact) { return exact }
        return grants.contains("links:*") ? "links:*" : nil
    }

    public static func isTelegramLink(_ url: URL) -> Bool {
        if url.scheme?.lowercased() == "tg" { return true }
        return url.host.map { telegramWebHost($0.lowercased()) } ?? false
    }

    static func telegramWebHost(_ host: String) -> Bool {
        ["t.me", "telegram.me", "telegram.dog"].contains(host)
    }

    static func validatedExternalURL(_ raw: String) -> URL? {
        guard raw.utf8.count <= 2048,
              raw.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && $0.value != 92 }),
              let parts = URLComponents(string: raw),
              let scheme = parts.scheme?.lowercased(),
              parts.user == nil, parts.password == nil,
              let url = parts.url else { return nil }
        switch scheme {
        case "http", "https":
            guard let host = parts.host?.lowercased(), LoomPluginManifest.domain(host) else { return nil }
            return url
        case "tg":
            guard let command = parts.host?.lowercased(), (1...32).contains(command.utf8.count),
                  command.utf8.allSatisfy({ (48...57).contains($0) || (97...122).contains($0) || $0 == 95 || $0 == 45 }),
                  command != "plugin", parts.fragment == nil, parts.port == nil else { return nil }
            return url
        default:
            return nil
        }
    }

    fileprivate func signalOverlays(_ session: LoomPluginSession, name: String, payload: Value?) {
        guard available, session.active, LoomPluginManifest.identifier(name.lowercased()), name.utf8.count <= 48 else { return }
        var sanitized: Value = .null
        if let payload, payload != .null {
            guard LoomRuntimeLimits.fitsValueBudget([payload], maximum: LoomPluginLimits.overlaySignalBytes),
                  let visible = PluginReadBackend.visible(payload, canSeePeer: session.canSeePeer) else { return }
            sanitized = visible
        }
        let targets = sessions.compactMap { item -> WeakSession? in
            guard let overlay = item.value, overlay !== session, overlay.id == session.id, overlay.active,
                  overlay.context.point == .overlay else { return nil }
            return item
        }
        guard !targets.isEmpty else { return }
        let now = uptime()
        let recent = (overlaySignals[session.id] ?? []).filter { now - $0 < 1 }
        guard recent.count < LoomPluginLimits.overlaySignalsPerSecond else {
            overlaySignals[session.id] = recent
            return
        }
        overlaySignals[session.id] = recent + [now]
        DispatchQueue.main.async {
            for target in targets { target.value?.receiveOverlaySignal(name, sanitized) }
        }
    }

    public func hasOpenOverlay(plugin id: String) -> Bool {
        sessions.contains { $0.value?.id == id && $0.value?.active == true && $0.value?.context.point == .overlay }
    }

    fileprivate func copyText(_ session: LoomPluginSession, text: String) {
        guard !session.context.point.background, session.active, session.liveView?.runtime.isHandlingDirectInput == true,
              session.context.peer.map({ session.canSeePeer($0.id) }) ?? true, !text.isEmpty, text.utf8.count <= 16 * 1024 else { return }
        guard session.authorize("clipboard", "plugin.copyText.destination") else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - (lastClipboardCopy[session.id] ?? -.infinity) >= 1 else {
            registry.access(session.id, permission: "clipboard", operation: "plugin.copyText", allowed: false)
            return
        }
        guard session.checkCallBudget() else { return }
        lastClipboardCopy[session.id] = now
        let copied: Bool
        if let copyTextAction {
            copied = copyTextAction(text)
        } else {
            NSPasteboard.general.clearContents()
            copied = NSPasteboard.general.setString(text, forType: .string)
        }
        registry.access(session.id, permission: "clipboard", operation: "plugin.copyText", allowed: copied)
    }

    fileprivate func snapshot(_ session: LoomPluginSession, viewId: String?, scale: Double?, call: LoomCall) {
        let grant = LoomPluginManifest.sharePermission
        guard available, !session.context.point.background, session.context.point != .overlay, session.active,
              let view = session.liveView, session.authorize(grant, "plugin.snapshot") else {
            call.reply(.null)
            return
        }
        let now = uptime()
        let pluginID = session.id
        let digest = session.digest
        guard snapshots.admits(plugin: pluginID, now: now) else {
            call.reply(.null)
            return
        }
        snapshots.begin(plugin: pluginID, now: now)
        DispatchQueue.main.async { [weak self, weak session, weak view] in
            guard let self else { return }
            guard self.available, let session, session.active, let view, session.liveView === view, !call.isCancelled else {
                self.snapshots.end(plugin: pluginID)
                call.reply(.null)
                return
            }
            view.updateNow()
            guard let image = LoomPluginSnapshotCapture.image(of: view, elementID: viewId, scale: scale) else {
                self.snapshots.end(plugin: pluginID)
                call.reply(.null)
                return
            }
            DispatchQueue.global(qos: .userInitiated).async {
                let png = LoomPluginSnapshotCapture.png(image)
                let preview = LoomPluginSnapshotCapture.preview(image)
                DispatchQueue.main.async { [weak self, weak session] in
                    guard let self else { return }
                    self.snapshots.end(plugin: pluginID)
                    guard let png, let preview, png.count <= LoomPluginLimits.snapshotBytes, self.available,
                          let session, session.active, !call.isCancelled,
                          self.registry.record(pluginID)?.digest == digest else {
                        call.reply(.null)
                        return
                    }
                    self.finishSnapshot(png, preview: preview, plugin: pluginID, digest: digest, call: call)
                }
            }
        }
    }

    private func finishSnapshot(_ png: Data, preview: CGImage, plugin pluginID: String, digest: String, call: LoomCall) {
        let handle = snapshots.insert(png, preview: preview, plugin: pluginID, digest: digest, now: uptime())
        DispatchQueue.main.asyncAfter(deadline: .now() + LoomPluginLimits.snapshotLifetime + 1) { [weak self] in
            guard let self else { return }
            self.snapshots.purge(now: self.uptime())
        }
        call.reply(.string(handle))
    }

    fileprivate func share(_ session: LoomPluginSession, content: Value, call: LoomCall) {
        let grant = LoomPluginManifest.sharePermission
        guard available, !session.context.point.background, session.context.point != .overlay, session.active,
              let view = session.liveView, let record = registry.record(session.id), let shareAction,
              session.authorize(grant, "plugin.share.content") else {
            call.reply(.bool(false))
            return
        }
        let now = uptime()
        let pluginID = session.id
        let digest = session.digest
        let actions = view.runtime.userActions
        let snapshots = self.snapshots
        guard actions > 0, actions != session.lastShareAction,
              ProcessInfo.processInfo.systemUptime - view.runtime.userActionUptime <= LoomPluginLimits.shareActionWindow,
              now - (lastShareCancel[pluginID] ?? -.infinity) >= LoomPluginLimits.shareCancelCooldown,
              pendingPrompt == nil,
              let request = LoomPluginShareRequest(content, pluginName: record.manifest.name, snapshot: { handle in
                  snapshots.item(handle, plugin: pluginID, digest: digest, now: now)
              }, peer: { peer in
                  (session.allows("chats.read") || session.allows("messages.read")) && session.canSeePeer(peer.id)
              }) else {
            registry.access(pluginID, permission: grant, operation: "plugin.share", allowed: false)
            call.reply(.bool(false))
            return
        }
        session.lastShareAction = actions
        let prompt = UUID()
        pendingPrompt = prompt
        shareAction(record, request) { [weak self, weak session] sent in
            guard let self, self.pendingPrompt == prompt else { return }
            self.pendingPrompt = nil
            if !sent { self.lastShareCancel[pluginID] = self.uptime() }
            self.registry.access(pluginID, permission: grant, operation: "plugin.share", allowed: sent)
            guard let session, session.active, !call.isCancelled else { return }
            call.reply(.bool(sent))
        }
    }

    fileprivate func pay(_ session: LoomPluginSession, link: Value?, call: LoomCall) {
        let grant = LoomPluginManifest.paymentsPermission
        let failed = Value.string(LoomPluginPaymentStatus.failed.rawValue)
        guard available, allowsNetwork, !session.context.point.background, session.context.point != .overlay, session.active,
              let view = session.liveView, let record = registry.record(session.id), let bot = record.manifest.bot,
              let paymentBackend, session.authorize(grant, "plugin.pay") else {
            call.reply(failed)
            return
        }
        let pluginID = session.id
        let digest = session.digest
        let actions = view.runtime.userActions
        guard actions > 0, actions != session.lastPayAction,
              ProcessInfo.processInfo.systemUptime - view.runtime.userActionUptime <= LoomPluginPayments.actionWindow,
              uptime() - (lastPaymentCancel[pluginID] ?? -.infinity) >= LoomPluginPayments.cancelCooldown,
              pendingPrompt == nil,
              let slug = link?.asString.flatMap(LoomPluginPayments.slug) else {
            registry.access(pluginID, permission: grant, operation: "plugin.pay", allowed: false)
            call.reply(failed)
            return
        }
        session.lastPayAction = actions
        let prompt = UUID()
        pendingPrompt = prompt
        let request = LoomPluginPaymentRequest(pluginID: pluginID, pluginName: record.manifest.name, slug: slug, bot: bot)
        let finish: (LoomPluginPaymentStatus) -> Void = { [weak self] status in
            guard let self, self.pendingPrompt == prompt else { return }
            self.pendingPrompt = nil
            if status == .cancelled { self.lastPaymentCancel[pluginID] = self.uptime() }
            self.registry.access(pluginID, permission: grant, operation: "plugin.pay", allowed: status == .paid)
            guard !call.isCancelled else { return }
            call.reply(.string(status.rawValue))
        }
        _ = LoomPluginPayments.check(slug: slug, bot: bot, backend: paymentBackend) { [weak self, weak session] refusal in
            guard let self, self.pendingPrompt == prompt else { return }
            guard refusal == nil, self.available, let session, session.active, !call.isCancelled,
                  self.registry.record(pluginID)?.digest == digest, session.allows(grant) else {
                finish(.failed)
                return
            }
            paymentBackend.present(request) { status in
                if Thread.isMainThread { finish(status) } else { DispatchQueue.main.async { finish(status) } }
            }
        }
    }

    @discardableResult
    fileprivate func deliverNotification(_ session: LoomPluginSession, text: String) -> Bool {
        guard LoomPluginManifest.display(text, limit: 240), session.authorize("notifications", "notify") else { return false }
        return presentNotification(pluginID: session.id, name: session.manifest.name, text: text, now: nowProvider())
    }

    private func canDeliverNotification(pluginID: String, now: Date) -> Bool {
        (lastPluginNotification.map { now.timeIntervalSince($0) >= 1 } ?? true) &&
            (lastNotification[pluginID].map { now.timeIntervalSince($0) >= 30 } ?? true)
    }

    private func presentNotification(pluginID: String, name: String, text: String, now: Date) -> Bool {
        guard available, canDeliverNotification(pluginID: pluginID, now: now), let showNotification else { return false }
        lastPluginNotification = now
        lastNotification = lastNotification.filter { now.timeIntervalSince($0.value) < 30 }
        lastNotification[pluginID] = now
        showNotification("Plugin · " + name, text)
        return true
    }

    fileprivate func scheduleNotification(_ session: LoomPluginSession, id: String, fireAt: Int, title: String, body: String?, call: LoomCall) {
        guard session.authorize("notifications", "plugin.scheduleNotification"),
              LoomPluginManifest.display(id, limit: 64), !id.contains("/"),
              LoomPluginManifest.display(title, limit: 120),
              body.map({ $0.isEmpty || LoomPluginManifest.display($0, limit: 240) }) ?? true,
              (1...253_402_300_799).contains(fireAt) else {
            call.reply(.bool(false))
            return
        }
        let item = LoomPluginScheduledNotification(id: id, fireAt: fireAt, title: title, body: body?.isEmpty == true ? nil : body)
        let date = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(fireAt)))
        let fields = [
            TelegramWritePreviewField(label: "Schedule or replace plugin notification", value: id),
            TelegramWritePreviewField(label: "Delivery time (UTC)", value: date),
            TelegramWritePreviewField(label: "Title", value: title),
            TelegramWritePreviewField(label: "Body", value: body ?? "")
        ]
        confirmMutation(session, fields: fields) { [weak self, weak session] allowed in
            guard allowed, let self, let session, session.allows("notifications"), !call.isCancelled else {
                call.reply(.bool(false))
                return
            }
            let stored = (try? self.registry.scheduleNotification(item, plugin: session.id, digest: session.digest)) ?? false
            if stored {
                self.notifyScheduledNotificationsChanged(plugin: session.id)
                self.refreshTimers()
            }
            call.reply(.bool(stored))
        }
    }

    fileprivate func cancelNotification(_ session: LoomPluginSession, id: String) {
        guard session.authorize("notifications", "plugin.cancelNotification"),
              let item = registry.scheduledNotifications(plugin: session.id).first(where: { $0.id == id }) else { return }
        let field = TelegramWritePreviewField(label: "Cancel plugin notification", value: "\(item.title) (\(item.id))")
        confirmMutation(session, fields: [field]) { [weak self, weak session] allowed in
            guard allowed, let self, let session, session.allows("notifications"),
                  self.registry.scheduledNotifications(plugin: session.id).contains(item) else { return }
            try? self.registry.cancelNotification(id, plugin: session.id, digest: session.digest)
            self.notifyScheduledNotificationsChanged(plugin: session.id)
            self.refreshTimers()
        }
    }

    fileprivate func authorizeMuteSchedule(_ session: LoomPluginSession, peerIds: [String], startMinute: Int, endMinute: Int, call: LoomCall) {
        guard !session.context.point.background, session.active, let record = registry.record(session.id),
              session.authorize("chats.mute.scheduled", "plugin.authorizeMuteSchedule"),
              (1...32).contains(peerIds.count),
              (0...1439).contains(startMinute), (0...1439).contains(endMinute) else {
            call.reply(.bool(false))
            return
        }
        var peers: [LoomPluginPeer] = []
        var seen = Set<String>()
        for raw in peerIds {
            guard let parsed = TelegramReadPeerID(raw), parsed.namespace != 3,
                  let peer = LoomPluginPeer(parsed.string), isPeerVisible(peer) else {
                call.reply(.bool(false))
                return
            }
            if seen.insert(peer.id).inserted { peers.append(peer) }
        }
        guard !peers.isEmpty, pendingPrompt == nil, let authorizeMuteScheduleAction else {
            call.reply(.bool(false))
            return
        }
        let prompt = UUID()
        pendingPrompt = prompt
        let generation = privacyGeneration
        authorizeMuteScheduleAction(record, peers, startMinute, endMinute) { [weak self, weak session] allowed in
            guard let self, self.pendingPrompt == prompt else { return }
            self.pendingPrompt = nil
            guard let session, session.active, !call.isCancelled else { return }
            let maySave = allowed && self.available && generation == self.privacyGeneration &&
                session.allows("chats.mute.scheduled") && peers.allSatisfy(self.isPeerVisible)
            let saved: Bool
            if maySave {
                let policy = LoomPluginScheduledMutePolicy(peerIds: peers.map(\.id), startMinute: startMinute, endMinute: endMinute)
                saved = ((try? self.registry.setScheduledMutePolicy(policy, plugin: session.id, digest: session.digest)) != nil)
            } else {
                saved = false
            }
            self.registry.access(session.id, permission: "chats.mute.scheduled", operation: "plugin.authorizeMuteSchedule", allowed: saved)
            call.reply(.bool(saved))
        }
    }

    public func checkDueScheduledNotifications() {
        let now = nowProvider()
        guard available, showNotification != nil,
              let due = registry.popDueNotification(now: Int(now.timeIntervalSince1970), canDeliver: {
                  canDeliverNotification(pluginID: $0, now: now)
              }) else { return }
        let notification = due.notification
        let text = notification.body.map { "\(notification.title) — \($0)" } ?? notification.title
        _ = presentNotification(pluginID: due.pluginID, name: due.pluginName, text: text, now: now)
        notifyScheduledNotificationsChanged(plugin: due.pluginID)
        refreshTimers()
    }

    private func notifyScheduledNotificationsChanged(plugin id: String) {
        for item in sessions where item.value?.id == id {
            item.value?.scheduledNotificationsChanged()
        }
    }

    private func invalidate(_ id: String) {
        for item in sessions where item.value?.id == id { item.value?.cancel() }
        snapshots.remove(plugin: id)
        lastShareCancel[id] = nil
        lastPaymentCancel[id] = nil
        background[id] = nil
        lastPrompt[id] = nil
        lastMessageDispatch = lastMessageDispatch.filter { !$0.key.hasPrefix(id + ":") }
        clearPendingEventBatches(pluginID: id)
        backgroundEventHistory[id] = nil
        if registry.record(id) == nil {
            writeJournal.removePlugin(id)
            eventBus.removeQuota(for: id)
        }
        didInvalidate?(id)
    }

    private func refreshTimers() {
        var active = Set<String>()
        if !suspended {
            for item in contributions(LoomPluginPoint.timer) {
                guard let interval = registry.record(item.pluginID)?.manifest.extensions.first(where: { $0.id == item.entryID })?.interval else { continue }
                let key = item.pluginID + ":" + item.entryID + ":" + String(interval)
                active.insert(key)
                if timers[key] == nil {
                    let timer = Timer(timeInterval: TimeInterval(interval), repeats: true) { [weak self] _ in
                        self?.runBackground(item, context: .timer)
                    }
                    timer.tolerance = min(5, TimeInterval(interval) / 10)
                    RunLoop.main.add(timer, forMode: .default)
                    timers[key] = timer
                }
            }
        }
        for key in timers.keys where !active.contains(key) { timers.removeValue(forKey: key)?.invalidate() }
        let hasScheduled = available && registry.records.contains {
            $0.enabled && $0.grants.contains("notifications") && !($0.scheduledNotifications ?? []).isEmpty
        }
        if hasScheduled {
            if scheduledNotificationTimer == nil {
                let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
                    self?.checkDueScheduledNotifications()
                }
                timer.tolerance = 0.25
                RunLoop.main.add(timer, forMode: .default)
                scheduledNotificationTimer = timer
            }
        } else {
            scheduledNotificationTimer?.invalidate()
            scheduledNotificationTimer = nil
        }
    }

    func runBackground(_ item: LoomPluginContribution, context: LoomPluginContext) {
        guard background[item.pluginID] == nil, let session = try? open(item, context: context) else { return }
        background[item.pluginID] = session
        session.run { [weak self, weak session] in
            if self?.background[item.pluginID] === session { self?.background[item.pluginID] = nil }
        }
    }

    public static var allowedViews: [String] { LoomSandboxViews.allowedViews(.plugin) }

    public static func sandboxedTheme(_ theme: LoomTheme) -> LoomTheme {
        var sandboxed = theme
        let icons = LoomAddonPrelude.icons
        if let images = theme.images {
            sandboxed.images = { name in icons.contains(name) ? images(name) : nil }
        }
        if let prefetch = theme.prefetchImages {
            sandboxed.prefetchImages = { names in prefetch(names.filter { icons.contains($0) }) }
        }
        return sandboxed
    }

    public static func validate(_ doc: Document, manifest: LoomPluginManifest, documentID: String, trust: LoomTrust = .user) throws {
        let uses = manifest.extensions.filter { $0.document == documentID }
        let background = uses.contains { $0.point.background }
        if uses.contains(where: { $0.point == .overlay }) {
            try validate(doc, manifest: manifest, overlay: true, trust: trust)
            guard background || uses.contains(where: { !$0.point.background && $0.point != .overlay }) else { return }
        }
        try validate(doc, manifest: manifest, background: background, trust: trust)
    }

    public static func validate(_ doc: Document, manifest: LoomPluginManifest, background: Bool = false, overlay: Bool = false, trust: LoomTrust = .user) throws {
        let profile: LoomSandboxViews.Profile = background ? .pluginBackground : (overlay ? .overlay : .plugin)
        if let violation = LoomSandboxViews.violation(doc, profile: profile) {
            throw LoomPluginError.denied(violation)
        }
        if overlay, !background { try LoomPluginOverlayProfile.validate(doc) }
        let budget = LoomPluginBudget.engine(manifest.minimumEngineVersion)
        if let overrun = budget.overrun(doc), LoomPluginBudget.doubled.overrun(doc) == nil {
            throw budget.refusal("The document exceeds its complexity budget with \(overrun)", fitsDoubled: true)
        }
        guard budget.overrun(doc) == nil, doc.vectors.isEmpty,
              doc.actions.allSatisfy({ Self.safe($0.ops, background: background) }), LoomRuntimeLimits.fitsValueBudget(doc.state.map(\.initial)) else {
            throw LoomPluginError.budget("Document uses unsupported views, timers or exceeds its complexity budget")
        }
        if trust == .app {
            guard LoomPluginRecord.allowsAppTrust else { throw LoomPluginError.denied("App access is available only in Debug builds") }
            if let diagnostic = LoomPluginLibraries.appDeclarations().violation(doc, trust: .app) { throw LoomPluginError.denied(diagnostic) }
        } else if let diagnostic = LoomPluginLibraries.declarations().violation(doc, trust: .user) {
            throw LoomPluginError.denied(diagnostic)
        }
        let grant = manifest.requestedGrants
        if LoomPluginReview.usesModelAssets(doc), !grant.contains(LoomPluginManifest.modelAssetsPermission) {
            throw LoomPluginError.denied("Declare assets.3d to use Model")
        }
        if LoomPluginReview.usesAudio(doc), !grant.contains(LoomPluginManifest.audioPermission) {
            throw LoomPluginError.denied("Declare audio to play sounds")
        }
        try LoomPluginReview.validateScopes(doc, grants: grant)
        for name in doc.functions {
            if name == "plugin.openURL" && manifest.linkAllowlist.isEmpty {
                throw LoomPluginError.denied("Declare link destinations to call plugin.openURL")
            }
            if name == "plugin.copyText" && !grant.contains("clipboard") {
                throw LoomPluginError.denied("Declare clipboard to call plugin.copyText")
            }
            if (name == "plugin.snapshot" || name == "plugin.share") && !grant.contains(LoomPluginManifest.sharePermission) {
                throw LoomPluginError.denied("Declare share to call \(name)")
            }
            if name.hasPrefix("telegram.") && !TelegramReadLibrary.isFunctionAuthorized(name, grants: grant) {
                if let telegram = TelegramReadLibrary.requiredPermission(forFunction: name) {
                    throw LoomPluginError.denied("Declare \(telegram) to call \(name)")
                }
                throw LoomPluginError.denied("Declare a write permission to call \(name)")
            }
            if name.hasPrefix("store.") && !grant.contains("store") { throw LoomPluginError.denied("Declare store to call \(name)") }
            if name.hasPrefix("network.") && manifest.networkAllowlist.isEmpty { throw LoomPluginError.denied("Declare network domains to call \(name)") }
            if name.hasPrefix("socket.") && manifest.socketAllowlist.isEmpty {
                throw LoomPluginError.denied("Declare socket:<host> permissions to call \(name)")
            }
            if name.hasPrefix("socket.") && (background || overlay) {
                throw LoomPluginError.denied("\(name) runs only in pages, tabs, panels, windows and other foreground views")
            }
            if name.hasPrefix("bot.") && (manifest.bot == nil || !grant.contains(LoomPluginManifest.botPermission)) {
                throw LoomPluginError.denied("Declare a bot and the bot.call permission to call \(name)")
            }
            if name == "plugin.pay" && (manifest.bot == nil || !grant.contains(LoomPluginManifest.paymentsPermission)) {
                throw LoomPluginError.denied("Declare a bot and the payments permission to call plugin.pay")
            }
            if ["plugin.notify", "plugin.scheduleNotification", "plugin.cancelNotification", "plugin.scheduledNotifications"].contains(name) && !grant.contains("notifications") {
                throw LoomPluginError.denied("Declare notifications to call \(name)")
            }
            if name == "plugin.currentChat" && !grant.contains("chats.read") && !grant.contains("messages.read") {
                throw LoomPluginError.denied("Declare chats.read or messages.read to call plugin.currentChat")
            }
            if name == "plugin.openChat" && !grant.contains("chats.read") && !grant.contains("messages.read") {
                throw LoomPluginError.denied("Declare chats.read or messages.read to call plugin.openChat")
            }
            if name == "plugin.authorizeMuteSchedule" && !grant.contains("chats.mute.scheduled") {
                throw LoomPluginError.denied("Declare chats.mute.scheduled to call plugin.authorizeMuteSchedule")
            }
            for (function, point) in [("plugin.openPage", LoomPluginPoint.page), ("plugin.openModal", .modal)] where name == function {
                guard let required = point.surfacePermission, grant.contains(required),
                      manifest.extensions.contains(where: { $0.point == point }) else {
                    throw LoomPluginError.denied("Declare \(point.surfacePermission ?? "") and a \(point.rawValue) extension to call \(name)")
                }
            }
            if name == "plugin.overlay" && !manifest.extensions.contains(where: { $0.point == .overlay }) {
                throw LoomPluginError.denied("Declare an overlay extension to call plugin.overlay")
            }
            if name == "plugin.setBadge" && !manifest.extensions.contains(where: { $0.point == .chatListBadge }) {
                throw LoomPluginError.denied("Declare a chatListBadge extension to call plugin.setBadge")
            }
        }
    }

    private static func safe(_ ops: [ActionOp], background: Bool) -> Bool {
        ops.count <= 128 && ops.allSatisfy {
            switch $0 {
            case .timer: return !background
            case let .animate(_, inner): return safe(inner, background: background)
            case let .ifElse(_, yes, no): return safe(yes, background: background) && safe(no, background: background)
            default: return true
            }
        }
    }

    private struct WeakSession {
        weak var value: LoomPluginSession?
        init(_ value: LoomPluginSession) { self.value = value }
    }
}

public struct LoomPluginEvent: Equatable {
    public let time: Date
    public let name: String
    public let args: [Value]
}

public final class LoomPluginSession: LoomRuntimeDelegate {
    public let manifest: LoomPluginManifest
    public private(set) var context: LoomPluginContext
    public var id: String { manifest.id }
    public let digest: String
    public private(set) var active = true
    public private(set) var recentEvents: [LoomPluginEvent] = []
    public var onCancel: (() -> Void)?
    fileprivate weak var owner: LoomPluginRuntime?
    private let registry: LoomPluginRegistry
    private let package: LoomPluginPackage
    private let document: Document
    private weak var runtime: LoomRuntime?
    private weak var view: LoomView?
    private var headless: LoomRuntime?
    private var completion: (() -> Void)?
    private var watchdog: DispatchWorkItem?
    private var cadence = ProcessInfo.processInfo.systemUptime
    private var calls = 0
    private var slowFrames = 0
    private var slowWarned = false
    private var queued = false
    private var faulted = false
    private var pendingReads = Set<UUID>()
    private var writeConfirmer: PluginWriteConfirmer?
    private var memoryTracker: TelegramPluginMemoryTracker?
    private var activeLocale: Locale = .current
    private var grantEmitters: [UUID: (Value) -> Void] = [:]
    private var currentChatEmitters: [UUID: (Value) -> Void] = [:]
    private var scheduledNotificationEmitters: [UUID: (Value) -> Void] = [:]
    fileprivate var lastShareAction: UInt64 = 0
    fileprivate var lastPayAction: UInt64 = 0
    weak var composer: LoomPluginComposer?
    weak var hostChrome: LoomPluginFloatingChrome?
    private(set) var chromeInsets = LoomPluginChromeInsets.none
    private var chromeInsetEmitters: [UUID: (Value) -> Void] = [:]

    init(owner: LoomPluginRuntime, package: LoomPluginPackage, document: Document, context: LoomPluginContext) {
        self.owner = owner
        self.registry = owner.registry
        self.manifest = package.manifest
        self.digest = package.digest
        self.package = package
        self.document = context.point == .overlay ? LoomPluginOverlayProfile.clearingRoot(document) : document
        self.context = context
    }

    deinit {
        watchdog?.cancel()
        runtime?.cancelScheduledActions()
        runtime?.cancelPendingAwaits()
        runtime?.stopSources()
        if active { registry.endExecution(id) }
    }

    fileprivate var usesTelegram: Bool {
        document.functions.contains { $0.hasPrefix("telegram.") }
    }

    fileprivate var usesImages: Bool { document.nodes.contains { $0.kind == .image } }

    public var liveView: LoomView? { view }

    func canSeePeer(_ identifier: String) -> Bool {
        guard active, !faulted, let peer = LoomPluginPeer(identifier) else { return false }
        guard let owner, owner.available else { return false }
        return owner.canExpose(peer)
    }

    var runtimeAvailable: Bool { owner?.available == true }

    var socketHub: LoomPluginSockets? { owner?.allowsNetwork == true && owner?.available == true ? owner?.sockets : nil }

    func composerLayoutChanged() {
        owner?.composerLayoutChanged?()
    }

    func chromeInsetsChanged(_ insets: LoomPluginChromeInsets) {
        guard insets != chromeInsets else { return }
        chromeInsets = insets
        let value = insets.value
        for emit in chromeInsetEmitters.values { emit(value) }
        composerLayoutChanged()
    }

    func composerCommand(_ text: String) {
        guard active, !faulted, let view else { return }
        if view.handle("composerCommand", [.string(text)], directInput: true) { view.updateNow() }
    }

    func composerInput(_ text: String) {
        guard active, !faulted, let view else { return }
        if view.handle("composerInput", [.string(text)]) { view.updateNow() }
    }

    func composerKey(_ name: String, text: String) -> Bool {
        guard active, !faulted, let view else { return false }
        return view.handleTaking("composerKey", [.string(name), .string(text)], directInput: true)
    }

    func composerDidLeave() {
        guard active, !faulted, let view else { return }
        if view.handle("composerLeave") { view.updateNow() }
    }

    func composerDidSend(_ peer: LoomPluginPeer) {
        guard active, !faulted, let view else { return }
        if view.handle("composerSent", [.string(peer.id)]) { view.updateNow() }
    }

    func currentChatChanged() {
        guard active, !currentChatEmitters.isEmpty else { return }
        let value = currentChatValue()
        for emit in currentChatEmitters.values { emit(value) }
    }

    private func currentChatValue() -> Value {
        guard allows("chats.read") || allows("messages.read"), let owner, let current = owner.currentScreen,
              owner.canExpose(.chatMenu(current.peer)) else { return .null }
        return .record(["peerId": .string(current.peer.id), "screen": .string(current.screen)])
    }

    func allows(_ permission: String) -> Bool {
        active && !faulted && owner?.registry.allows(permission, plugin: id, digest: digest) == true
    }

    func authorize(_ permission: String, _ operation: String) -> Bool {
        guard active, let owner else { return false }
        let allowed = allows(permission) && owner.canExpose(context)
        owner.registry.access(id, permission: permission, operation: operation, allowed: allowed)
        return withinCallBudget() && allowed
    }

    fileprivate func checkCallBudget() -> Bool {
        withinCallBudget()
    }

    private func withinCallBudget() -> Bool {
        guard active, !faulted else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        if now - cadence >= 1 { calls = 0; cadence = now }
        calls += 1
        if calls > 60 { fault("Too many capability calls"); return false }
        return true
    }

    static let rememberedPrefix = "remembered."

    static func rememberedKey(_ key: String) -> String? {
        LoomPluginManifest.identifier(key.lowercased()) && key.utf8.count <= 32 ? rememberedPrefix + key : nil
    }

    fileprivate func receiveOverlaySignal(_ name: String, _ payload: Value) {
        guard active, !faulted, context.point == .overlay, let view else { return }
        let start = ProcessInfo.processInfo.systemUptime
        view.handle("overlay", [.string(name), payload])
        view.updateNow()
        check(milliseconds: (ProcessInfo.processInfo.systemUptime - start) * 1000)
    }

    public func reinvoke(_ nextContext: LoomPluginContext) {
        guard active, !faulted, nextContext.point == context.point,
              owner?.canExpose(nextContext) == true else { return }
        context = nextContext
        let value = context.value(allows)
        recordContext()
        view?.publish("context", value)
        view?.handle("invoke", [value])
        view?.updateNow()
    }

    func permissionsChanged() {
        guard active, owner?.canExpose(context) == true, let runtime else { return }
        recordContext()
        runtime.publish("context", context.value(allows))
        let snapshot = currentGrantsValue()
        for emit in grantEmitters.values { emit(snapshot) }
        scheduledNotificationsChanged()
        composer?.revalidate()
        runtime.activateSources()
        if let view, !package.importedModels.isEmpty, allows(LoomPluginManifest.modelAssetsPermission) {
            view.updateNow()
        }
    }

    func scheduledNotificationsChanged() {
        guard active else { return }
        let snapshot = currentScheduledNotificationsValue()
        for emit in scheduledNotificationEmitters.values { emit(snapshot) }
    }

    private func currentScheduledNotificationsValue() -> Value {
        guard allows("notifications") else { return .list([]) }
        return .list(registry.scheduledNotifications(plugin: id).map { item in
            var fields: [String: Value] = [
                "id": .string(item.id),
                "at": .int(item.fireAt),
                "title": .string(item.title)
            ]
            if let body = item.body { fields["body"] = .string(body) }
            return .record(LoomRecord(fields))
        })
    }

    private func currentGrantsValue() -> Value {
        let granted = manifest.requestedGrants.filter { allows($0) }.sorted()
        return .list(granted.map(Value.string))
    }

    private func sessionTheme(_ theme: LoomTheme) -> LoomTheme {
        let sandboxed = LoomPluginRuntime.sandboxedTheme(theme)
        return context.point == .overlay ? LoomPluginOverlayProfile.clearTheme(sandboxed) : sandboxed
    }

    func uiContext(theme: LoomTheme) -> LoomUIContext {
        let table = localizedTable(activeLocale)
        var ui = LoomUIContext(theme: sessionTheme(theme), localize: { table[$0] ?? $0 })
        ui.locale = activeLocale
        ui.format = Self.pluralFormatter(table: table, locale: activeLocale)
        ui.libraries = view?.runtime.libraries ?? libraries()
        LoomSandboxNatives.installed.apply(to: &ui)
        return ui
    }

    public func makeView(theme: LoomTheme, locale requested: Locale? = nil, frame: CGRect) -> LoomView? {
        guard active, runtime == nil, owner?.canExpose(context) == true else { return nil }
        let locale = requested ?? owner?.appLocale() ?? .current
        activeLocale = locale
        let table = localizedTable(locale)
        var ui = LoomUIContext(theme: sessionTheme(theme), localize: { table[$0] ?? $0 })
        ui.locale = locale
        ui.format = Self.pluralFormatter(table: table, locale: locale)
        ui.libraries = libraries()
        LoomSandboxNatives.installed.apply(to: &ui)
        let start = ProcessInfo.processInfo.systemUptime
        let images = LoomPluginImages(
            files: package.files,
            hostProvider: owner?.hostImageProvider,
            canSeePeer: { [weak self] in self?.canSeePeer($0) ?? false },
            allows: { [weak self] in self?.allows($0) ?? false }
        )
        let models = LoomPluginModels(scope: package.digest, models: package.importedModels) { [weak self] in
            self?.allows(LoomPluginManifest.modelAssetsPermission) == true
        }
        let view = LoomView(document: document, context: ui, initialState: ["context": context.value(allows)], frame: frame,
                            images: images, models: models, trust: package.trust, startsSources: false, rendersInitially: false)
        if context.point == .overlay { view.backgroundToken = "clear" } else {
            view.effectBudget = context.point.hostsGames ? .pluginGame : .plugin
            view.routesKeys = true
            view.routesShortcutKeys = true
        }
        view.hapticBudget = .plugin
        view.shapesOffMain = false
        view.inputCaptureHint = owner?.inputCaptureHint
        view.sounds = LoomPluginSounds(scope: package.digest, sounds: package.importedSounds) { [weak self] in
            self?.allows(LoomPluginManifest.audioPermission) == true
        }
        self.view = view
        runtime = view.runtime
        view.runtime.defaultAwaitTimeout = 45
        view.onUpdate = { [weak self] metrics in
            self?.check(milliseconds: metrics.lastFlush + metrics.lastLayout + metrics.lastRender)
        }
        view.onEmit = { [weak self] name, args in
            self?.recordEvent(name, args)
        }
        recordContext()
        view.startSources()
        view.handle("invoke", [context.value(allows)])
        view.updateNow()
        check(milliseconds: (ProcessInfo.processInfo.systemUptime - start) * 1000)
        guard active, !faulted else { return nil }
        return view
    }

    public func run(_ done: @escaping () -> Void) {
        guard active, runtime == nil, completion == nil else { done(); return }
        completion = done
        let timer = DispatchWorkItem { [weak self] in self?.fault("Background extension exceeded its deadline") }
        watchdog = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: timer)
        if allows("store"), document.functions.contains(where: { $0.hasPrefix("store.") }) {
            registry.storeSession(id).prepare { [weak self] in
                if Thread.isMainThread { self?.invokeBackground() }
                else { DispatchQueue.main.async { [weak self] in self?.invokeBackground() } }
            }
        } else {
            invokeBackground()
        }
    }

    private func invokeBackground() {
        guard active, !faulted, owner?.canExpose(context) == true else { cancel(); return }
        let started = ProcessInfo.processInfo.systemUptime
        let locale = owner?.appLocale() ?? .current
        let table = localizedTable(locale)
        let environment = PluginBackgroundEnvironment(table: table, locale: locale,
                                                      formatter: Self.pluralFormatter(table: table, locale: locale))
        let runtime = LoomRuntime(document: document, environment: environment, initialState: ["context": context.value(allows)],
                                  lazy: false, libraries: libraries(), trust: package.trust)
        headless = runtime
        self.runtime = runtime
        runtime.defaultAwaitTimeout = 2
        runtime.delegate = self
        recordContext()
        runtime.activateSources()
        runtime.handle("invoke", [context.value(allows)])
        _ = runtime.flush()
        check(milliseconds: (ProcessInfo.processInfo.systemUptime - started) * 1000, strict: true)
        if pendingReads.isEmpty, runtime.pendingAwaitCount == 0 { cancel() }
    }

    fileprivate func beginRead() -> UUID? {
        guard context.point.background else { return nil }
        let token = UUID()
        pendingReads.insert(token)
        return token
    }

    fileprivate func endRead(_ token: UUID?) {
        guard active, let token, pendingReads.remove(token) != nil, let runtime = headless else { return }
        loomRuntimeNeedsFlush(runtime)
    }

    public func cancel() {
        guard active else { return }
        active = false
        registry.endExecution(id)
        if context.point.requiresGesture { owner?.surfaceClosed(self) }
        composer?.close()
        watchdog?.cancel()
        watchdog = nil
        runtime?.stopSources()
        runtime?.cancelScheduledActions()
        runtime?.cancelPendingAwaits()
        runtime?.delegate = nil
        view?.removeFromSuperview()
        headless = nil
        pendingReads.removeAll()
        let cancel = onCancel
        onCancel = nil
        cancel?()
        let done = completion
        completion = nil
        done?()
    }

    public func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
        recordEvent(name, args)
    }

    private func recordEvent(_ name: String, _ args: [Value]) {
        recentEvents.append(LoomPluginEvent(time: Date(), name: name, args: args))
        if recentEvents.count > 40 { recentEvents.removeFirst(recentEvents.count - 40) }
    }
    public func loomRuntimeWillScheduleActions(_ runtime: LoomRuntime) {}

    public func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {
        guard !queued else { return }
        queued = true
        DispatchQueue.main.async { [weak self] in
            guard let self, self.active, let runtime = self.headless else { return }
            self.queued = false
            let start = ProcessInfo.processInfo.systemUptime
            _ = runtime.flush()
            self.check(milliseconds: (ProcessInfo.processInfo.systemUptime - start) * 1000, strict: true)
            if self.pendingReads.isEmpty, runtime.pendingAwaitCount == 0 { self.cancel() }
        }
    }

    private func recordContext() {
        if context.peer != nil {
            let permission = allows("messages.read") ? "messages.read" : "chats.read"
            if allows(permission) { _ = authorize(permission, "context." + context.point.rawValue) }
        }
    }

    private func check(milliseconds: Double, strict: Bool = false) {
        guard active, let runtime else { return }
        if let exceeded = runtime.exceeded { fault(exceeded); return }
        let elementLimit: Int
        switch context.point {
        case .chatInputAccessory: elementLimit = LoomPluginLimits.accessoryLiveElements
        case .overlay: elementLimit = LoomPluginLimits.overlayLiveElements
        default: elementLimit = LoomPluginLimits.liveElements
        }
        if runtime.liveElements > elementLimit {
            fault("Extension exceeded its memory budget: more than \(elementLimit) elements on screen at once; use List in a ScrollView or show fewer rows")
            return
        }
        if !LoomRuntimeLimits.fitsValueBudget(runtime.slots, maximum: LoomPluginLimits.stateBytes) {
            fault("Extension exceeded its memory budget: more than \(LoomPluginLimits.stateBytes / (1024 * 1024)) MB kept in state; keep fewer items")
            return
        }
        slowFrames = milliseconds > LoomPluginLimits.slowUpdateMilliseconds ? slowFrames + 1 : 0
        let tooSlow = milliseconds > LoomPluginLimits.maxUpdateMilliseconds || (strict && milliseconds > LoomPluginLimits.maxStrictUpdateMilliseconds)
        if tooSlow || slowFrames >= LoomPluginLimits.slowUpdatesInARow { warnSlow(milliseconds) }
    }

    static let maxTelegramResponseBytes = LoomPluginLimits.telegramResponseBytes

    fileprivate func dropOversized(_ source: String) {
        guard active else { return }
        let notice = "\(source) returned more than \(LoomPluginLimits.telegramResponseBytes / (1024 * 1024)) MB and was skipped; ask it for fewer items."
        DispatchQueue.main.async { [weak owner, id, digest] in
            guard let owner, owner.registry.record(id)?.digest == digest else { return }
            owner.registry.notify(id, notice: notice)
        }
    }

    private func warnSlow(_ milliseconds: Double) {
        guard active, !slowWarned else { return }
        slowWarned = true
        let notice = "Extension updates are slow (\(Int(milliseconds)) ms); it keeps running, but the app may feel less smooth while it is open."
        DispatchQueue.main.async { [weak owner, id, digest] in
            guard let owner, owner.registry.record(id)?.digest == digest else { return }
            owner.registry.notify(id, notice: notice)
        }
    }

    fileprivate func fault(_ notice: String) {
        guard active, !faulted else { return }
        faulted = true
        DispatchQueue.main.async { [weak owner, id, digest] in
            guard let owner, owner.registry.record(id)?.digest == digest else { return }
            owner.registry.quarantine(id, notice: notice)
        }
    }

    private func libraries() -> LoomLibraries {
        let plugin = LoomLibraries([LoomPluginLibraries.plugin, LoomPluginLibraries.network, LoomPluginLibraries.bot, LoomPluginLibraries.socket]).merged(with: .standard)
        let result = package.trust == .app ? (owner?.appLibraries?().merged(with: plugin) ?? plugin).refusingSensitive() : plugin
        result.implementAsync("plugin.request") { [weak self] args, call in
            guard let self, let grant = args.first?.asString, let owner = self.owner else { call.fail(.string("permissionUnavailable")); return }
            owner.ask(self, grant: grant, call: call)
        }
        result.implementAsync("plugin.confirm") { [weak self] args, call in
            guard let self, args.count >= 2, let owner = self.owner else { call.fail(.string("confirmUnavailable")); return }
            let title = args[0].text
            let message = args[1].text
            let button = args.count > 2 && !args[2].text.isEmpty ? args[2].text : "Confirm"
            let destructive = args.count > 3 ? args[3].isTruthy : false
            owner.confirm(self, title: title, message: message, button: button, destructive: destructive, call: call)
        }
        result.implementSource("plugin.currentChat") { [weak self] _, _, emit in
            guard let self else { return {} }
            let token = UUID()
            self.currentChatEmitters[token] = emit
            emit(self.currentChatValue())
            return { [weak self] in self?.currentChatEmitters.removeValue(forKey: token) }
        }
        result.implementSource("plugin.chromeInsets") { [weak self] _, _, emit in
            guard let self else { return {} }
            let token = UUID()
            self.chromeInsetEmitters[token] = emit
            emit(self.chromeInsets.value)
            return { [weak self] in self?.chromeInsetEmitters.removeValue(forKey: token) }
        }
        result.implementSource("plugin.grants") { [weak self] _, _, emit in
            guard let self else { return {} }
            let token = UUID()
            self.grantEmitters[token] = emit
            emit(self.currentGrantsValue())
            return { [weak self] in self?.grantEmitters.removeValue(forKey: token) }
        }
        result.implementAction("plugin.remember") { [weak self] args, _ in
            guard let self, self.active, !self.faulted, args.count > 1, let key = args.first?.asString,
                  let stored = Self.rememberedKey(key), self.withinCallBudget() else { return }
            let value = args[1]
            guard value == .null || LoomStoreCodec.encode(value, limit: LoomPluginLimits.rememberedValueBytes) != nil else { return }
            let space = self.registry.storeSession(self.id)
            space.prepare {
                if value == .null {
                    space.apply([.remove(stored)]) { _, _ in }
                    return
                }
                let kept = space.keys(prefix: Self.rememberedPrefix)
                guard kept.contains(stored) || kept.count < LoomPluginLimits.rememberedKeys else { return }
                space.apply([.set(stored, value)]) { _, _ in }
            }
        }
        result.implementSource("plugin.recall") { [weak self] args, _, emit in
            guard let self, let key = args.first?.asString, let stored = Self.rememberedKey(key) else { return {} }
            let fallback = args.count > 1 ? args[1] : .null
            let space = self.registry.storeSession(self.id)
            var observation: LoomStoreObservation?
            var cancelled = false
            space.prepare {
                guard !cancelled else { return }
                emit(space.get(stored) ?? fallback)
                observation = space.observe(stored) { _ in emit(space.get(stored) ?? fallback) }
            }
            return {
                cancelled = true
                observation?.cancel()
                observation = nil
            }
        }
        result.implementAction("plugin.overlay") { [weak self] args, _ in
            guard let self, let name = args.first?.asString else { return }
            self.owner?.signalOverlays(self, name: name, payload: args.count > 1 ? args[1] : nil)
        }
        result.implementAction("plugin.openPanel") { [weak self] args, _ in
            guard let self, let entry = args.first?.asString else { return }
            let payload = args.count > 1 ? args[1] : nil
            DispatchQueue.main.async { [weak self] in if let self { self.owner?.panel(self, entryID: entry, payload: payload) } }
        }
        for (name, point) in [("plugin.openPage", LoomPluginPoint.page), ("plugin.openModal", .modal)] {
            result.implementAction(name) { [weak self] args, _ in
                guard let self, let entry = args.first?.asString, let owner = self.owner else { return }
                let direct = !self.context.point.background && self.liveView?.runtime.isHandlingDirectInput == true
                let gesture = direct ? owner.userGesture(plugin: self.id) : nil
                let payload = args.count > 1 ? args[1] : nil
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.owner?.surface(self, point: point, entryID: entry, payload: payload, gesture: gesture)
                }
            }
        }
        result.implementAsync("plugin.openChat") { [weak self] args, call in
            guard let self, let peerId = args.first?.asString, let owner = self.owner else { call.reply(.bool(false)); return }
            let messageId = args.count > 1 ? args[1].asString : nil
            owner.openChat(self, peerId: peerId, messageId: messageId, call: call)
        }
        result.implementAsync("plugin.openURL") { [weak self] args, call in
            guard let self, let raw = args.first?.asString, let owner = self.owner else { call.reply(.bool(false)); return }
            owner.openURL(self, raw: raw, call: call)
        }
        result.implementAction("plugin.composeTo") { [weak self] args, _ in
            guard let self, let owner = self.owner else { return }
            let peerId = args.first?.asString ?? ""
            let focus = args.count > 1 && args[1].isTruthy
            owner.composeTo(self, peerId: peerId, focus: focus)
        }
        result.implementAction("plugin.setComposerText") { [weak self] args, _ in
            guard let self, self.active, !self.faulted, let text = args.first?.asString, let composer = self.composer,
                  self.allows(LoomPluginManifest.composePermission), self.checkCallBudget() else { return }
            let accepted = composer.setCommandText(text)
            self.registry.access(self.id, permission: LoomPluginManifest.composePermission, operation: "composer.setText", allowed: accepted)
        }
        result.implementAction("plugin.passKey") { [weak self] _, _ in
            self?.view?.passEvent()
        }
        result.implementAction("plugin.copyText") { [weak self] args, _ in
            guard let self, let text = args.first?.asString else { return }
            self.owner?.copyText(self, text: text)
        }
        result.implementAsync("plugin.snapshot") { [weak self] args, call in
            guard let self, let owner = self.owner else { call.reply(.null); return }
            let viewId = args.first?.asString
            let scale = args.count > 1 ? args[1].asDouble : nil
            owner.snapshot(self, viewId: viewId, scale: scale, call: call)
        }
        result.implementAsync("plugin.share") { [weak self] args, call in
            guard let self, let owner = self.owner, let content = args.first else { call.reply(.bool(false)); return }
            owner.share(self, content: content, call: call)
        }
        result.implementAsync("plugin.pay") { [weak self] args, call in
            guard let self, let owner = self.owner else { call.reply(.string(LoomPluginPaymentStatus.failed.rawValue)); return }
            owner.pay(self, link: args.first, call: call)
        }
        result.implementAction("plugin.notify") { [weak self] args, _ in
            guard let self, let text = args.first?.asString else { return }
            _ = self.owner?.deliverNotification(self, text: text)
        }
        result.implementAsync("plugin.notify") { [weak self] args, call in
            guard let self, let text = args.first?.asString, let owner = self.owner else { call.reply(.bool(false)); return }
            call.reply(.bool(owner.deliverNotification(self, text: text)))
        }
        result.implementAsync("plugin.scheduleNotification") { [weak self] args, call in
            guard let self, args.count >= 3, let id = args[0].asString, let fireAt = args[1].asInt,
                  let title = args[2].asString, let owner = self.owner else { call.reply(.bool(false)); return }
            let body = args.count > 3 ? args[3].asString : nil
            owner.scheduleNotification(self, id: id, fireAt: fireAt, title: title, body: body, call: call)
        }
        result.implementAction("plugin.cancelNotification") { [weak self] args, _ in
            guard let self, let id = args.first?.asString else { return }
            self.owner?.cancelNotification(self, id: id)
        }
        result.implementSource("plugin.scheduledNotifications") { [weak self] _, _, emit in
            guard let self else { return {} }
            let token = UUID()
            self.scheduledNotificationEmitters[token] = emit
            emit(self.currentScheduledNotificationsValue())
            return { [weak self] in self?.scheduledNotificationEmitters.removeValue(forKey: token) }
        }
        result.implementAsync("plugin.authorizeMuteSchedule") { [weak self] args, call in
            guard let self, args.count >= 3, let rawPeers = args[0].asList,
                  let startMinute = args[1].asInt, let endMinute = args[2].asInt,
                  let owner = self.owner else { call.reply(.bool(false)); return }
            let peerIds = rawPeers.compactMap(\.asString)
            guard peerIds.count == rawPeers.count else { call.reply(.bool(false)); return }
            owner.authorizeMuteSchedule(self, peerIds: peerIds, startMinute: startMinute, endMinute: endMinute, call: call)
        }
        result.implementAction("plugin.setBadge") { [weak self] args, _ in
            guard let self, args.count >= 2, let peerId = args[0].asString, let label = args[1].asString else { return }
            self.owner?.setBadge(self, peerId: peerId, label: label)
        }
        result.implementAsync("bot.call") { [weak self] args, call in
            guard let self, let owner = self.owner else {
                call.fail(LoomPluginBotFailure(.denied, "Bot calls are unavailable right now").value)
                return
            }
            owner.callBot(self, args: args, call: call)
        }
        result.implementAsync("network.get") { [weak self] args, call in
            guard let self, self.owner?.allowsNetwork == true, !self.context.point.background,
                  let text = args.first?.asString, let url = LoomPluginNetwork.url(text), let host = url.host,
                  self.authorize("network:" + host, "network.get") else { call.fail(.string("networkDenied")); return }
            LoomPluginNetwork.fetch(url, call)
        }
        installSockets(result)
        var libraries = result
        if usesTelegram {
            let permissions = Set(manifest.requestedGrants.map(TelegramReadPermission.init(rawValue:)))
            let tracker = TelegramPluginMemoryTracker(maxPayloadBytes: LoomPluginSession.maxTelegramResponseBytes, maxRetainedBytes: LoomPluginLimits.telegramRetainedBytes)
            tracker.onExceeded = { [weak self] _ in
                self?.fault("Telegram response exceeded the extension memory budget")
            }
            self.memoryTracker = tracker
            let confirmer = PluginWriteConfirmer(owner: owner, session: self)
            self.writeConfirmer = confirmer
            let backend = PluginReadBackend(self, owner: owner)
            libraries = libraries.merged(with: TelegramReadLibrary.make(
                backend: backend,
                writeBackend: owner?.makeWriteBackend(),
                confirmer: confirmer,
                eventBus: nil,
                sharedHub: nil,
                memoryTracker: tracker,
                journal: owner?.writeJournal ?? TelegramWriteJournal(),
                pluginId: id,
                pluginName: manifest.name,
                isBackground: context.point.background,
                isPeerVisible: { [weak self] peerId in self?.canSeePeer(peerId.string) ?? false },
                scheduledMutePolicy: { [weak self] peerId, operation, until in
                    guard let self, let owner = self.owner,
                          self.allows("chats.mute.scheduled"),
                          let policy = owner.registry.record(self.id)?.scheduledMutePolicy,
                          policy.peerIds.contains(peerId.string),
                          self.canSeePeer(peerId.string) else { return false }
                    if operation == .unmute || until == 0 { return true }
                    let now = owner.nowProvider()
                    let cal = Calendar.current
                    let minuteOfDay = cal.component(.hour, from: now) * 60 + cal.component(.minute, from: now)
                    return policy.isWithinWindow(minuteOfDay: minuteOfDay)
                },
                grants: permissions,
                writeGrantsProvider: { [weak self] in
                    guard let self else { return [] }
                    return Set(TelegramWritePermission.all.filter { self.allows($0.rawValue) })
                },
                admitWrite: { [weak self] in self?.withinCallBudget() == true },
                limits: TelegramReadLimits(concurrent: 4, burst: 8, startsPerSecond: 3),
                eventLimits: TelegramEventLimits()
            ))
        }
        if document.functions.contains(where: { $0.hasPrefix("store.") }), let owner {
            let store = PluginStoreSpace(self, owner.registry.storeSession(id))
            libraries = libraries.merged(with: LoomStoreLibrary.make(store))
        }
        return libraries
    }

    private func localizedTable(_ locale: Locale) -> [String: String] {
        package.localizedTable(locale: locale)
            .filter { $0.key.utf8.count <= 128 && $0.value.utf8.count <= 4096 }
    }

    static func pluralFormatter(table: [String: String], locale: Locale) -> (String, [Value]) -> String? {
        let lang = locale.identifier.replacingOccurrences(of: "_", with: "-").split(separator: "-").first.map { String($0).lowercased() } ?? "en"
        return { key, values in
            guard let first = values.first?.asInt, key.hasSuffix("_other") else { return nil }
            let stem = String(key.dropLast(6))
            let n = abs(first)
            let suffix: String
            if lang == "ru" || lang == "uk" || lang == "be" {
                let mod10 = n % 10
                let mod100 = n % 100
                if mod10 == 1 && mod100 != 11 { suffix = "_one" }
                else if (2...4).contains(mod10) && !(12...14).contains(mod100) { suffix = "_few" }
                else { suffix = "_many" }
            } else {
                suffix = n == 1 ? "_one" : "_other"
            }
            guard let template = table[stem + suffix] ?? table[key] else { return nil }
            return Self.fillTemplate(template, args: values.map(\.text))
        }
    }

    private static func fillTemplate(_ template: String, args: [String]) -> String {
        var result = ""
        var index = template.startIndex
        var nextArg = 0
        while index < template.endIndex {
            let ch = template[index]
            if ch == "%", let second = template.index(index, offsetBy: 1, limitedBy: template.endIndex), second < template.endIndex {
                let next = template[second]
                if next == "%" {
                    result.append("%")
                    index = template.index(after: second)
                    continue
                }
                if next == "@" || next == "d" {
                    result.append(nextArg < args.count ? args[nextArg] : "")
                    nextArg += 1
                    index = template.index(after: second)
                    continue
                }
            }
            if ch == "{", let close = template[index...].firstIndex(of: "}") {
                let inner = template[template.index(after: index)..<close]
                if let pos = Int(inner), pos >= 0, pos < args.count {
                    result.append(args[pos])
                    index = template.index(after: close)
                    continue
                }
            }
            result.append(ch)
            index = template.index(after: index)
        }
        return result
    }
}

private final class PluginBackgroundEnvironment: LoomEnvironment {
    let loomLocale: Locale
    private let table: [String: String]
    private let formatter: (String, [Value]) -> String?

    init(table: [String: String], locale: Locale, formatter: @escaping (String, [Value]) -> String?) {
        self.table = table
        self.loomLocale = locale
        self.formatter = formatter
    }

    func localized(_ key: String) -> String { table[key] ?? key }
    func formatted(_ key: String, _ args: [Value]) -> String? { formatter(key, args) }
}

private final class PluginWriteConfirmer: TelegramWriteConfirmer {
    private weak var owner: LoomPluginRuntime?
    private weak var session: LoomPluginSession?

    init(owner: LoomPluginRuntime?, session: LoomPluginSession) {
        self.owner = owner
        self.session = session
    }

    var isAvailable: Bool {
        guard let owner, let session, session.active, !session.context.point.background else { return false }
        return owner.confirmWrite != nil
    }

    func cancelWrite(_ proposalId: UUID) {
        if Thread.isMainThread { owner?.cancelWriteConfirmation?(proposalId) }
        else { DispatchQueue.main.async { [weak self] in self?.owner?.cancelWriteConfirmation?(proposalId) } }
    }

    func confirmWrite(_ proposal: TelegramWriteProposal, authority: TelegramWriteHostAuthority,
                      completion: @escaping (TelegramWriteConfirmationReceipt?) -> Void) {
        guard let owner, let session, session.active, !session.context.point.background,
              let confirm = owner.confirmWrite else {
            completion(nil)
            return
        }
        let invoke: () -> Void = {
            confirm(proposal, authority, completion)
        }
        if Thread.isMainThread { invoke() }
        else { DispatchQueue.main.async(execute: invoke) }
    }
}

private final class PluginSharedUpstreamBackend: TelegramIncrementalBackend {
    private weak var owner: LoomPluginRuntime?

    init(owner: LoomPluginRuntime) {
        self.owner = owner
    }

    func start(_ source: TelegramReadSource, arguments: TelegramReadArguments, emit: @escaping (Value) -> Void,
               complete: @escaping () -> Void) -> () -> Void {
        guard let backend = owner?.makeBackend() else {
            emit(.null)
            complete()
            return {}
        }
        return backend.start(source, arguments: arguments, emit: emit, complete: complete)
    }

    func startIncremental(_ source: TelegramReadSource, arguments: TelegramReadArguments,
                          emitSnapshot: @escaping (Value) -> Void,
                          emitDelta: @escaping (TelegramListDelta) -> Void,
                          complete: @escaping () -> Void) -> () -> Void {
        guard let backend = owner?.makeBackend() else {
            emitSnapshot(.null)
            complete()
            return {}
        }
        if let incremental = backend as? TelegramIncrementalBackend {
            return incremental.startIncremental(source, arguments: arguments, emitSnapshot: emitSnapshot, emitDelta: emitDelta, complete: complete)
        }
        return backend.start(source, arguments: arguments, emit: emitSnapshot, complete: complete)
    }
}

private final class PluginReadBackend: TelegramIncrementalBackend {
    weak var session: LoomPluginSession?
    weak var owner: LoomPluginRuntime?

    init(_ session: LoomPluginSession, owner: LoomPluginRuntime?) {
        self.session = session
        self.owner = owner
    }

    func start(_ source: TelegramReadSource, arguments: TelegramReadArguments, emit: @escaping (Value) -> Void,
               complete: @escaping () -> Void) -> () -> Void {
        startIncremental(source, arguments: arguments, emitSnapshot: emit, emitDelta: { _ in }, complete: complete)
    }

    func startIncremental(_ source: TelegramReadSource, arguments: TelegramReadArguments,
                          emitSnapshot: @escaping (Value) -> Void,
                          emitDelta: @escaping (TelegramListDelta) -> Void,
                          complete: @escaping () -> Void) -> () -> Void {
        let grant = source.permission.rawValue
        guard let session, session.authorize(grant, source.rawValue), let owner,
              Self.admits(source, arguments: arguments, session: session) else {
            emitSnapshot(.null)
            complete()
            return {}
        }
        if let eventKind = TelegramEventKind(source: source) {
            let filter = TelegramEventFilter.from(kind: eventKind, arguments: arguments)
            let upstream: ((@escaping (TelegramEvent) -> Void) -> () -> Void)?
            if [.typing, .readState, .chatListChange, .storyPosted].contains(eventKind) {
                upstream = { publish in
                    owner.sharedHub.subscribe(
                        source: source, rawArgs: arguments.rawValues, arguments: arguments,
                        visibilityScope: "v\(owner.privacyGeneration)", backend: owner.sharedBackend(),
                        onSnapshot: { value in
                            guard case let .record(fields) = value, fields["kind"]?.asString == eventKind.rawValue,
                                  let timestamp = fields["timestamp"]?.asInt else { return }
                            publish(TelegramEvent(
                                kind: eventKind, timestamp: timestamp,
                                peerId: fields["peerId"]?.asString.flatMap(TelegramReadPeerID.init), payload: value,
                                metadata: TelegramEventMetadata(folder: fields["folder"]?.asString)
                            ))
                        },
                        onDelta: { _ in }, onComplete: {}
                    )
                }
            } else {
                upstream = nil
            }
            guard let cancel = owner.eventBus.subscribe(
                pluginId: session.id,
                kind: eventKind,
                filter: filter,
                limits: TelegramEventLimits(),
                upstream: upstream,
                emit: { [weak session] value in
                    Self.onMain { [weak session] in
                        guard let session, session.allows(grant) else { return }
                        guard LoomRuntimeLimits.fitsValueBudget([value], maximum: LoomPluginSession.maxTelegramResponseBytes) else {
                            session.dropOversized(source.rawValue)
                            return
                        }
                        if let filtered = Self.visible(value, session: session) {
                            emitSnapshot(filtered)
                        }
                    }
                }
            ) else {
                emitSnapshot(.null)
                complete()
                return {}
            }
            return cancel
        }
        let token = session.beginRead()
        let deliverSnapshot: (Value) -> Void = { [weak session] value in
            Self.onMain { [weak session] in
                guard let session, session.allows(grant) else { return }
                guard LoomRuntimeLimits.fitsValueBudget([value], maximum: LoomPluginSession.maxTelegramResponseBytes) else {
                    session.dropOversized(source.rawValue)
                    emitSnapshot(.null)
                    session.endRead(token)
                    return
                }
                emitSnapshot(Self.visible(value, session: session) ?? .null)
                session.endRead(token)
            }
        }
        let deliverDelta: (TelegramListDelta) -> Void = { [weak session] delta in
            Self.onMain { [weak session] in
                guard let session, session.allows(grant), let snapshot = delta.fallbackSnapshot else { return }
                deliverSnapshot(snapshot())
            }
        }
        let finish: () -> Void = { [weak session] in
            Self.onMain { [weak session] in
                complete()
                session?.endRead(token)
            }
        }
        let cancel: () -> Void
        if source.isLive {
            guard owner.makeBackend() != nil else {
                emitSnapshot(.null)
                complete()
                session.endRead(token)
                return {}
            }
            cancel = owner.sharedHub.subscribe(
                source: source,
                rawArgs: arguments.rawValues,
                arguments: arguments,
                visibilityScope: "v\(owner.privacyGeneration)",
                backend: owner.sharedBackend(),
                onSnapshot: deliverSnapshot,
                onDelta: deliverDelta,
                onComplete: finish
            )
        } else {
            guard let backend = owner.makeBackend() else {
                emitSnapshot(.null)
                complete()
                session.endRead(token)
                return {}
            }
            cancel = backend.start(source, arguments: arguments, emit: deliverSnapshot, complete: finish)
        }
        return { [weak session] in
            cancel()
            session?.endRead(token)
        }
    }

    private static func admits(_ source: TelegramReadSource, arguments: TelegramReadArguments, session: LoomPluginSession) -> Bool {
        for (index, parameter) in source.parameters.enumerated() {
            switch parameter.kind {
            case .peerId:
                if let key = arguments.peerId(index), !session.canSeePeer(key.string) { return false }
            case .messageId:
                if let key = arguments.messageId(index), !session.canSeePeer(key.peer.string) { return false }
            case .peerIds:
                if arguments.peerIds(index)?.contains(where: { !session.canSeePeer($0.string) }) == true { return false }
            case .messageIds, .nonemptyMessageIds:
                if arguments.messageIds(index)?.contains(where: { !session.canSeePeer($0.peer.string) }) == true { return false }
            default:
                break
            }
        }
        return true
    }

    private static func visible(_ value: Value, session: LoomPluginSession) -> Value? {
        visible(value, canSeePeer: session.canSeePeer)
    }

    static func visible(_ value: Value, canSeePeer: (String) -> Bool) -> Value? {
        switch value {
        case let .string(identifier):
            return admitsIdentifier(identifier, canSeePeer: canSeePeer) ? value : nil
        case let .list(items):
            return .list(items.compactMap { visible($0, canSeePeer: canSeePeer) })
        case let .record(fields):
            for key in ["id", "peerId", "messageId"] {
                if let id = fields[key]?.asString, !admitsIdentifier(id, canSeePeer: canSeePeer) { return nil }
            }
            return .record(LoomRecord(Dictionary(uniqueKeysWithValues: fields.compactMap { key, field in
                guard admitsIdentifier(key, canSeePeer: canSeePeer), let field = visible(field, canSeePeer: canSeePeer) else { return nil }
                return (key, field)
            })))
        default:
            return value
        }
    }

    private static func admitsIdentifier(_ identifier: String, canSeePeer: (String) -> Bool) -> Bool {
        if identifier.hasPrefix("peer:"), let peer = TelegramReadPeerID(identifier) {
            return peer.namespace != 3 && canSeePeer(peer.string)
        }
        if identifier.hasPrefix("message:"), let message = TelegramReadMessageID(identifier) {
            return message.namespace != 2 && message.peer.namespace != 3 && canSeePeer(message.peer.string)
        }
        return true
    }

    private static func onMain(_ action: @escaping () -> Void) {
        if Thread.isMainThread { action() }
        else { DispatchQueue.main.async(execute: action) }
    }
}

private final class PluginStoreSpace: LoomStoreSpace {
    weak var session: LoomPluginSession?
    let space: LoomStoreSession
    private static let emptyUsage = LoomStore(backend: LoomStoreMemoryBackend()).session(.app(screen: "empty")).usage()

    init(_ session: LoomPluginSession, _ space: LoomStoreSession) {
        self.session = session
        self.space = space
    }

    var isReady: Bool { !allowed || space.isReady }
    private var allowed: Bool { session?.allows("store") == true }

    func prepare(_ done: @escaping () -> Void) {
        if allowed { space.prepare(done) } else { done() }
    }

    func get(_ key: String) -> Value? {
        guard session?.authorize("store", "store.get") == true else { return nil }
        return space.get(key)
    }

    func keys(prefix: String) -> [String] {
        session?.authorize("store", "store.keys") == true ? space.keys(prefix: prefix) : []
    }

    func usage() -> LoomStoreUsage {
        if session?.authorize("store", "store.usage") == true { return space.usage() }
        return Self.emptyUsage
    }

    func apply(_ ops: [LoomStoreOp], failed: @escaping (LoomStoreError, String?) -> Void) {
        guard let session, let owner = session.owner, session.authorize("store", "store.write") else {
            failed(.unavailable, nil)
            return
        }
        let fields = ops.compactMap(Self.preview)
        guard fields.count == ops.count else { failed(.quota, nil); return }
        owner.confirmMutation(session, fields: fields) { [weak self] allowed in
            guard allowed, let self, self.allowed else { failed(.unavailable, nil); return }
            self.space.apply(ops, failed: failed)
        }
    }

    private static func preview(_ operation: LoomStoreOp) -> TelegramWritePreviewField? {
        switch operation {
        case let .set(key, value):
            guard key.utf8.count <= 256, LoomStoreCodec.encode(value, limit: 16 * 1024) != nil,
                  let data = try? JSONSerialization.data(withJSONObject: json(value), options: [.sortedKeys, .fragmentsAllowed]),
                  data.count <= 16 * 1024 else { return nil }
            return .init(label: "Save plugin data: \(key.debugDescription)", value: String(decoding: data, as: UTF8.self))
        case let .remove(key):
            guard key.utf8.count <= 256 else { return nil }
            return .init(label: "Remove plugin data", value: key.debugDescription)
        case .clear:
            return .init(label: "Clear plugin data", value: "Remove all keys in this plugin’s store.")
        }
    }

    private static func json(_ value: Value) -> Any {
        switch value {
        case let .bool(value): return value
        case let .int(value): return value
        case let .double(value): return value
        case let .string(value): return value
        case let .list(values): return values.map(json)
        case let .record(record): return Dictionary(uniqueKeysWithValues: record.map { ($0.key, json($0.value)) })
        default: return NSNull()
        }
    }

    func flush(_ done: @escaping (Bool) -> Void) {
        guard session?.authorize("store", "store.flush") == true else { done(false); return }
        space.flush(done)
    }

    func observe(_ key: String?, _ handler: @escaping (String?) -> Void) -> LoomStoreObservation {
        space.observe(key) { [weak self] key in
            if self?.allowed == true { handler(key) }
        }
    }
}
