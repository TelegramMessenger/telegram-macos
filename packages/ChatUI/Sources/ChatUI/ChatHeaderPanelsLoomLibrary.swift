import AlertsUI
import Cocoa
import InputDataUI
import LocalAnimations
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import ShortPeerRow
import Strings
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import Postbox
import TGUIKit
import Translate

enum ChatHeaderLoomPanels {
    static let externallyDriven: Set<String> = ["chat.header.cluster", "chat.header.back", "chat.header.title", "chat.navigate", "chat.header.stack", "chat.header.search", "chat.header.searchtags", "chat.header.monoforum"]

    static func followsHeaderState(_ screenId: String) -> Bool {
        !externallyDriven.contains(screenId)
    }

    static func libraries(_ chatInteraction: ChatInteraction, panel: Signal<Value, NoError>, perform: @escaping (String, LoomChatHeaderAction, [Value]) -> Void) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.chatHeader])
        libraries.implementAction("chatHeader.restartTopic") { [weak chatInteraction] _, _ in
            chatInteraction?.restartTopic()
        }
        libraries.implementSource("chatHeader.panel") { _, _, push in
            let disposable = panel.start(next: { push($0) })
            return { disposable.dispose() }
        }
        for action in LoomChatHeaderAction.allCases {
            libraries.implementAction("chatHeader." + action.rawValue) { args, _ in
                guard let namespace = args.first?.asString else { return }
                perform(namespace, action, Array(args.dropFirst()))
            }
        }
        libraries.implementAction("chatHeader.dismiss") { [weak chatInteraction] _, _ in
            chatInteraction?.dismissPeerStatusOptions()
        }
        return libraries
    }

    static func perform(_ taps: [ChatHeaderTap], from view: ChatHeaderLoomPanelView) {
        let chatInteraction = view.chatInteraction
        let context = chatInteraction.interactionContext
        for tap in taps {
            switch tap {
            case .addContact:
                chatInteraction.addContact()
            case .blockContact:
                chatInteraction.blockContact()
            case .unarchive:
                chatInteraction.unarchive()
            case .reportBotInvitationSpam:
                chatInteraction.reportBotInvitationSpam()
            case .dismissPeerStatus:
                chatInteraction.dismissPeerStatusOptions()
            case .shareSelfContact:
                chatInteraction.shareSelfContact(nil)
            case .premiumBoarding:
                AppActions.perform(.featureShowProfilePremiumBoarding, context, chatInteraction.peerId)
            case .setPeerAvatar:
                chatInteraction.openSetPeerAvatar()
            case .toggleTranslate:
                chatInteraction.toggleTranslate()
            case .translateMenu:
                guard let translate = view.headerState.translate ?? chatInteraction.presentation.translateState, let event = view.menuEvent() else { continue }
                AppMenu.show(menu: chatTranslationSettingsMenu(chatInteraction: chatInteraction, translate: translate), event: event, for: view.menuAnchor)
            case let .requestInfo(text):
                if let window = view.menuAnchor._window {
                    alert(for: window, info: text)
                }
            case .openPendingRequests:
                chatInteraction.openPendingRequests()
            case let .dismissPendingRequests(peers):
                chatInteraction.dismissPendingRequests(peers)
            case let .manageBot(url):
                ChatUIHooks.shared.executeInAppLink(url as NSString, context, chatInteraction.openInfo)
            case .toggleBotPaused:
                context.engine.peers.toggleChatManagingBotIsPaused(chatId: chatInteraction.peerId)
            case .botSettingsMenu:
                guard let event = view.menuEvent() else { continue }
                AppMenu.show(menu: botSettingsMenu(context: context, peerId: chatInteraction.peerId), event: event, for: view.menuAnchor)
            case let .removeFee(peer, monoforum, title):
                removeFee(context: context, peer: peer, monoforum: monoforum, title: title)
            }
        }
    }

    static func botSettingsMenu(context: any AccountContextProtocol, peerId: PeerId) -> ContextMenu {
        let menu = ContextMenu()
        menu.addItem(ContextMenuItem(L.chat.botManagerContextManage, handler: {
            ChatNavigationHooks.shared.pushBusinessChatbot(context)
        }, itemImage: MenuAnimation.menu_gear.value))
        menu.addItem(ContextSeparatorItem())
        menu.addItem(ContextMenuItem(L.chat.botManagerContextRevoke, handler: {
            context.engine.peers.removeChatManagingBot(chatId: peerId)
        }, itemMode: .destruct, itemImage: MenuAnimation.menu_clear_history.value))
        return menu
    }

    static func removeFee(context: any AccountContextProtocol, peer: PeerId, monoforum: PeerId?, title: String) {
        let engine = context.engine
        let window = context.window
        let scope = monoforum == nil ? context.peerId : peer
        let target = monoforum ?? peer
        _ = showModalProgress(signal: engine.peers.getPaidMessagesRevenue(scopePeerId: scope, peerId: target), for: window).startStandalone(next: { amount in
            let option: String?
            if let amount, amount.value > 0 {
                option = L.chat.headerRemoveFeeConfirmOption(L.star.listItemCount(Int(amount.value)))
            } else {
                option = nil
            }
            let information = monoforum == nil ? L.chat.headerRemoveFeeConfirmInfo(title) : L.chat.headerRemoveFeeMonoforumConfirmInfo(title)
            verifyAlert(for: window, header: L.chat.headerRemoveFeeConfirmHeader, information: information, ok: L.chat.headerRemoveFeeConfirmOK, option: option, optionIsSelected: false, successHandler: { result in
                _ = engine.peers.addNoPaidMessagesException(scopePeerId: scope, peerId: target, refundCharged: result == .thrid).start()
            })
        })
    }

    static func environment(_ chatInteraction: ChatInteraction) -> LoomUIEnvironment? {
        (chatInteraction.interactionContext as? LoomUIContextProviding)?.loomUI
    }

    static func loomClass(_ main: ChatHeaderState.Value) -> ChatHeaderLoomPanelView.Type? {
        switch main {
        case .restartTopic:
            return ChatRestartTopicLoomView.self
        case .addContact:
            return ChatAddContactLoomView.self
        case .shareInfo:
            return ChatShareInfoLoomView.self
        case .report:
            return ChatReportLoomView.self
        case .setBotPhoto:
            return ChatSetBotPhotoLoomView.self
        case .requestChat:
            return ChatRequestChatLoomView.self
        case .removePaidMessages:
            return ChatRemovePaidLoomView.self
        case .pendingRequests:
            return ChatPendingRequestsLoomView.self
        case .pinned:
            return ChatPinnedLoomView.self
        case .promo:
            return ChatPromoLoomView.self
        default:
            return nil
        }
    }

    static func make(_ chatInteraction: ChatInteraction, state: ChatHeaderState, frame: NSRect, document: ChatHeaderDocumentView? = nil) -> ChatHeaderLoomPanelView? {
        guard let type = loomClass(state.main), type != ChatPinnedLoomView.self, let environment = environment(chatInteraction) else { return nil }
        return type.init(chatInteraction, environment: environment, state: state, frame: frame, document: document)
    }

    static func makePinned(_ chatInteraction: ChatInteraction, state: ChatHeaderState, frame: NSRect, document: ChatHeaderDocumentView? = nil) -> ChatPinnedLoomView? {
        guard let environment = environment(chatInteraction) else { return nil }
        return ChatPinnedLoomView(chatInteraction, environment: environment, state: state, frame: frame, document: document)
    }

    static func makeCluster(_ chatInteraction: ChatInteraction, environment: LoomUIEnvironment? = nil, document: ChatHeaderDocumentView? = nil) -> ChatHeaderClusterLoomView? {
        guard let environment = environment ?? self.environment(chatInteraction) else { return nil }
        return ChatHeaderClusterLoomView(chatInteraction, environment: environment, state: ChatHeaderState(main: .none), frame: .zero, document: document, documentKey: document == nil ? nil : "cluster")
    }

    static func makeSearchRow(_ chatInteraction: ChatInteraction, document: ChatHeaderDocumentView? = nil) -> ChatSearchRowLoomView? {
        guard let environment = self.environment(chatInteraction) else { return nil }
        return ChatSearchRowLoomView(chatInteraction, environment: environment, state: ChatHeaderState(main: .none), frame: NSMakeRect(0, 0, 380, 40), document: document)
    }

    static func makeTitle(_ chatInteraction: ChatInteraction, environment: LoomUIEnvironment? = nil, document: ChatHeaderDocumentView? = nil) -> ChatHeaderTitleLoomView? {
        guard let environment = environment ?? self.environment(chatInteraction) else { return nil }
        return ChatHeaderTitleLoomView(chatInteraction, environment: environment, state: ChatHeaderState(main: .none), frame: .zero, document: document, documentKey: document == nil ? nil : "title")
    }

    static func makeBack(_ chatInteraction: ChatInteraction, environment: LoomUIEnvironment? = nil, document: ChatHeaderDocumentView? = nil) -> ChatHeaderBackLoomView? {
        guard let environment = environment ?? self.environment(chatInteraction) else { return nil }
        return ChatHeaderBackLoomView(chatInteraction, environment: environment, state: ChatHeaderState(main: .none), frame: NSRect(x: 0, y: 0, width: 40, height: 40), document: document, documentKey: document == nil ? nil : "back")
    }

    static func makeDocument(_ chatInteraction: ChatInteraction, environment: LoomUIEnvironment? = nil, size: NSSize) -> ChatHeaderDocumentView? {
        return ChatHeaderDocumentView(chatInteraction, environment: environment, size: size)
    }

    static func documentKind(_ view: NSView) -> String? {
        switch view {
        case is ChatPinnedLoomView:
            return "pinned"
        case is ChatAddContactLoomView, is ChatShareInfoLoomView, is ChatReportLoomView, is ChatSetBotPhotoLoomView:
            return "actions"
        case is ChatPromoLoomView:
            return "promo"
        case is ChatRequestChatLoomView:
            return "requestchat"
        case is ChatRemovePaidLoomView:
            return "removepaid"
        case is ChatPendingRequestsLoomView:
            return "pendingrequests"
        case is ChatRestartTopicLoomView:
            return "restarttopic"
        case is ChatGroupCallLoomView:
            return "groupcall"
        case is ChatTranslateLoomView:
            return "translate"
        case is ChatBotAdLoomView:
            return "botad"
        case is ChatBotManagerLoomView:
            return "botmanager"
        case is ChatHeaderMonoforumLoomView:
            return "monoforum"
        default:
            return nil
        }
    }

    static func button(_ id: String, _ title: String, color: String, icon: String = "", highlight: String = "") -> Value {
        .record(["id": .string(id), "title": .string(title), "color": .string(color), "icon": .string(icon), "highlight": .string(highlight)])
    }

    static func actions(_ buttons: [Value], dismiss: Bool, areaInset: CGFloat = 0, height: CGFloat = 35, fit: Bool = false, panelHeight: CGFloat = 36, status: Value = .list([]), statusY: CGFloat = 0) -> Value {
        .record(["buttons": .list(buttons), "dismiss": .bool(dismiss), "dismissWidth": .double(Double(dismissSize.width)), "dismissY": .double(Double(centerY(dismissSize.height, in: panelHeight))),
                 "areaInset": .double(Double(areaInset)), "height": .double(Double(height)), "fit": .bool(fit), "status": status, "statusY": .double(Double(statusY))])
    }

    static func boldMarkerSpans(_ text: String) -> Value {
        let pieces = text.components(separatedBy: "**")
        var spans: [Value] = []
        for (index, piece) in pieces.enumerated() where !piece.isEmpty {
            var span: [String: Value] = ["text": .string(piece)]
            if index % 2 == 1, index < pieces.count - 1 {
                span["weight"] = .string("medium")
            }
            spans.append(.record(span))
        }
        return .list(spans)
    }

    static var dismissSize: NSSize {
        theme.icons.chat_header_dismiss.backingSize
    }

    static func centerY(_ height: CGFloat, in panel: CGFloat = 36) -> CGFloat {
        floorToScreenPixels(System.backingScale, (panel - height) / 2)
    }
}

enum ChatHeaderTap: Equatable {
    case addContact
    case blockContact
    case unarchive
    case reportBotInvitationSpam
    case dismissPeerStatus
    case shareSelfContact
    case premiumBoarding
    case setPeerAvatar
    case toggleTranslate
    case translateMenu
    case requestInfo(alert: String)
    case openPendingRequests
    case dismissPendingRequests([PeerId])
    case manageBot(url: String)
    case toggleBotPaused
    case botSettingsMenu
    case removeFee(peer: PeerId, monoforum: PeerId?, title: String)
}

enum ChatHeaderPanelActions {
    static func addContact(_ action: LoomChatHeaderAction) -> [ChatHeaderTap] {
        switch action {
        case .addContact:
            return [.addContact]
        case .blockContact:
            return [.blockContact]
        case .unarchive:
            return [.unarchive]
        default:
            return []
        }
    }

    static func shareInfo(_ action: LoomChatHeaderAction) -> [ChatHeaderTap] {
        action == .shareContact ? [.shareSelfContact, .dismissPeerStatus] : []
    }

    static func report(_ action: LoomChatHeaderAction, botInviter: Bool) -> [ChatHeaderTap] {
        switch action {
        case .reportSpam:
            return [botInviter ? .reportBotInvitationSpam : .blockContact]
        case .blockContact:
            return [.blockContact]
        case .unarchive:
            return [.unarchive]
        case .profilePremium:
            return [.premiumBoarding]
        default:
            return []
        }
    }

    static func setBotPhoto(_ action: LoomChatHeaderAction) -> [ChatHeaderTap] {
        action == .setBotPhoto ? [.setPeerAvatar] : []
    }

    static func translate(_ action: LoomChatHeaderAction, hasState: Bool) -> [ChatHeaderTap] {
        switch action {
        case .toggleTranslation:
            return [.toggleTranslate]
        case .translationMenu:
            return hasState ? [.translateMenu] : []
        default:
            return []
        }
    }

    static func requestChat(_ action: LoomChatHeaderAction, alert: String?) -> [ChatHeaderTap] {
        guard action == .requestChat else { return [] }
        return (alert.map { [ChatHeaderTap.requestInfo(alert: $0)] } ?? []) + [.openPendingRequests]
    }

    static func botManager(_ action: LoomChatHeaderAction, hasBot: Bool, manageUrl: String?) -> [ChatHeaderTap] {
        guard hasBot else { return [] }
        switch action {
        case .manageBot:
            return manageUrl.map { [ChatHeaderTap.manageBot(url: $0)] } ?? []
        case .toggleBotPaused:
            return [.toggleBotPaused]
        case .botSettingsMenu:
            return [.botSettingsMenu]
        default:
            return []
        }
    }

    static func removePaid(_ action: LoomChatHeaderAction, peer: PeerId?, monoforum: PeerId?, title: String) -> [ChatHeaderTap] {
        guard action == .removeFee, let peer else { return [] }
        return [.removeFee(peer: peer, monoforum: monoforum, title: title)]
    }

    static func pendingRequests(_ action: LoomChatHeaderAction, peers: [PeerId]) -> [ChatHeaderTap] {
        switch action {
        case .dismissPendingRequests:
            return [.dismissPendingRequests(peers)]
        case .openPendingRequests:
            return [.openPendingRequests]
        default:
            return []
        }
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
        case .immediate:
            self = .none
        case let .animated(duration, curve):
            self.init(duration: duration, curve: ChatHeaderLoomMotion.curve(curve))
        }
    }

    static func curve(_ curve: ContainedViewLayoutTransitionCurve) -> String {
        switch curve {
        case .linear:
            return "linear"
        case .easeOut:
            return "easeOut"
        case .easeInOut, .spring, .legacy:
            return "easeInOut"
        }
    }
}

final class ChatRestartTopicLoomView: ChatHeaderLoomPanelView {
    override class var screenId: String { "chat.header.restarttopic" }
}

final class ChatAddContactLoomView: ChatHeaderLoomPanelView {
    override class var screenId: String { "chat.header.actions" }
    override class var childControlIds: Set<String> { ["add", "block", "unarchive", "dismiss"] }

    override class func record(_ state: ChatHeaderState, chatInteraction: ChatInteraction) -> Value {
        guard case let .addContact(canBlock, autoArchived) = state.main else { return ChatHeaderLoomPanels.actions([], dismiss: true) }
        var buttons: [Value] = []
        if !autoArchived {
            let title: String
            if !canBlock, let peer = chatInteraction.peer {
                title = L.peerInfo.addUserToContact(peer.compactDisplayTitle)
            } else {
                title = L.peerInfo.addContact
            }
            buttons.append(ChatHeaderLoomPanels.button("add", title, color: "text"))
        }
        if canBlock {
            buttons.append(ChatHeaderLoomPanels.button("block", L.peerInfo.blockUser, color: "red"))
        }
        if autoArchived {
            buttons.append(ChatHeaderLoomPanels.button("unarchive", L.peerInfo.unarchive, color: "text"))
        }
        return ChatHeaderLoomPanels.actions(buttons, dismiss: true)
    }

    override func perform(_ action: LoomChatHeaderAction, arguments: [Value]) {
        ChatHeaderLoomPanels.perform(ChatHeaderPanelActions.addContact(action), from: self)
    }
}

final class ChatShareInfoLoomView: ChatHeaderLoomPanelView {
    override class var screenId: String { "chat.header.actions" }
    override class var childControlIds: Set<String> { ["share", "dismiss"] }

    static func record(height: CGFloat) -> Value {
        ChatHeaderLoomPanels.actions([ChatHeaderLoomPanels.button("share", L.peerInfo.shareMyInfo, color: "text")], dismiss: true, height: height, fit: true, panelHeight: height)
    }

    override class func record(_ state: ChatHeaderState, chatInteraction: ChatInteraction) -> Value {
        record(height: 36)
    }

    override func sizeRecord(_ size: NSSize) -> Value? {
        ChatShareInfoLoomView.record(height: size.height)
    }

    override func perform(_ action: LoomChatHeaderAction, arguments: [Value]) {
        ChatHeaderLoomPanels.perform(ChatHeaderPanelActions.shareInfo(action), from: self)
    }
}

final class ChatReportLoomView: ChatHeaderLoomPanelView {
    override class var screenId: String { "chat.header.actions" }
    override class var childControlIds: Set<String> { ["report", "blockBot", "unarchive", "dismiss", "status"] }

    static func record(_ state: ChatHeaderState, chatInteraction: ChatInteraction, width: CGFloat?) -> Value {
        guard case let .report(autoArchived, _, invitedBot) = state.main else { return ChatHeaderLoomPanels.actions([], dismiss: true) }
        var buttons: [Value] = []
        if invitedBot.isEmpty || invitedBot.contains(.canReport) {
            buttons.append(ChatHeaderLoomPanels.button("report", L.chat.headerReportSpam, color: "red"))
        }
        let blockBot = invitedBot.contains(.canBlock)
        if blockBot {
            buttons.append(ChatHeaderLoomPanels.button("blockBot", L.chat.headerControllerBlockBot, color: "red"))
        }
        if autoArchived {
            buttons.append(ChatHeaderLoomPanels.button("unarchive", L.peerInfo.unarchive, color: "text"))
        }
        let areaInset = blockBot ? ChatHeaderLoomPanels.dismissSize.width + 18 : 0
        guard case let .report(_, status?, _) = state.main else {
            return ChatHeaderLoomPanels.actions(buttons, dismiss: true, areaInset: areaInset)
        }
        return ChatHeaderLoomPanels.actions(buttons, dismiss: true, areaInset: areaInset, height: 66 - .borderSize, panelHeight: 66, status: ChatReportLoomView.statusSpans(status.fileId), statusY: 66 - 5 - ChatReportLoomView.statusHeight(width ?? 380))
    }

    static func statusText() -> String {
        L.customStatus.reportSpam
    }

    static func statusSpans(_ fileId: Int64) -> Value {
        var spans: [[String: Value]] = []
        var rest = Substring(statusText())
        if let marker = rest.range(of: clown) {
            spans.append(["text": .string(String(rest[..<marker.lowerBound]))])
            spans.append(["text": .string(clown), "emoji": .string("\(fileId)")])
            rest = rest[marker.upperBound...]
        }
        if let open = rest.range(of: "["), let close = rest.range(of: "]()", range: open.upperBound..<rest.endIndex) {
            spans.append(["text": .string(String(rest[..<open.lowerBound]))])
            spans.append(["text": .string(String(rest[open.upperBound..<close.lowerBound])), "weight": .string("medium"), "color": .string("link"), "link": .string("premium")])
            rest = rest[close.upperBound...]
        }
        spans.append(["text": .string(String(rest))])
        return .list(spans.filter { $0["text"] != .string("") }.map { .record($0) })
    }

    static func statusHeight(_ width: CGFloat) -> CGFloat {
        let attr = parseMarkdownIntoAttributedString(statusText(), attributes: MarkdownAttributes(body: MarkdownAttributeSet(font: .normal(.short), textColor: theme.colors.grayText), bold: MarkdownAttributeSet(font: .medium(.short), textColor: theme.colors.grayText), link: MarkdownAttributeSet(font: .medium(.short), textColor: theme.colors.link), linkAttribute: { contents in
            return (NSAttributedString.Key.link.rawValue, contents as Any)
        }))
        let layout = TextViewLayout(attr, alignment: .center)
        layout.measure(width: width - 80)
        return layout.layoutSize.height
    }

    override func sizeRecord(_ size: NSSize) -> Value? {
        guard case .report(_, _?, _) = headerState.main else { return nil }
        return ChatReportLoomView.record(headerState, chatInteraction: chatInteraction, width: size.width)
    }

    override class func record(_ state: ChatHeaderState, chatInteraction: ChatInteraction) -> Value {
        record(state, chatInteraction: chatInteraction, width: nil)
    }

    override func perform(_ action: LoomChatHeaderAction, arguments: [Value]) {
        ChatHeaderLoomPanels.perform(ChatHeaderPanelActions.report(action, botInviter: chatInteraction.presentation.peerStatus?.peerStatusSettings?.botInviterId != nil), from: self)
    }
}

final class ChatSetBotPhotoLoomView: ChatHeaderLoomPanelView {
    override class var screenId: String { "chat.header.actions" }
    override class var childControlIds: Set<String> { ["setPhoto"] }

    override class func record(_ state: ChatHeaderState, chatInteraction: ChatInteraction) -> Value {
        ChatHeaderLoomPanels.actions([ChatHeaderLoomPanels.button("setPhoto", L.chatHeader.controllerSetProfilePhoto, color: "accent", icon: "icon.chatAttachCamera", highlight: "accentHighlight")], dismiss: false)
    }

    override func perform(_ action: LoomChatHeaderAction, arguments: [Value]) {
        ChatHeaderLoomPanels.perform(ChatHeaderPanelActions.setBotPhoto(action), from: self)
    }
}

final class ChatTranslateLoomView: ChatHeaderLoomPanelView {
    override class var screenId: String { "chat.header.translate" }
    override class var childControlIds: Set<String> { ["options"] }

    struct Line: Equatable {
        let key: Int
        var text: String
        var y: CGFloat
        var alpha: CGFloat
        var motion: ChatHeaderLoomMotion
    }

    private var translateState: ChatPresentationInterfaceState.TranslateState?
    private var lines: [Line] = []
    private var nextKey = 0
    private var removals: [Int: DispatchWorkItem] = [:]
    private var resize: (size: NSSize, motion: ChatHeaderLoomMotion)?
    private var morph: ChatHeaderLoomMotion = .none

    static let morphMotion = ChatHeaderLoomMotion(duration: 0.2, curve: "easeOut")

    deinit {
        removals.values.forEach { $0.cancel() }
    }

    static func resizeMotion(previous: (size: NSSize, motion: ChatHeaderLoomMotion)?, size: NSSize, layout: ChatHeaderLoomMotion) -> ChatHeaderLoomMotion {
        guard let previous, previous.size == size else { return layout }
        return previous.motion
    }

    static func text(_ state: ChatHeaderState) -> String {
        guard let translate = state.translate, let language = Translate.find(translate.to) else { return "" }
        if translate.translate {
            if let from = translate.from.flatMap(Translate.find) {
                return L.chat.translateShowOriginal + " (\(from.language))"
            }
            return L.chat.translateShowOriginal
        }
        return L.chat.translateTo(_NSLocalizedString(language.localizationKey))
    }

    static func slide(translated: Bool, height: CGFloat) -> (removeTo: CGFloat, appearFrom: CGFloat) {
        translated ? (height, -height) : (-height, height)
    }

    override class func record(_ state: ChatHeaderState, chatInteraction: ChatInteraction) -> Value {
        record(state, height: 36)
    }

    static func record(_ state: ChatHeaderState, height: CGFloat) -> Value {
        record(state, lines: [Line(key: 0, text: text(state), y: 0, alpha: 1, motion: .none)], height: height, width: 0, resize: .none)
    }

    static func record(_ state: ChatHeaderState, lines: [Line], height: CGFloat, width: CGFloat, resize: ChatHeaderLoomMotion, morph: ChatHeaderLoomMotion = .none) -> Value {
        let actions = theme.icons.chat_header_translate_actions.backingSize
        let items: [Value] = lines.map { line in
            .record([
                "key": .double(Double(line.key)),
                "text": .string(line.text),
                "y": .double(Double(line.y)),
                "alpha": .double(Double(line.alpha)),
                "duration": .double(line.motion.duration),
                "curve": .string(line.motion.curve),
            ])
        }
        return .record([
            "text": .string(lines.last?.text ?? ""),
            "lines": .list(items),
            "translated": .bool(state.translate?.translate == true),
            "actionsWidth": .double(Double(actions.width)),
            "actionsY": .double(Double(ChatHeaderLoomPanels.centerY(actions.height, in: height))),
            "height": .double(Double(height)),
            "width": .double(Double(width)),
            "resize": .double(resize.duration),
            "resizeCurve": .string(resize.curve),
            "morph": .double(morph.duration),
        ])
    }

    override func initialRecord(_ state: ChatHeaderState) -> Value {
        translateState = state.translate
        nextKey += 1
        lines = [Line(key: nextKey, text: ChatTranslateLoomView.text(state), y: 0, alpha: 1, motion: .none)]
        return currentRecord(frame.size)
    }

    private func currentRecord(_ size: NSSize, motion: ChatHeaderLoomMotion? = nil) -> Value {
        let resize = motion ?? layoutMotion
        self.resize = (size, resize)
        return ChatTranslateLoomView.record(headerState, lines: lines, height: size.height > 0 ? size.height : 36, width: size.width, resize: resize, morph: morph)
    }

    override func update(with state: ChatHeaderState, animated: Bool) {
        let updated = state.translate?.translate != translateState?.translate
        translateState = state.translate
        let text = ChatTranslateLoomView.text(state)
        if updated && animated && frame.height > 0 && !lines.isEmpty {
            begin(text, translated: state.translate?.translate == true)
        } else if updated || !animated || lines.isEmpty {
            removals.values.forEach { $0.cancel() }
            removals.removeAll()
            morph = .none
            nextKey += 1
            lines = [Line(key: nextKey, text: text, y: 0, alpha: 1, motion: .none)]
        } else if var current = lines.popLast() {
            current.text = text
            lines.append(current)
        }
        super.update(with: state, animated: animated)
    }

    private func begin(_ text: String, translated: Bool) {
        let (removeTo, appearFrom) = ChatTranslateLoomView.slide(translated: translated, height: frame.height)
        nextKey += 1
        let key = nextKey
        let leaving = lines.last?.key
        morph = ChatTranslateLoomView.morphMotion
        lines.append(Line(key: key, text: text, y: appearFrom, alpha: 0, motion: .none))
        push(currentRecord(frame.size))
        if let document {
            document.flushNow()
        } else {
            loomScreen?.view.updateNow()
        }
        lines = lines.map { line in
            var line = line
            if line.key == key {
                line.y = 0
                line.alpha = 1
                line.motion = ChatHeaderLoomMotion(duration: 0.2, curve: "easeOut")
            } else if line.key == leaving {
                line.y = removeTo
                line.motion = ChatHeaderLoomMotion(duration: 0.2, curve: "easeInOut")
            }
            return line
        }
        if let leaving {
            let removal = DispatchWorkItem { [weak self] in
                self?.finish(leaving: leaving, settled: key)
            }
            removals[leaving] = removal
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: removal)
        }
    }

    private func finish(leaving: Int, settled: Int) {
        removals[leaving] = nil
        morph = .none
        lines.removeAll { $0.key == leaving }
        lines = lines.map { line in
            var line = line
            if line.key == settled {
                line.motion = .none
            }
            return line
        }
        push(currentRecord(frame.size))
    }

    override func sizeRecord(_ size: NSSize) -> Value? {
        currentRecord(size, motion: ChatTranslateLoomView.resizeMotion(previous: resize, size: size, layout: layoutMotion))
    }

    override func stateRecord() -> Value {
        currentRecord(frame.size)
    }

    override func perform(_ action: LoomChatHeaderAction, arguments: [Value]) {
        ChatHeaderLoomPanels.perform(ChatHeaderPanelActions.translate(action, hasState: (translateState ?? chatInteraction.presentation.translateState) != nil), from: self)
    }
}

final class ChatRequestChatLoomView: ChatHeaderLoomPanelView {
    override class var screenId: String { "chat.header.requestchat" }
    override class var childControlIds: Set<String> { ["dismiss"] }

    override class func record(_ state: ChatHeaderState, chatInteraction: ChatInteraction) -> Value {
        record(state, width: 0)
    }

    private var singleLine: (text: String, width: CGFloat)?

    static func layout(_ text: String) -> TextViewLayout {
        let attr = NSMutableAttributedString()
        _ = attr.append(string: text, color: theme.colors.text, font: .normal(.text))
        attr.detectBoldColorInString(with: .medium(.text))
        return TextViewLayout(attr)
    }

    static func record(_ state: ChatHeaderState, width: CGFloat, singleLineWidth: CGFloat = .greatestFiniteMagnitude) -> Value {
        guard case let .requestChat(text, _) = state.main else { return .null }
        let dismiss = ChatHeaderLoomPanels.dismissSize
        var overflowY: CGFloat = 0
        if width > 0, singleLineWidth > width - 60 {
            let layout = ChatRequestChatLoomView.layout(text)
            layout.measure(width: width - 60)
            overflowY = min(0, round((36 - layout.layoutSize.height) / 2))
        }
        return .record([
            "spans": ChatHeaderLoomPanels.boldMarkerSpans(text),
            "text": .string(text.replacingOccurrences(of: "**", with: "")),
            "dismissWidth": .double(Double(dismiss.width)),
            "dismissY": .double(Double(ChatHeaderLoomPanels.centerY(dismiss.height))),
            "overflowY": .double(Double(overflowY)),
        ])
    }

    override func sizeRecord(_ size: NSSize) -> Value? {
        guard case let .requestChat(text, _) = headerState.main else { return nil }
        if singleLine?.text != text {
            let layout = ChatRequestChatLoomView.layout(text)
            layout.measure(width: .greatestFiniteMagnitude)
            singleLine = (text, layout.layoutSize.width)
        }
        return ChatRequestChatLoomView.record(headerState, width: size.width, singleLineWidth: singleLine?.width ?? .greatestFiniteMagnitude)
    }

    override func perform(_ action: LoomChatHeaderAction, arguments: [Value]) {
        var alertText: String?
        if case let .requestChat(_, text) = headerState.main {
            alertText = text
        }
        ChatHeaderLoomPanels.perform(ChatHeaderPanelActions.requestChat(action, alert: alertText), from: self)
    }
}

final class ChatBotManagerLoomView: ChatHeaderLoomPanelView {
    override class var screenId: String { "chat.header.botmanager" }
    override class var childControlIds: Set<String> { ["avatar", "stop", "setup"] }

    override class func makeImages(_ chatInteraction: ChatInteraction) -> LoomImageSource? {
        LoomPeerAvatars(account: chatInteraction.interactionContext.account, fallback: (chatInteraction.interactionContext as? LoomUIContextProviding)?.loomImages, placeholderFont: { _ in .avatar(.title) })
    }

    override func prepare(_ state: ChatHeaderState) {
        if let peer = state.botManager?.peer._asPeer() {
            (images as? LoomPeerAvatars)?.update([peer])
        }
    }

    override class func record(_ state: ChatHeaderState, chatInteraction: ChatInteraction) -> Value {
        guard let data = state.botManager else { return .null }
        let status: String
        if data.settings.isPaused {
            status = L.chat.botManagerPaused
        } else if data.settings.canReply {
            status = L.chat.botManagerFullAccess
        } else {
            status = L.chat.botManagerReadOnly
        }
        let stop = data.settings.isPaused ? L.chat.botManagerStart : L.chat.botManagerStop
        let stopLayout = TextViewLayout(.initialize(string: stop, color: theme.colors.underSelectedColor, font: .medium(.text)), maximumNumberOfLines: 1, truncationType: .end, alignment: .center)
        stopLayout.measure(width: .greatestFiniteMagnitude)
        let setup = theme.icons.chat_header_bot_settings.backingSize
        return .record([
            "avatar": .string(LoomPeerAvatars.name(data.peer.id)),
            "title": .string(data.peer._asPeer().displayTitle),
            "status": .string(status),
            "stop": .string(stop),
            "showStop": .bool(data.settings.canReply || data.settings.isPaused),
            "stopWidth": .double(Double(stopLayout.layoutSize.width + 8)),
            "stopHeight": .double(Double(stopLayout.layoutSize.height + 4)),
            "setupWidth": .double(Double(setup.width)),
            "setupY": .double(Double(ChatHeaderLoomPanels.centerY(setup.height, in: 40))),
        ])
    }

    override func perform(_ action: LoomChatHeaderAction, arguments: [Value]) {
        ChatHeaderLoomPanels.perform(ChatHeaderPanelActions.botManager(action, hasBot: headerState.botManager != nil, manageUrl: headerState.botManager?.settings.manageUrl), from: self)
    }
}

final class ChatRemovePaidLoomView: ChatHeaderLoomPanelView {
    override class var screenId: String { "chat.header.removepaid" }
    override class var childControlIds: Set<String> { ["removeFee"] }

    override class func record(_ state: ChatHeaderState, chatInteraction: ChatInteraction) -> Value {
        guard case let .removePaidMessages(peer, amount) = state.main else { return .null }
        let text: String
        if let data = chatInteraction.presentation.removePaidMessageFeeData {
            text = L.chat.headerRemoveFeeMonoforumText(data.peer._asPeer().compactDisplayTitle.prefixWithDots(30), clown_space + amount.stringValue)
        } else {
            text = L.chat.headerRemoveFeeText(peer.compactDisplayTitle.prefixWithDots(30), clown_space + amount.stringValue)
        }
        var spans: [Value] = []
        if let marker = text.range(of: clown) {
            spans = [
                .record(["text": .string(String(text[..<marker.lowerBound]))]),
                .record(["text": .string(clown), "emoji": .string("image:star_small")]),
                .record(["text": .string(String(text[marker.upperBound...]))]),
            ]
        } else {
            spans = [.record(["text": .string(text)])]
        }
        return .record(["spans": .list(spans), "text": .string(text.replacingOccurrences(of: clown, with: ""))])
    }

    override func perform(_ action: LoomChatHeaderAction, arguments: [Value]) {
        guard case let .removePaidMessages(peer, _) = headerState.main else { return }
        let monoforum = chatInteraction.presentation.removePaidMessageFeeData?.peer._asPeer()
        ChatHeaderLoomPanels.perform(ChatHeaderPanelActions.removePaid(action, peer: peer.id, monoforum: monoforum?.id, title: (monoforum ?? peer).displayTitle), from: self)
    }
}

final class ChatHeaderPendingAvatars: LoomImageSource {
    static let clipPrefix = "peerClip:"
    let avatars: LoomPeerAvatars

    init(account: Account, fallback: LoomImageSource?) {
        self.avatars = LoomPeerAvatars(account: account, fallback: fallback, placeholderFont: { size in .avatar(size.height / 3 + 3) })
    }

    static func clipName(_ peerId: PeerId) -> String {
        clipPrefix + String(peerId.toInt64())
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(ChatHeaderPendingAvatars.clipPrefix) || avatars.handles(name)
    }

    func appliesTransforms(_ name: String) -> Bool {
        !name.hasPrefix(ChatHeaderPendingAvatars.clipPrefix) && avatars.appliesTransforms(name)
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        avatars.inlineMedia(id, size: size, tint: tint)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix(ChatHeaderPendingAvatars.clipPrefix) else { return avatars.loadImage(name, size: size, scale: scale, options: options, update: update) }
        return loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix(ChatHeaderPendingAvatars.clipPrefix) else { return avatars.loadImage(name, size: size, scale: scale, update: update) }
        let peer = LoomPeerAvatars.name(PeerId(Int64(name.dropFirst(ChatHeaderPendingAvatars.clipPrefix.count)) ?? 0))
        return avatars.loadImage(peer, size: size, scale: scale) { image, animated in
            update(image.map { ChatHeaderPendingAvatars.clip($0, size: size, inset: 3) }, animated)
        }
    }

    static func clip(_ image: CGImage, size: CGSize, inset: CGFloat) -> CGImage {
        generateImage(size, scale: System.backingScale, rotatedContext: { size, context in
            context.clear(CGRect(origin: CGPoint(), size: size))
            context.translateBy(x: size.width / 2.0, y: size.height / 2.0)
            context.scaleBy(x: 1.0, y: -1.0)
            context.translateBy(x: -size.width / 2.0, y: -size.height / 2.0)
            context.draw(image, in: CGRect(origin: CGPoint(), size: size))
            context.translateBy(x: size.width / 2.0, y: size.height / 2.0)
            context.scaleBy(x: 1.0, y: -1.0)
            context.translateBy(x: -size.width / 2.0, y: -size.height / 2.0)
            context.setBlendMode(.copy)
            context.setFillColor(NSColor.clear.cgColor)
            context.fillEllipse(in: CGRect(origin: CGPoint(), size: size).insetBy(dx: -(inset / 2), dy: -(inset / 2)).offsetBy(dx: -(size.width - inset), dy: 0.0))
        }) ?? image
    }
}

final class ChatPendingRequestsLoomView: ChatHeaderLoomPanelView {
    override class var screenId: String { "chat.header.pendingrequests" }
    override class var childControlIds: Set<String> { ["dismiss"] }

    override class func makeImages(_ chatInteraction: ChatInteraction) -> LoomImageSource? {
        ChatHeaderPendingAvatars(account: chatInteraction.interactionContext.account, fallback: (chatInteraction.interactionContext as? LoomUIContextProviding)?.loomImages)
    }

    static func peers(_ state: ChatHeaderState) -> [Peer] {
        guard case let .pendingRequests(_, importers) = state.main else { return [] }
        return Array(importers.compactMap { $0.peer.peer }.prefix(3))
    }

    override func prepare(_ state: ChatHeaderState) {
        (images as? ChatHeaderPendingAvatars)?.avatars.update(ChatPendingRequestsLoomView.peers(state))
    }

    override class func record(_ state: ChatHeaderState, chatInteraction: ChatInteraction) -> Value {
        guard case let .pendingRequests(count, _) = state.main else { return .null }
        let peers = ChatPendingRequestsLoomView.peers(state)
        let title = L.chat.headerRequestToJoin(count)
        let layout = TextViewLayout(.initialize(string: title, color: theme.colors.text, font: .medium(.text)), maximumNumberOfLines: 1)
        layout.measure(width: .greatestFiniteMagnitude)
        let avatars: [Value] = peers.enumerated().reversed().map { index, peer in
            .record(["key": .string(String(peer.id.toInt64())), "name": .string(index == 0 ? LoomPeerAvatars.name(peer.id) : ChatHeaderPendingAvatars.clipName(peer.id)), "x": .double(Double(index * 27))])
        }
        let dismiss = ChatHeaderLoomPanels.dismissSize
        return .record([
            "avatars": .list(avatars),
            "count": .double(Double(peers.count)),
            "title": .string(title),
            "titleWidth": .double(Double(layout.layoutSize.width)),
            "dismissWidth": .double(Double(dismiss.width)),
            "dismissY": .double(Double(ChatHeaderLoomPanels.centerY(dismiss.height))),
        ])
    }

    override func perform(_ action: LoomChatHeaderAction, arguments: [Value]) {
        ChatHeaderLoomPanels.perform(ChatHeaderPanelActions.pendingRequests(action, peers: ChatPendingRequestsLoomView.peers(headerState).map { $0.id }), from: self)
    }
}


struct ChatHeaderClusterButton: Equatable {
    let id: String
    let image: CGImage?
    let label: String
    let value: String

    static func == (lhs: ChatHeaderClusterButton, rhs: ChatHeaderClusterButton) -> Bool {
        lhs.id == rhs.id && lhs.image === rhs.image && lhs.label == rhs.label && lhs.value == rhs.value
    }
}

final class ChatHeaderClusterImages: LoomImageSource {
    static let prefix = "chatHeaderCluster:"
    private var images: [String: CGImage] = [:]
    private var current: [String: (image: CGImage, name: String)] = [:]
    private var revision = 0

    func names(_ buttons: [ChatHeaderClusterButton]) -> [String] {
        var images: [String: CGImage] = [:]
        let names: [String] = buttons.map { button in
            guard let image = button.image else { return "" }
            let name: String
            if let existing = current[button.id], existing.image === image {
                name = existing.name
            } else {
                revision += 1
                name = ChatHeaderClusterImages.prefix + button.id + ":" + String(revision)
                current[button.id] = (image, name)
            }
            images[name] = image
            return name
        }
        self.images.merge(images, uniquingKeysWith: { _, new in new })
        let live = Set(current.values.map(\.name))
        self.images = self.images.filter { live.contains($0.key) }
        return names
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(ChatHeaderClusterImages.prefix)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        update(images[name], false)
        return nil
    }
}

final class ChatHeaderClusterLoomView: ChatHeaderLoomPanelView {
    override class var screenId: String { "chat.header.cluster" }

    var onAction: ((LoomChatHeaderAction) -> Void)?

    override class func makeImages(_ chatInteraction: ChatInteraction) -> LoomImageSource? {
        ChatHeaderClusterImages()
    }

    override class func record(_ state: ChatHeaderState, chatInteraction: ChatInteraction) -> Value {
        .record(["buttons": .list([]), "done": .bool(false), "duration": .double(0.2)])
    }

    private var lastInput: (buttons: [ChatHeaderClusterButton], done: Bool, duration: Double)?

    func update(buttons: [ChatHeaderClusterButton], done: Bool, duration: Double) {
        if let lastInput, lastInput.buttons == buttons, lastInput.done == done, lastInput.duration == duration {
            return
        }
        lastInput = (buttons, done, duration)
        let names = (images as? ChatHeaderClusterImages)?.names(buttons) ?? []
        let list: [Value] = zip(buttons, names).map { button, name in
            let size = button.image?.backingSize ?? .zero
            return .record(["id": .string(button.id), "icon": .string(name), "w": .double(Double(size.width)), "h": .double(Double(size.height)),
                            "label": .string(button.label), "value": .string(button.value), "morph": .string(button.id == "menu" && done ? "done" : button.id)])
        }
        push(.record(["buttons": .list(list), "done": .bool(done), "duration": .double(duration)]))
    }

    override func perform(_ action: LoomChatHeaderAction, arguments: [Value]) {
        onAction?(action)
    }
}

final class ChatHeaderBackLoomView: ChatHeaderLoomPanelView {
    override class var screenId: String { "chat.header.back" }

    override class func makeImages(_ chatInteraction: ChatInteraction) -> LoomImageSource? {
        ChatHeaderClusterImages()
    }

    override class func record(_ state: ChatHeaderState, chatInteraction: ChatInteraction) -> Value {
        .record(["icon": .string(""), "w": .double(0), "h": .double(0)])
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    func update(icon: CGImage) {
        let name = (images as? ChatHeaderClusterImages)?.names([ChatHeaderClusterButton(id: "back", image: icon, label: "", value: "")]).first ?? ""
        let size = icon.backingSize
        push(.record(["icon": .string(name), "w": .double(Double(size.width)), "h": .double(Double(size.height))]))
    }
}
