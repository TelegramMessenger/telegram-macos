import ChatCore
import Cocoa
import InAppSettings
import InputDataUI
import Localization
import LoomCore
import LoomAppKit; import Colors
import LoomTelegram
import LoomUI
import OnDeviceSpeech
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import TelegramUtils

final class HeaderMediaSlot: LoomHostedLayer {
    let layer: CALayer = SimpleLayer()
    private(set) var content: LoomHostedLayer?
    private var playable = false
    var playsMedia: Bool { true }

    func replace(_ next: LoomHostedLayer?, animated: Bool) {
        guard next !== content else { return }
        if let content {
            content.setPlayable(false)
            performSublayerRemoval(content.layer, animated: animated)
        }
        content = next
        if let next {
            layer.addSublayer(next.layer)
            next.setPlayable(playable)
        }
    }

    func setPlayable(_ playable: Bool) {
        self.playable = playable
        content?.setPlayable(playable)
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        content?.update(element, size: size, scale: scale, space: space, theme: theme)
    }
}

class ChatHeaderLoomPanelView {
    class var screenId: String { "" }
    class var usesNamedImages: Bool { false }

    let chatInteraction: ChatInteraction
    private(set) var headerState: ChatHeaderState
    let images: LoomImageSource?
    private var language = ObjectIdentifier(appCurrentLanguage)
    private(set) var layoutMotion = ChatHeaderLoomMotion.none
    private(set) var layoutSize: NSSize

    class func makeImages(_ chatInteraction: ChatInteraction) -> LoomImageSource? {
        usesNamedImages ? ChatHeaderClusterImages() : nil
    }

    func prepare(_ state: ChatHeaderState, animated: Bool) {}

    private(set) weak var document: ChatHeaderDocumentView?
    private(set) var documentKey: String = ""

    required init(_ chatInteraction: ChatInteraction, state: ChatHeaderState, size: NSSize, document: ChatHeaderDocumentView, documentKey: String? = nil) {
        self.chatInteraction = chatInteraction
        self.headerState = state
        self.images = type(of: self).makeImages(chatInteraction)
        self.layoutSize = size
        self.document = document
        self.documentKey = document.attach(self, key: documentKey)
        prepare(state, animated: false)
        document.set(self, initialRecord(state))
    }

    class func record(_ state: ChatHeaderState, chatInteraction: ChatInteraction) -> Value {
        .null
    }

    func initialRecord(_ state: ChatHeaderState) -> Value {
        type(of: self).record(state, chatInteraction: chatInteraction)
    }

    func updateLocalizationAndTheme(theme: PresentationTheme) {
        let current = ObjectIdentifier(appCurrentLanguage)
        guard current != language else { return }
        language = current
        if ChatHeaderLoomPanels.followsHeaderState(type(of: self).screenId) {
            update(with: headerState, animated: false)
        }
    }

    func perform(_ action: LoomChatHeaderAction, arguments: [Value]) {}

    func media(_ element: Element) -> LoomNativeControl? {
        nil
    }

    func hostedLayer(_ element: Element) -> LoomHostedLayer? {
        nil
    }

    private var pendingTap = ""
    private var pendingProgress: LoomSpinnerBinding?
    private var pendingTapTime: TimeInterval = -.infinity

    var isPending: Bool {
        pendingProgress?.isActive == true || ProcessInfo.processInfo.systemUptime - pendingTapTime < LoomSpinnerBinding.control
    }

    func progress(_ id: String) -> LoomSpinnerBinding {
        pendingTapTime = ProcessInfo.processInfo.systemUptime
        if let pendingProgress, pendingProgress.isActive { return pendingProgress }
        let progress = LoomSpinnerBinding { [weak self] active in
            guard let self else { return }
            self.pendingTap = active ? id : ""
            self.push(self.stateRecord())
        }
        pendingProgress = progress
        return progress
    }

    func push(_ value: Value) {
        guard case var .record(fields) = value, !pendingTap.isEmpty || fields["pending"] != nil else {
            document?.set(self, value)
            return
        }
        fields["pending"] = .string(pendingTap)
        document?.set(self, .record(fields))
    }

    var loomScreen: LoomEmbeddedScreen? {
        document?.screen
    }

    func capture(_ id: String, relativeTo parent: String) -> Value {
        let prefix = documentKey.isEmpty ? "" : documentKey + "|"
        guard let view = loomScreen?.view, let child = view.element(id: prefix + id), let anchor = view.element(id: prefix + parent),
              let layer = child.renderObject as? CALayer else { return .null }
        let rect = view.rect(of: child), origin = view.rect(of: anchor).origin
        return .record(["x": .double(rect.minX - origin.x), "y": .double(rect.minY - origin.y),
            "width": .double(rect.width), "height": .double(rect.height), "opacity": .double(Double(layer.presentation()?.opacity ?? layer.opacity))])
    }

    var tappedElementId: String?

    var menuAnchor: NSView? {
        guard let document else { return nil }
        if let tappedElementId, let anchor = document.anchor(for: tappedElementId, slot: ChatHeaderDocumentView.menuSlot(documentKey)) {
            return anchor
        }
        return document.view
    }

    deinit {
        if !documentKey.isEmpty {
            let key = documentKey
            let document = self.document
            DispatchQueue.main.async { [weak document] in
                document?.detach(key)
            }
        }
    }

    func menuEvent() -> NSEvent? {
        if let event = loomScreen?.view.menuEvent {
            return event
        }
        let window = menuAnchor?.window
        if let event = Platform.current.input.nativeEvent, event.window === window, [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp].contains(event.type) {
            return event
        }
        guard let window else { return nil }
        return NSEvent.mouseEvent(with: .leftMouseDown, location: window.mouseLocationOutsideOfEventStream, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
    }

    func update(with state: ChatHeaderState, animated: Bool) {
        headerState = state
        prepare(state, animated: animated)
        push(stateRecord())
    }

    func stateRecord() -> Value {
        let sized = layoutSize.width > 0 ? sizeRecord(layoutSize) : nil
        return sized ?? type(of: self).record(headerState, chatInteraction: chatInteraction)
    }

    func measure(_ width: CGFloat) {}

    func sizeRecord(_ size: NSSize) -> Value? {
        nil
    }

    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        layoutSize = NSMakeSize(max(0, size.width), max(0, size.height))
        layoutMotion = ChatHeaderLoomMotion(transition)
        if let value = sizeRecord(layoutSize) {
            push(value)
        }
        layoutMotion = .none
    }
}

public enum ChatHeaderLoomPanels {
    static let externallyDriven: Set<String> = ["chat.header.cluster", "chat.header.back", "chat.header.title", "chat.header.stack", "chat.header.search", "chat.header.searchtags", "chat.header.monoforum"]

    static func followsHeaderState(_ screenId: String) -> Bool {
        !externallyDriven.contains(screenId)
    }

    public static func environment(_ chatInteraction: ChatInteraction) -> LoomUIEnvironment? {
        (chatInteraction.interactionContext as? LoomUIContextProviding)?.loomUI
    }

    static func loomClass(_ main: ChatHeaderState.Value) -> ChatHeaderLoomPanelView.Type? {
        switch main {
        case .restartTopic: return ChatRestartTopicLoomView.self
        case .addContact, .shareInfo, .report, .setBotPhoto: return ChatHeaderActionsLoomView.self
        case .requestChat: return ChatRequestChatLoomView.self
        case .removePaidMessages: return ChatRemovePaidLoomView.self
        case .pendingRequests: return ChatPendingRequestsLoomView.self
        case .pinned: return ChatPinnedLoomView.self
        case .promo: return ChatPromoLoomView.self
        default: return nil
        }
    }

    static func make<Panel: ChatHeaderLoomPanelView>(_ type: Panel.Type, _ chatInteraction: ChatInteraction, environment: LoomUIEnvironment? = nil, size: NSSize = .zero, document: ChatHeaderDocumentView?, key: String? = nil) -> Panel? {
        guard let document, (environment ?? self.environment(chatInteraction)) != nil else { return nil }
        return type.init(chatInteraction, state: .init(main: .none), size: size, document: document, documentKey: key)
    }

    private static let documentKinds = Dictionary(uniqueKeysWithValues: [
        "pinned", "actions", "promo", "requestchat", "removepaid", "pendingrequests",
        "restarttopic", "groupcall", "translate", "botad", "botmanager", "monoforum",
    ].map { ("chat.header." + $0, $0) })

    static func documentKind(_ view: ChatHeaderLoomPanelView) -> String? {
        documentKinds[type(of: view).screenId]
    }

    static var dismissIcon: Value {
        let size = theme.icons[.chat_header_dismiss].backingSize
        return .record(["width": .double(Double(size.width)), "height": .double(Double(size.height)), "scale": .double(Double(System.backingScale))])
    }
}

struct ChatHeaderLoomMotion: Equatable {
    let duration: Double
    let curve: String
    static let none = ChatHeaderLoomMotion(duration: 0, curve: "easeOut")

    init(duration: Double, curve: String) {
        self.duration = duration
        self.curve = curve
    }

    init(_ transition: ContainedViewLayoutTransition) {
        switch transition {
        case .immediate: self = .none
        case let .animated(duration, curve): self.init(duration: duration, curve: Self.curve(curve))
        }
    }

    static func curve(_ curve: CAMediaTimingFunctionName) -> String {
        curve == .spring ? "easeInOut" : curve.loomMotionCurve
    }
}

final class ChatPromoLoomView: ChatHeaderLoomPanelView {
    override class var screenId: String { "chat.header.promo" }

    override class func record(_ state: ChatHeaderState, chatInteraction: ChatInteraction) -> Value {
        var fields: [String: Value] = ["dismissIcon": ChatHeaderLoomPanels.dismissIcon]
        if case let .promo(kind) = state.main {
            fields["backingScale"] = .double(System.backingScale)
            fields["title"] = .string(kind.title)
            fields["text"] = .string(kind.text)
            switch kind {
            case .proxy:
                fields["promo"] = .string("proxy")
            case .psa:
                fields["promo"] = .string("psa")
                fields["learnMore"] = .string(kind.learnMore ?? "")
            }
        } else {
            fields["label"] = .string("")
        }
        return .record(LoomRecord(fields))
    }

    override func perform(_ action: LoomChatHeaderAction, arguments: [Value]) {
        switch action {
        case .dismissPromo:
            FastSettings.removePromoTitle(for: chatInteraction.peerId)
            chatInteraction.update { $0.withoutInitialAction() }
        case .openPromo:
            guard case let .promo(kind) = headerState.main else { return }
            switch kind {
            case .proxy: chatInteraction.openProxySettings()
            case .psa:
                if let link = kind.learnMore { LinkHooks.shared.openExternalLink(link, false) }
            }
        default: break
        }
    }
}

final class ChatGroupCallLoomView: ChatHeaderLoomPanelView {
    override class var screenId: String { "chat.header.groupcall" }

    private var facts: LoomRecord?
    private let pulseSeed = Int.random(in: 0 ..< 1_000_000)
    override class func makeImages(_ chatInteraction: ChatInteraction) -> LoomImageSource? {
        LoomPeerAvatars.make(account: chatInteraction.interactionContext.account, fallback: (chatInteraction.interactionContext as? LoomUIContextProviding)?.loomImages, placeholderFont: { .avatar($0.height / 3 + 3) })
    }

    override func prepare(_ state: ChatHeaderState, animated: Bool) {
        guard let call = state.voiceChat else { return }
        let peers = call.data?.topParticipants.compactMap { $0.peer?._asPeer() } ?? []
        (images as? any LoomPeerAvatarSource)?.update(peers)
        let facts: LoomRecord = [
            "membersMeasurementWidth": .double(Double(layoutSize.width)),
            "dates": LoomDateSettings.value,
            "now": .double(Date().timeIntervalSince1970),
            "scheduledAt": call.activeCall.scheduleTimestamp.map { .int(Int($0)) } ?? .null,
            "participantCount": call.data.map { .int($0.participantCount) } ?? .null,
            "isLive": .bool(call.isLive),
            "hasLocalCall": .bool(call.data?.groupCall != nil),
            "speakerIds": call.data.map { data in .list(data.activeSpeakers.map { .string(String($0.toInt64())) }) } ?? .null,
            "avatars": .list(peers.map { .record(["key": .string(String($0.id.toInt64()))]) }),
            "pulseSeed": .int(pulseSeed),
        ]
        self.facts = facts
        _ = document?.screen.view.runtime.handle("groupCallModel", [.string(documentKey), .record(facts), .bool(animated)])
    }

    override func sizeRecord(_ size: NSSize) -> Value? {
        guard let facts else { return nil }
        let scale = Value.double(Double(System.backingScale))
        return .record(facts.merging(["layoutWidth": .double(Double(size.width)), "textBackingScale": scale, "backingScale": scale]))
    }

    override func initialRecord(_ state: ChatHeaderState) -> Value { sizeRecord(layoutSize) ?? .null }
    override func stateRecord() -> Value { sizeRecord(layoutSize) ?? .null }

    override func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        _ = document?.screen.view.runtime.handle("groupCallLayout", [.string(documentKey)])
        super.updateLayout(size: size, transition: transition)
    }

    override func perform(_ action: LoomChatHeaderAction, arguments: [Value]) {
        guard action == .joinGroupCall, let data = headerState.voiceChat else { return }
        chatInteraction.joinGroupCall(data.activeCall, data.joinHash)
    }
}

final class ChatRestartTopicLoomView: ChatHeaderLoomPanelView {
    override class var screenId: String { "chat.header.restarttopic" }
}

final class ChatHeaderActionsLoomView: ChatHeaderLoomPanelView {
    override class var screenId: String { "chat.header.actions" }

    override class func record(_ state: ChatHeaderState, chatInteraction: ChatInteraction) -> Value {
        record(state, chatInteraction: chatInteraction, size: NSSize(width: 380, height: 36))
    }

    override func sizeRecord(_ size: NSSize) -> Value? {
        guard case .shareInfo = headerState.main else { return nil }
        return Self.record(headerState, chatInteraction: chatInteraction, size: size)
    }

    private static func record(_ state: ChatHeaderState, chatInteraction: ChatInteraction, size: NSSize) -> Value {
        var fields: [String: Value] = ["dismissIcon": ChatHeaderLoomPanels.dismissIcon]
        switch state.main {
        case let .addContact(canBlock, autoArchived):
            fields["kind"] = .string("contact")
            fields["canBlock"] = .bool(canBlock)
            fields["autoArchived"] = .bool(autoArchived)
            fields["peerTitle"] = chatInteraction.peer.map { .string($0.compactDisplayTitle) } ?? .null
        case .shareInfo:
            fields["kind"] = .string("share")
            fields["panelHeight"] = .double(Double(size.height))
        case let .report(autoArchived, status, invitedBot):
            fields["kind"] = .string("report")
            fields["autoArchived"] = .bool(autoArchived)
            fields["hasInvitedBotFlags"] = .bool(!invitedBot.isEmpty)
            fields["canReport"] = .bool(invitedBot.contains(.canReport))
            fields["canBlock"] = .bool(invitedBot.contains(.canBlock))
            fields["statusFileId"] = status.map { .string(String($0.fileId)) } ?? .null
            fields["border"] = .double(Double(CGFloat.borderSize))
        case .setBotPhoto:
            fields["kind"] = .string("photo")
        default:
            fields["kind"] = .string("empty")
        }
        return .record(fields)
    }

    override func perform(_ action: LoomChatHeaderAction, arguments: [Value]) {
        switch (headerState.main, action) {
        case (.addContact, .addContact):
            chatInteraction.addContact()
        case (.shareInfo, .shareContact):
            chatInteraction.shareSelfContact(nil)
            chatInteraction.dismissPeerStatusOptions()
        case (.addContact, .unarchive), (.report, .unarchive):
            chatInteraction.unarchive()
        case (.report, .reportSpam) where chatInteraction.presentation.peerStatus?.peerStatusSettings?.botInviterId != nil:
            guard !isPending else { return }
            LoomSpinnerBinding.during(progress("report")) { chatInteraction.reportBotInvitationSpam() }
        case (.report, .reportSpam), (.report, .blockContact), (.addContact, .blockContact):
            guard !isPending else { return }
            LoomSpinnerBinding.during(progress("block")) { chatInteraction.blockContact() }
        case (.report, .profilePremium):
            AppActions.perform(.featureShowProfilePremiumBoarding, chatInteraction.interactionContext, chatInteraction.peerId)
        case (.setBotPhoto, .setBotPhoto):
            chatInteraction.openSetPeerAvatar()
        default: break
        }
    }
}

final class ChatTranslateLoomView: ChatHeaderLoomPanelView {
    override class var screenId: String { "chat.header.translate" }

    private var resize: (size: NSSize, motion: ChatHeaderLoomMotion)?

    static func resizeMotion(previous: (size: NSSize, motion: ChatHeaderLoomMotion)?, size: NSSize, layout: ChatHeaderLoomMotion) -> ChatHeaderLoomMotion {
        previous?.size == size ? previous!.motion : layout
    }

    static func translation(_ state: ChatPresentationInterfaceState.TranslateState?) -> Value {
        .record([
            "targetKey": state.flatMap { Translate.find($0.to) }.map { .string($0.localizationKey) } ?? .null,
            "original": state?.from.flatMap(Translate.find).map { .string($0.language) } ?? .null,
            "translated": .bool(state?.translate == true),
        ])
    }

    override class func record(_ state: ChatHeaderState, chatInteraction: ChatInteraction) -> Value {
        record(state, height: 36)
    }

    static func record(_ state: ChatHeaderState, height: CGFloat, width: CGFloat = 0, resize: ChatHeaderLoomMotion = .none) -> Value {
        let actions = theme.icons[.chat_header_translate_actions].backingSize
        return .record([
            "translation": translation(state.translate),
            "actionsWidth": .double(Double(actions.width)),
            "actionsHeight": .double(Double(actions.height)),
            "backingScale": .double(Double(System.backingScale)),
            "height": .double(Double(height)),
            "width": .double(Double(width)),
            "resize": .double(resize.duration),
            "resizeCurve": .string(resize.curve),
        ])
    }

    override func initialRecord(_ state: ChatHeaderState) -> Value {
        currentRecord(layoutSize)
    }

    private func currentRecord(_ size: NSSize, motion: ChatHeaderLoomMotion? = nil) -> Value {
        let resize = motion ?? layoutMotion
        self.resize = (size, resize)
        return Self.record(headerState, height: size.height > 0 ? size.height : 36, width: size.width, resize: resize)
    }

    override func update(with state: ChatHeaderState, animated: Bool) {
        _ = document?.screen.view.runtime.handle("translateUpdate", [.string(documentKey), .bool(state.translate?.translate == true), .bool(animated), .bool(layoutSize.height > 0)])
        super.update(with: state, animated: animated)
    }

    override func sizeRecord(_ size: NSSize) -> Value? {
        currentRecord(size, motion: Self.resizeMotion(previous: resize, size: size, layout: layoutMotion))
    }

    override func stateRecord() -> Value { currentRecord(layoutSize) }

    override func perform(_ action: LoomChatHeaderAction, arguments: [Value]) {
        switch action {
        case .toggleTranslation:
            chatInteraction.toggleTranslate()
        case .translationMenu:
            guard let translate = headerState.translate ?? chatInteraction.presentation.translateState,
                  let event = menuEvent(), let anchor = menuAnchor else { return }
            LoomMenuHost.present(chatTranslationSettingsMenu(chatInteraction: chatInteraction, translate: translate), event: event, for: anchor)
        default: break
        }
    }
}

final class ChatRequestChatLoomView: ChatHeaderLoomPanelView {
    override class var screenId: String { "chat.header.requestchat" }

    override class func record(_ state: ChatHeaderState, chatInteraction: ChatInteraction) -> Value {
        guard case let .requestChat(requester, chat, timestamp, isChannel) = state.main else { return .null }
        return .record([
            "requester": .string(requester),
            "chat": .string(chat),
            "isChannel": .bool(isChannel),
            "timestamp": .int(Int(timestamp)),
            "dismissIcon": ChatHeaderLoomPanels.dismissIcon,
        ])
    }

    override func perform(_ action: LoomChatHeaderAction, arguments: [Value]) {
        if action == .requestChat { chatInteraction.openPendingRequests() }
    }
}

final class ChatBotManagerLoomView: ChatHeaderLoomPanelView {
    override class var screenId: String { "chat.header.botmanager" }

    override class func makeImages(_ chatInteraction: ChatInteraction) -> LoomImageSource? {
        LoomPeerAvatars.make(account: chatInteraction.interactionContext.account, fallback: (chatInteraction.interactionContext as? LoomUIContextProviding)?.loomImages, placeholderFont: { _ in .avatar(.title) })
    }

    override func prepare(_ state: ChatHeaderState, animated: Bool) {
        if let peer = state.botManager?.peer._asPeer() {
            (images as? any LoomPeerAvatarSource)?.update([peer])
        }
    }

    override class func record(_ state: ChatHeaderState, chatInteraction: ChatInteraction) -> Value {
        guard let data = state.botManager else { return .null }
        let setup = theme.icons[.chat_header_bot_settings].backingSize
        return .record([
            "avatar": .string(LoomPeerAvatars.name(data.peer.id)),
            "title": .string(data.peer._asPeer().displayTitle),
            "chatId": .string(String(chatInteraction.peerId.toInt64())),
            "isPaused": .bool(data.settings.isPaused),
            "canReply": .bool(data.settings.canReply),
            "setupWidth": .double(Double(setup.width)),
            "setupHeight": .double(Double(setup.height)),
            "backingScale": .double(Double(System.backingScale)),
        ])
    }

    override func perform(_ action: LoomChatHeaderAction, arguments: [Value]) {
        guard let bot = headerState.botManager else { return }
        let context = chatInteraction.interactionContext
        switch action {
        case .manageBot:
            guard let url = bot.settings.manageUrl else { return }
            AppActions.perform(.chatExecuteInAppLink, context, (url as NSString, chatInteraction.openInfo))
        case .botSettingsManage: LoomScreens.open("business.chatbot", context: context, presentation: .push)
        default: break
        }
    }
}

final class ChatRemovePaidLoomView: ChatHeaderLoomPanelView {
    override class var screenId: String { "chat.header.removepaid" }

    override class func record(_ state: ChatHeaderState, chatInteraction: ChatInteraction) -> Value {
        guard case let .removePaidMessages(peer, amount) = state.main else { return .null }
        let monoforum = chatInteraction.presentation.removePaidMessageFeeData?.peer._asPeer()
        return .record([
            "peerTitle": .string((monoforum ?? peer).compactDisplayTitle),
            "title": .string((monoforum ?? peer).displayTitle),
            "scopeId": (monoforum == nil ? chatInteraction.interactionContext.peerId : peer.id).loomValue,
            "targetId": (monoforum?.id ?? peer.id).loomValue,
            "monoforum": .bool(monoforum != nil),
            "amount": .double(amount.totalValue),
        ])
    }
}

final class ChatPendingRequestsLoomView: ChatHeaderLoomPanelView {
    override class var screenId: String { "chat.header.pendingrequests" }

    override class func makeImages(_ chatInteraction: ChatInteraction) -> LoomImageSource? {
        LoomPeerAvatars.make(account: chatInteraction.interactionContext.account, fallback: (chatInteraction.interactionContext as? LoomUIContextProviding)?.loomImages, placeholderFont: { size in .avatar(size.height / 3 + 3) })
    }

    override func prepare(_ state: ChatHeaderState, animated: Bool) {
        guard case let .pendingRequests(_, importers) = state.main else { return }
        (images as? any LoomPeerAvatarSource)?.update(importers.compactMap { $0.peer.peer })
    }

    override class func record(_ state: ChatHeaderState, chatInteraction: ChatInteraction) -> Value {
        guard case let .pendingRequests(count, importers) = state.main else { return .null }
        return .record([
            "importerIds": .list(importers.map { $0.peer.peer.map { .string(String($0.id.toInt64())) } ?? .null }),
            "total": .int(count),
            "dismissIcon": ChatHeaderLoomPanels.dismissIcon,
        ])
    }

    static func dismissalPeers(_ ids: Value?, available: [PeerId]) -> [PeerId]? {
        guard let ids = ids?.asList else { return nil }
        let byId = Dictionary(available.map { (String($0.toInt64()), $0) }, uniquingKeysWith: { first, _ in first })
        let selected = ids.compactMap { $0.asString.flatMap { byId[$0] } }
        return selected.count == ids.count ? selected : nil
    }

    override func perform(_ action: LoomChatHeaderAction, arguments: [Value]) {
        guard case let .pendingRequests(_, importers) = headerState.main else { return }
        switch action {
        case .openPendingRequests:
            chatInteraction.openPendingRequests()
        case .dismissPendingRequests:
            if let ids = Self.dismissalPeers(arguments.first, available: importers.compactMap { $0.peer.peer?.id }) {
                chatInteraction.dismissPendingRequests(ids)
            }
        default:
            break
        }
    }
}

final class HeaderInputSlot: ChatHeaderLoomPanelView {
    override class var usesNamedImages: Bool { true }
    weak var input: LoomView?
    var source = ""
    var action: ((LoomChatHeaderAction, [Value]) -> Void)?
    var layer: ((String) -> LoomHostedLayer?)?

    override func media(_ element: Element) -> LoomNativeControl? {
        guard element.style.image == source, let input else { return nil }
        return LoomDocumentModalView.HostedControl(view: input)
    }

    override func hostedLayer(_ element: Element) -> LoomHostedLayer? { layer?(element.style.image) }
    override func perform(_ event: LoomChatHeaderAction, arguments: [Value]) { action?(event, arguments) }
}

public final class ChatHeaderClusterImages: LoomImageSource {
    var deferred: (name: String, load: (CGSize, CGFloat) -> Signal<CGImage?, NoError>)?
    public static let prefix = "chatHeaderCluster:"
    private var images: [String: CGImage] = [:]
    private var current: [String: (image: CGImage, name: String)] = [:]
    private var revision = 0

    public init() {}

    public func name(_ id: String, image: CGImage?) -> String {
        guard let image else { return "" }
        if let existing = current[id] {
            if existing.image === image { return existing.name }
            images.removeValue(forKey: existing.name)
        }
        revision += 1
        let name = ChatHeaderClusterImages.prefix + id + ":" + String(revision)
        current[id] = (image, name)
        images[name] = image
        return name
    }

    public func handles(_ name: String) -> Bool { name.hasPrefix(ChatHeaderClusterImages.prefix) }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if let deferred, name == deferred.name {
            let request = (deferred.load(size, scale) |> deliverOnMainQueue).start(next: { update($0, false) })
            return LoomImageRequest { request.dispose() }
        }
        update(images[name], false)
        return nil
    }
}

final class ChatHeaderClusterLoomView: ChatHeaderLoomPanelView {
    override class var screenId: String { "chat.header.cluster" }
    override class var usesNamedImages: Bool { true }
    var onAction: ((LoomChatHeaderAction) -> Void)?
    private var last = Value.null

    override class func record(_ state: ChatHeaderState, chatInteraction: ChatInteraction) -> Value {
        .record(["buttons": .list([]), "done": .bool(false), "duration": .double(0.2)])
    }

    func update(_ facts: LoomRecord) {
        let value = Value.record(facts)
        guard value != last else { return }
        last = value
        push(value)
    }

    override func perform(_ action: LoomChatHeaderAction, arguments: [Value]) { onAction?(action) }
}

final class ChatHeaderBackLoomView: ChatHeaderLoomPanelView {
    override class var screenId: String { "chat.header.back" }
    override class var usesNamedImages: Bool { true }

    override class func record(_ state: ChatHeaderState, chatInteraction: ChatInteraction) -> Value {
        .record(["icon": .string(""), "w": .double(0), "h": .double(0)])
    }

}

extension ChatHeaderLoomPanelView {
    func asset(_ key: String, _ image: CGImage?, _ label: String? = nil) -> Value {
        let name = (images as? ChatHeaderClusterImages)?.name(key, image: image) ?? ""
        let size = image?.backingSize ?? .zero
        return .record(["icon": .string(name), "w": .double(Double(size.width)), "h": .double(Double(size.height)), "label": label.map(Value.string) ?? .null])
    }
}
