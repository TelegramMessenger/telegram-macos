#if LOOM_BENCH
import Cocoa
import ColorPalette
import Localization
import LoomCore
import TGUIKit
import Postbox
import TelegramCallsCore
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import InputDataUI
import LoomUI
import LoomTelegram

final class ChatHeaderFlowProbeView: ChatHeaderLoomPanelView {
    override class var screenId: String { "chat.header.translate" }
    override class var childControlIds: Set<String> { ["options"] }

    private(set) var taps: [(id: String, event: NSEvent?)] = []
    private(set) var childPresses: [(id: String, pressed: Bool)] = []

    override class func record(_ state: ChatHeaderState, chatInteraction: ChatInteraction) -> Value {
        ChatTranslateLoomView.record(state, height: 36)
    }

    override func sizeRecord(_ size: NSSize) -> Value? {
        ChatTranslateLoomView.record(headerState, height: size.height)
    }

    override func perform(_ action: LoomChatHeaderAction, arguments: [Value]) {
        switch action {
        case .translationMenu: taps.append(("menu", menuEvent()))
        case .toggleTranslation: taps.append(("translate", menuEvent()))
        default: break
        }
    }

    override func childPressDidChange(_ id: String, pressed: Bool) {
        childPresses.append((id, pressed))
    }
}

public final class ChatHeaderLoomBench {
    public static let parts = ["bar-status", "bar-done", "addcontact", "report", "shareinfo", "setbotphoto", "translate", "requestchat", "restarttopic", "removepaid", "pendingrequests", "botmanager", "promo", "groupcall", "pinned", "botad", "navigate"]

    public let view: NSView
    private let interaction: ChatInteraction
    private let part: String
    private let width: CGFloat
    private let panelSize: NSSize
    private var content: NSView?
    private var bar: ChatHeaderBubblesView?
    private var scroller: ChatNavigationScroller?
    private var document: ChatHeaderDocumentView?
    private var panel: ChatHeaderLoomPanelView?
    private var stack: ChatHeaderController?
    private var state: ChatHeaderState
    private var step = 0

    public static func size(part: String, width: CGFloat, context: any AccountContextProtocol) -> NSSize {
        if part == "stack" {
            return NSMakeSize(width, 260)
        }
        if part.hasPrefix("bar") {
            return NSMakeSize(width, ChatHeaderBubblesView.totalHeight)
        }
        if part == "navigate" {
            return NSMakeSize(64, 64)
        }
        let state = ChatHeaderLoomBench.state(part, interaction: ChatInteraction(chatLocation: .peer(context.peerId), context: context), width: width)
        return NSMakeSize(width, ChatHeaderLoomBench.height(part, state: state))
    }

    public init?(context: any AccountContextProtocol, environment: LoomUIEnvironment, part: String, loom: Bool, width: CGFloat, peerView: PeerView?) {
        self.part = part
        self.width = width
        let interaction = ChatInteraction(chatLocation: .peer(peerView?.peerId ?? context.peerId), context: context)
        self.interaction = interaction
        self.state = ChatHeaderLoomBench.state(part, interaction: interaction, width: width)
        let size = ChatHeaderLoomBench.size(part: part, width: width, context: context)
        self.panelSize = size
        self.view = part == "stack" ? View(frame: size.bounds) : NSView(frame: size.bounds)
        if part == "stack" {
            let bar = ChatHeaderBubblesView(frame: NSMakeRect(0, 0, width, ChatHeaderBubblesView.totalHeight), chatInteraction: interaction, loomEnvironment: environment)
            bar.update(peerView, story: nil, counters: .init(), animated: false)
            self.bar = bar
            view.addSubview(bar)
            let stack = ChatHeaderController(interaction)
            stack.glassStack = bar
            self.stack = stack
            setStack(primary: "pinned", accessories: true, animated: false)
            return
        } else if part.hasPrefix("bar") {
            let bar = ChatHeaderBubblesView(frame: size.bounds, chatInteraction: interaction, loomEnvironment: loom ? environment : nil)
            bar.hasBackButton = true
            bar.update(peerView, story: nil, counters: .init(), animated: false)
            self.bar = bar
            content = bar
        } else if part == "navigate" {
            let scroller = ChatNavigationScroller(.scroller)
            if loom {
                ChatNavigateLoom.attach(scroller, chatInteraction: interaction, environment: environment)
            }
            scroller.updateCount(7)
            self.scroller = scroller
            content = scroller
        } else {
            let rect = size.bounds
            if loom {
                guard let type = ChatHeaderLoomBench.loomType(part), let document = ChatHeaderLoomPanels.makeDocument(interaction, environment: environment, size: size) else { return nil }
                guard let panel = type.init(interaction, environment: environment, state: state, frame: rect, document: document), ChatHeaderLoomPanels.documentKind(panel) != nil else { return nil }
                if part == "groupcall" || part == "translate" {
                    panel.update(with: state, animated: false)
                }
                panel.measure(width)
                self.document = document
                self.panel = panel
                content = document
            } else {
                return nil
            }
        }
        guard let content else { return nil }
        content.frame = NSRect(origin: .zero, size: size)
        view.addSubview(content)
        layoutDocument(size, animated: false)
        content.layoutSubtreeIfNeeded()
    }

    public func setStack(primary: String, accessories: Bool, animated: Bool) {
        guard let stack, let bar, let host = view as? View else { return }
        var state = Self.state(primary, interaction: interaction, width: width)
        if accessories {
            state.voiceChat = Self.state("groupcall", interaction: interaction, width: width).voiceChat
            state.translate = Self.state("translate", interaction: interaction, width: width).translate
            state.botAd = Self.state("botad", interaction: interaction, width: width).botAd
        }
        bar.connectionStatus = accessories ? .connecting(proxyAddress: nil, proxyHasConnectionIssues: false) : .online(proxyAddress: nil)
        stack.updateState(state, animated: animated, for: host, inset: 0, relativeView: bar)
        let frame = NSMakeRect(12, bar.frame.maxY, width - 24, state.height)
        stack.measure(frame.width)
        stack.updateLayout(size: frame.size, containerFrame: frame, transition: .immediate)
        view.layoutSubtreeIfNeeded()
    }

    public var stackKeys: [String] { bar?.headerDocument?.stackKeys() ?? [] }

    private func layoutDocument(_ size: NSSize, animated: Bool) {
        guard let document, let panel, let kind = ChatHeaderLoomPanels.documentKind(panel) else { return }
        let frame = NSRect(x: 0, y: 0, width: size.width, height: size.height)
        document.batch {
            document.frame = NSRect(origin: document.frame.origin, size: size)
            var bar = ChatHeaderDocumentBar()
            bar.height = size.height
            document.update(bar: bar, presentation: theme, transition: .immediate)
            panel.frame = NSRect(origin: .zero, size: size)
            panel.updateLayout(size: size, transition: .immediate)
            let slot = ChatHeaderDocumentSlot(key: panel.documentKey, kind: kind, height: size.height)
            let stack = ChatHeaderDocumentStack([slot], frame: frame, animated: animated)
            let inline = ChatHeaderDocumentLayout.inline(nil, frame: nil, motion: .none, animated: animated)
            document.update(stack: stack, inline: inline, inlineFrame: nil)
        }
    }

    public var applied: Bool {
        if let document, document.screen.view.hasPendingUpdate {
            return false
        }
        var pending = false
        ChatHeaderLoomBench.visit(view) { view in
            if let loom = view as? LoomView, loom.hasPendingUpdate { pending = true }
        }
        return !pending
    }

    public func update() {
        step += 1
        guard let content else { return }
        switch part {
        case "bar-status":
            bar?.connectionStatus = step % 2 == 1 ? .connecting(proxyAddress: nil, proxyHasConnectionIssues: false) : .online(proxyAddress: nil)
        case "bar-done":
            bar?.setMenuMode(step % 2 == 1 ? .done : .menu)
        case "navigate":
            scroller?.updateCount(step % 2 == 1 ? 8 : 7)
        case "groupcall", "pinned":
            state = ChatHeaderLoomBench.state(part, interaction: interaction, width: width, step: step)
            if let panel {
                panel.update(with: state, animated: true)
                layoutDocument(panelSize, animated: true)
            } else {
                (content as? ChatHeaderProtocol)?.update(with: state, animated: true)
            }
        default:
            let size = NSMakeSize(step % 2 == 1 ? width - 40 : width, panelSize.height)
            if panel != nil {
                layoutDocument(size, animated: false)
            } else {
                content.setFrameSize(size)
                (content as? ChatHeaderProtocol)?.updateLayout(size: size, transition: .immediate)
            }
        }
        view.layoutSubtreeIfNeeded()
    }

    public func probes() -> [(String, () -> Bool)] {
        final class Weak {
            weak var value: AnyObject?
            init(_ value: AnyObject) { self.value = value }
        }
        var refs: [(String, Weak)] = [("ChatInteraction", Weak(interaction))]
        if let stack { refs.append(("ChatHeaderController", Weak(stack))) }
        if let panel {
            refs.append((String(describing: type(of: panel)), Weak(panel)))
        }
        if let document {
            refs.append(("screen of \(type(of: document))", Weak(document.screen)))
        }
        ChatHeaderLoomBench.visit(view) { view in
            guard view !== self.view else { return }
            refs.append((String(describing: type(of: view)), Weak(view)))
            if let panel = view as? ChatHeaderLoomPanelView, let screen = panel.loomScreen {
                refs.append(("screen of \(type(of: panel))", Weak(screen)))
            }
        }
        return refs.map { name, ref in (name, { ref.value != nil }) }
    }

    public static func flows(context: any AccountContextProtocol, environment: LoomUIEnvironment, width: CGFloat) -> [(name: String, pass: Bool)] {
        weak var probeRef: ChatHeaderFlowProbeView?
        weak var screenRef: LoomEmbeddedScreen?
        weak var viewRef: LoomView?
        var results: [(name: String, pass: Bool)] = autoreleasepool {
            let interaction = ChatInteraction(chatLocation: .peer(context.peerId), context: context)
            let state = Self.state("translate", interaction: interaction, width: width)
            let frame = NSRect(x: 0, y: 0, width: width, height: 36)
            guard let probe = ChatHeaderFlowProbeView(interaction, environment: environment, state: state, frame: frame),
                  let screen = probe.loomScreen else { return [("open", false)] }
            let view = screen.view
            probeRef = probe
            screenRef = screen
            viewRef = view

            let window = NSWindow(contentRect: NSRect(x: -14000, y: 0, width: width + 40, height: 140), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let content = NSView(frame: window.contentLayoutRect)
            let glass = NSView(frame: frame)
            window.contentView = content
            content.addSubview(glass)
            content.addSubview(probe)
            window.orderFrontRegardless()
            defer {
                probe.removeFromSuperview()
                window.contentView = nil
                window.orderOut(nil)
                window.close()
            }
            content.layoutSubtreeIfNeeded()
            CATransaction.flush()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))

            func center(of id: String) -> NSPoint? {
                guard let element = view.element(id: id) else { return nil }
                let rect = view.rect(of: element)
                return view.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
            }

            func hit(at point: NSPoint) -> NSView? {
                content.hitTest(content.superview?.convert(point, from: nil) ?? point)
            }

            func event(_ type: NSEvent.EventType, at point: NSPoint) -> NSEvent? {
                NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            }

            guard let translate = center(of: "translate"), let options = center(of: "options"),
                  let translateDown = event(.leftMouseDown, at: translate), let translateUp = event(.leftMouseUp, at: translate),
                  let optionsDown = event(.leftMouseDown, at: options), let optionsUp = event(.leftMouseUp, at: options),
                  let menuDown = event(.rightMouseDown, at: options) else { return [("pointer-setup", false)] }

            let directHit = hit(at: translate)
            probe.interactiveGlassTransformView = content
            probe.interactiveGlassView = glass
            probe.additionalGlassEffectView = glass
            let translateHit = hit(at: translate)
            let glassRouting = translateHit === probe && (directHit === view || directHit?.isDescendant(of: view) == true)

            translateHit?.mouseDown(with: translateDown)
            translateHit?.mouseUp(with: translateUp)
            let tap = probe.taps.map(\.id) == ["translate"]

            let optionsHit = hit(at: options)
            optionsHit?.mouseDown(with: optionsDown)
            let childDown = probe.childPresses.count == 1 && probe.childPresses.last?.id == "options" && probe.childPresses.last?.pressed == true
            optionsHit?.mouseUp(with: optionsUp)
            let childUp = probe.childPresses.count == 2 && probe.childPresses.last?.id == "options" && probe.childPresses.last?.pressed == false
            let childPress = optionsHit === probe && childDown && childUp && probe.taps.map(\.id) == ["translate", "menu"]

            let menuHit = hit(at: options)
            let tapsBeforeMenu = probe.taps.count
            menuHit?.rightMouseDown(with: menuDown)
            let menuEvent = menuHit === probe && probe.taps.count == tapsBeforeMenu + 1 && probe.taps.last?.id == "menu" && probe.taps.last?.event === menuDown

            let longPress: Bool
            do {
                let originalDelay = LoomView.longPressDelay
                LoomView.longPressDelay = 0.01
                defer { LoomView.longPressDelay = originalDelay }
                let longPressHit = hit(at: options)
                let tapsBeforeLongPress = probe.taps.count
                longPressHit?.mouseDown(with: optionsDown)
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
                let openedMenu = probe.taps.count == tapsBeforeLongPress + 1 && probe.taps.last?.id == "menu"
                longPressHit?.mouseUp(with: optionsUp)
                longPress = longPressHit === probe && openedMenu && probe.taps.count == tapsBeforeLongPress + 1
            }

            let size = NSSize(width: width - 40, height: frame.height + 8)
            let expectedPanel = ChatTranslateLoomView.record(state, height: size.height)
            let expectedFlushes = view.runtime.stats.flushes + 1
            probe.setFrameSize(size)
            probe.updateLayout(size: size, transition: .immediate)
            let resizedImmediately = view.runtime.stats.flushes == expectedFlushes && view.frame.size == size && !view.hasPendingUpdate
                && view.runtime.value(of: "width") == .int(Int(size.width)) && view.runtime.value(of: "panel") == expectedPanel
            probe.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
            let resize = resizedImmediately && view.runtime.stats.flushes == expectedFlushes && !view.hasPendingUpdate

            let originalTheme = theme
            let switches = view.themeStats.switches
            let wasDark = view.theme.isDark
            let palette = wasDark ? dayClassicPalette : nightAccentPalette
            telegramUpdateTheme(generateTheme(palette: palette, cloudTheme: nil, bubbled: originalTheme.bubbled, fontSize: originalTheme.fontSize, wallpaper: originalTheme.wallpaper), animated: false)
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
            let themeChanged = view.themeStats.switches > switches && view.theme.isDark != wasDark
            telegramUpdateTheme(originalTheme, animated: false)
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))

            return [("glass-routing", glassRouting), ("tap", tap), ("child-press", childPress), ("menu-event", menuEvent), ("long-press", longPress), ("resize-one-pass", resize), ("theme", themeChanged)]
        }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.6))
        results.append(("freed", probeRef == nil && screenRef == nil && viewRef == nil))
        return results
    }

    private static func visit(_ view: NSView, _ f: (NSView) -> Void) {
        f(view)
        for subview in view.subviews {
            visit(subview, f)
        }
    }

    private static func user(_ id: Int64, _ name: String, bot: Bool = false) -> TelegramUser {
        TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id)), accessHash: nil, firstName: name, lastName: nil, username: bot ? "bot\(id)" : nil, phone: nil, photo: [], botInfo: bot ? BotUserInfo(flags: [], inlinePlaceholder: nil) : nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private static func message(_ id: Int32, peerId: PeerId, text: String, author: Peer? = nil, attributes: [MessageAttribute] = []) -> Message {
        let messageId = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id)
        var peers = SimpleDictionary<PeerId, Peer>()
        if let author { peers[author.id] = author }
        return Message(stableId: UInt32(id), stableVersion: 0, id: messageId, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1782388800, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: author, text: text, attributes: attributes, media: [], peers: peers, associatedMessages: .init(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private static func state(_ part: String, interaction: ChatInteraction, width: CGFloat, step: Int = 0) -> ChatHeaderState {
        switch part {
        case "addcontact":
            return ChatHeaderState(main: .addContact(block: true, autoArchived: false))
        case "report":
            return ChatHeaderState(main: .report(autoArchived: true, status: nil, invitedBot: []))
        case "shareinfo":
            return ChatHeaderState(main: .shareInfo)
        case "setbotphoto":
            return ChatHeaderState(main: .setBotPhoto)
        case "translate":
            var state = ChatHeaderState(main: .none)
            state.translate = .init(canTranslate: true, translate: false, from: nil, to: "en", paywall: false, result: [:])
            return state
        case "requestchat":
            return ChatHeaderState(main: .requestChat(L.chat.inviteRequestAdminGroup("Anna", "Book Club"), L.chat.inviteRequestInfo("Book Club", "1 Jan 2026")))
        case "restarttopic":
            return ChatHeaderState(main: .restartTopic)
        case "removepaid":
            return ChatHeaderState(main: .removePaidMessages(user(7_405_002, "Anna"), StarsAmount(value: 10, nanos: 0)))
        case "pendingrequests":
            let importers = ["Anna", "Boris", "Clara"].enumerated().map { index, name in
                PeerInvitationImportersState.Importer(peer: RenderedPeer(peer: user(Int64(7_405_100 + index), name)), date: 0, joinedViaFolderLink: false)
            }
            return ChatHeaderState(main: .pendingRequests(3, importers))
        case "botmanager":
            let bot = user(7_405_001, "Support Bot", bot: true)
            var state = ChatHeaderState(main: .none)
            state.botManager = ChatBotManagerData(peer: EnginePeer(bot), settings: .init(id: bot.id, manageUrl: nil, isPaused: false, canReply: true))
            return state
        case "promo":
            return ChatHeaderState(main: .promo(.proxy))
        case "groupcall":
            let participants = ["Anna", "Boris", "Clara"].enumerated().map { index, name in
                let peer = user(Int64(7_405_200 + index), name)
                return GroupCallParticipantsContext.Participant(id: .peer(peer.id), peer: EnginePeer(peer), ssrc: UInt32(1000 + index), videoDescription: nil, presentationDescription: nil, joinTimestamp: 10, raiseHandRating: nil, hasRaiseHand: false, activityTimestamp: nil, activityRank: nil, muteState: nil, volume: nil, about: nil, joinedVideo: false, paidStarsTotal: nil)
            }
            let data = GroupCallPanelData(peerId: nil, isChannel: false, info: nil, topParticipants: participants, participantCount: 1234 + step, activeSpeakers: [], groupCall: nil)
            let call = CachedChannelData.ActiveCall(id: 1, accessHash: 1, title: nil, scheduleTimestamp: nil, subscribedToScheduled: false, isStream: nil)
            var state = ChatHeaderState(main: .none)
            state.voiceChat = ChatActiveGroupCallInfo(activeCall: call, data: data, callJoinPeerId: nil, joinHash: nil, isLive: false)
            return state
        case "pinned":
            let peerId = interaction.peerId
            let index = step % 3
            let text = ["The reading club meets on Thursday at seven", "Bring the second volume", "Tea and biscuits are on the house"][index]
            let message = message(Int32(7 + index), peerId: peerId, text: text)
            let pinned = ChatPinnedMessage(messageId: message.id, message: message, isLatest: index == 0, index: index, totalCount: 3)
            return ChatHeaderState(main: .pinned(pinned, nil, doNotChangeTable: false))
        case "botad":
            let author = user(777_000_123, "Reading Club Bot")
            let ad = AdMessageAttribute(opaqueId: Data([1, 2, 3]), messageType: .sponsored, url: "https://t.me/telegram", buttonText: "Open", sponsorInfo: nil, additionalInfo: nil, canReport: true, hasContentMedia: false, minDisplayDuration: nil, maxDisplayDuration: nil)
            let botAd = ChatHeaderState.BotAdMessage(message: message(1, peerId: author.id, text: "Every book you own, sorted and searchable.", author: author, attributes: [ad]), chatInteraction: interaction)
            botAd.measure(width)
            return ChatHeaderState(main: .none, botAd: botAd)
        default:
            return ChatHeaderState(main: .none)
        }
    }

    private static func height(_ part: String, state: ChatHeaderState) -> CGFloat {
        switch part {
        case "groupcall":
            return state.secondaryHeight
        case "translate":
            return state.thirdHeight
        case "botmanager", "botad":
            return state.fourthHeight
        default:
            return state.primaryHeight
        }
    }

    private static func loomType(_ part: String) -> ChatHeaderLoomPanelView.Type? {
        switch part {
        case "addcontact": return ChatAddContactLoomView.self
        case "report": return ChatReportLoomView.self
        case "shareinfo": return ChatShareInfoLoomView.self
        case "setbotphoto": return ChatSetBotPhotoLoomView.self
        case "translate": return ChatTranslateLoomView.self
        case "requestchat": return ChatRequestChatLoomView.self
        case "restarttopic": return ChatRestartTopicLoomView.self
        case "removepaid": return ChatRemovePaidLoomView.self
        case "pendingrequests": return ChatPendingRequestsLoomView.self
        case "botmanager": return ChatBotManagerLoomView.self
        case "promo": return ChatPromoLoomView.self
        case "groupcall": return ChatGroupCallLoomView.self
        case "pinned": return ChatPinnedLoomView.self
        case "botad": return ChatBotAdLoomView.self
        default: return nil
        }
    }
}
#endif
