#if DEBUG
import Cocoa
import ColorPalette
import HostedRows
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import TelegramTheme
import LoomCore
import LoomUI
import ChatModeTypes

private final class ChatBubbleLoomLabHost: ViewController {
    let chat: ViewController

    init(_ chat: ViewController) {
        self.chat = chat
        super.init()
        bar = NavigationBarStyle(height: 0)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        chat.navigationController = navigationController
        chat.view.frame = view.bounds
        chat.view.autoresizingMask = [.width, .height]
        view.addSubview(chat.view)
        readyOnce()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        chat.navigationController = navigationController
        chat.viewWillAppear(animated)
    }
}

@objc(LoomLabScene_chat_bubbles) public final class ChatBubbleLoomLab: NSObject {
    static let variants = "text,text-group,text-scrolled,text-arrive,text-read,text-edit,text-color,text-drawn,text-drawn-filter,text-scrolled-drawn,text-arrive-drawn,text-read-drawn,text-edit-drawn,text-color-drawn,text-drawn-solid,text-drawn-mut,text-floor,text-group-floor,text-scrolled-floor,text-arrive-floor,text-read-floor,text-edit-floor,text-drawn-c1,text-scrolled-drawn-c1,text-group-drawn,text-group-scrolled-drawn,text-group-arrive-drawn,entities,entities-drawn,entities-group,entities-group-drawn,entities-floor,reply,reply-drawn,reply-group,reply-group-drawn,reply-scrolled-drawn,reply-floor,forward,forward-drawn,forward-group,forward-group-drawn,forward-floor,reactions,reactions-drawn,reactions-group-drawn,reactions-floor,status,status-drawn,status-group,status-group-drawn,status-floor,richtext,richtext-drawn,richtext-group,richtext-group-drawn,richtext-floor,richtext-color-drawn,service,service-drawn,service-scrolled-drawn,service-wallet-scrolled-drawn,service-wallet-scrolled-list-drawn,service-arrive-drawn,service-color-drawn,service-nowall-drawn,service-floor,file,file-drawn,file-group-drawn,music,music-drawn,voice,voice-drawn,voice-group-drawn,voice-scrolled-drawn,round,round-drawn,round-group-drawn,stickers,stickers-drawn,stickers-group,stickers-group-drawn,stickers-floor,dice,dice-drawn,dice-floor,bigemoji,bigemoji-drawn,bigemoji-group-drawn,bigemoji-floor,markup,markup-drawn,markup-group-drawn,webpage,webpage-drawn,webpage-group-drawn,contact,contact-drawn,poll,poll-drawn,poll-group-drawn,todo,todo-drawn,invoice,invoice-drawn,giveaway,giveaway-drawn,richdoc,richdoc-drawn,cards,cards-drawn,cards-scrolled-drawn,cards-arrive-drawn,cards-color-drawn,cards-nowall-drawn,cards-floor,photo,photo-drawn,photo-floor,video,video-drawn,video-floor,gif,gif-drawn,gif-floor,album,album-drawn,album-floor,paid,paid-drawn,paid-floor,map,map-drawn,map-floor,captions,captions-drawn,captions-floor,sending,sending-drawn,sending-floor,psa,psa-drawn,psa-floor,via,via-drawn,via-floor,factcheck,factcheck-drawn,factcheck-floor,authorstatus,authorstatus-drawn,authorstatus-floor,secret,secret-drawn,secret-floor,share,share-drawn,share-floor,comments,comments-drawn,comments-floor,topics,topics-drawn,topics-floor,empty,empty-drawn,empty-floor,sideaction,sideaction-drawn,sideaction-floor,activity,activity-drawn,activity-floor,photo-group-drawn,photo-scrolled-drawn,photo-nowall-drawn,video-group-drawn,album-group-drawn,album-scrolled-drawn,paid-group-drawn,map-group-drawn,captions-group-drawn,psa-group-drawn,via-group,via-group-drawn,factcheck-expanded,factcheck-expanded-drawn,factcheck-expanded-floor,sending-group-drawn,list,list-drawn,list-floor,list-group,list-group-drawn,list-scrolled-drawn,photo-list-drawn,reply-list-drawn,factcheck-list-drawn"

    @objc public var context: AnyObject? {
        didSet { seed([Self.peerId, Self.groupId]) }
    }
    @objc public var variant: String = "text"
    @objc public let width: Double = 600
    @objc public let height: Double = 800
    @objc public let navigation: Double = 1
    @objc public let rootNavigation: Double = 1
    @objc public var settle: Double {
        let media = ChatLoomDrawnVisualCorpus.visual.contains(corpus) || ChatLoomDrawnChromeLab.kind(tokens) != nil
        return (tokens.contains("drawn") ? 3.0 : 2.5) + (media ? 0.5 : 0)
    }
    private var didApplyTheme = false
    private var seededFamilies = false
    private var validateWalletCards: (() -> Bool)?

    @objc public func validateCapture() -> NSNumber {
        NSNumber(value: validateWalletCards?() ?? true)
    }

    static let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_200))
    private static let filterPeerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_205))
    static let filterMessageId: Int32 = 47
    static let filterText = "Plain 🌈 text"
    static let groupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(7_770_201))
    static let memberIds = (0 ..< 3).map { PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_202 + Int64($0))) }
    static let count: Int32 = 48

    private var tokens: Set<String> { Set(variant.split(separator: "-").map(String.init)) }
    private var isGroup: Bool { tokens.contains("group") }
    private var isFloor: Bool { tokens.contains("floor") }
    private var isFilterProbe: Bool { variant == "text-drawn-filter" }
    private var corpus: ChatBubbleCorpus.Family { ChatBubbleCorpus.Family.from(tokens: tokens) }
    private var chatPeerId: PeerId {
        if isFilterProbe { return Self.filterPeerId }
        if tokens.contains("service") { return ChatLoomDrawnServiceLab.groupId }
        if tokens.contains("cards") { return ChatLoomDrawnServiceCardsLab.peerId }
        if let kind = ChatLoomDrawnChromeLab.kind(tokens) { return ChatLoomDrawnChromeLab.peerId(kind) }
        if let lab = ChatLoomDrawnAssistantLab.lab(tokens) { return ChatLoomDrawnAssistantLab.peerId(lab) }
        return Self.chat(corpus, group: isGroup)
    }

    private static let familyIndex: [ChatBubbleCorpus.Family: Int64] = Dictionary(uniqueKeysWithValues: ChatBubbleCorpus.Family.allCases.enumerated().map { ($1, Int64($0)) })

    private static let extendedIndex: [ChatBubbleCorpus.Family: Int64] = Dictionary(uniqueKeysWithValues: ChatBubbleCorpus.Family.allCases.drop(while: { $0 != .photo }).enumerated().map { ($1, Int64($0)) })

    static func chat(_ family: ChatBubbleCorpus.Family, group: Bool) -> PeerId {
        if family == .text { return group ? groupId : peerId }
        if let extended = extendedIndex[family] {
            if group || family == .authorstatus {
                return PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(7_770_850 + extended))
            }
            return PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_800 + extended))
        }
        let index = familyIndex[family] ?? 0
        if group {
            return PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(7_770_230 + index))
        }
        return PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_210 + index))
    }

    static func family(of chat: PeerId) -> ChatBubbleCorpus.Family {
        ChatBubbleCorpus.Family.allCases.first { chat == Self.chat($0, group: false) || chat == Self.chat($0, group: true) } ?? .text
    }

    private var wallpaperKind: String {
        if tokens.contains("color") { return "color" }
        if tokens.contains("nowall") { return "none" }
        return "gradient"
    }

    private func seed(_ chats: [PeerId]) {
        guard let context = context as? any AccountContextProtocol else { return }
        let selfId = context.peerId
        let semaphore = DispatchSemaphore(value: 0)
        _ = context.account.postbox.transaction { transaction -> Void in
            for chat in chats { Self.populate(transaction, chat: chat, selfId: selfId) }
        }.start(completed: {
            semaphore.signal()
        })
        _ = semaphore.wait(timeout: .now() + 5)
    }

    private static func author(_ i: Int32, chat: PeerId, selfId: PeerId) -> PeerId {
        let family = Self.family(of: chat)
        if ChatBubbleCorpus.outgoing(i, family: family) { return selfId }
        if chat.namespace == Namespaces.Peer.CloudUser { return chat }
        if family == .authorstatus { return ChatLoomDrawnVisualCorpus.statusAuthor(i).id }
        return memberIds[ChatBubbleCorpus.groupAuthor(i, family: family) % memberIds.count]
    }

    private static func store(_ i: Int32, chat: PeerId, selfId: PeerId, text: String) -> StoreMessage {
        let family = Self.family(of: chat)
        let forwardInfo = ChatBubbleCorpus.isForwarded(i, family: family)
            ? StoreMessageForwardInfo(authorId: nil, sourceId: nil, sourceMessageId: nil, date: ChatBubbleCorpus.timestamp(i) - 86_400, authorSignature: ChatBubbleCorpus.forwardSignature, psaType: ChatLoomDrawnVisualCorpus.psaType(i, family: family), flags: [])
            : nil
        let tags: MessageTags = ChatBubbleCorpus.isPinned(i, family: family) ? [.pinned] : []
        let flags = ChatLoomDrawnVisualCorpus.storeFlags(i, family: family, outgoing: ChatBubbleCorpus.outgoing(i, family: family))
        return StoreMessage(id: MessageId(peerId: chat, namespace: Namespaces.Message.Cloud, id: i), customStableId: nil, globallyUniqueId: nil, groupingKey: ChatLoomDrawnVisualCorpus.groupingKey(i, family: family), threadId: nil, timestamp: ChatBubbleCorpus.timestamp(i), flags: flags, tags: tags, globalTags: [], localTags: [], forwardInfo: forwardInfo, authorId: author(i, chat: chat, selfId: selfId), text: text, attributes: ChatBubbleCorpus.attributes(i, text: text, family: family, chat: chat), media: ChatBubbleCorpus.audioMedia(i, family: family) + ChatBubbleCorpus.media(i, family: family) + ChatLoomDrawnRichCorpus.media(i, family: family, chat: chat) + ChatLoomDrawnVisualCorpus.media(i, family: family))
    }

    private static func text(_ i: Int32, chat: PeerId) -> String {
        ChatBubbleCorpus.text(i, family: family(of: chat))
    }

    private static func populate(_ transaction: Transaction, chat: PeerId, selfId: PeerId) {
        if transaction.getPeer(chat) != nil, transaction.getTopPeerMessageId(peerId: chat, namespace: Namespaces.Message.Cloud) != nil {
            return
        }
        if chat.namespace == Namespaces.Peer.CloudUser {
            transaction.updatePeersInternal([ChatBubbleLoomBench.user(chat.id._internalGetInt64Value(), "Bubble", "Lab")], update: { _, updated in updated })
        } else {
            let names = ["Alice", "Bob", "Carol"]
            let members: [Peer] = zip(memberIds, names).map { ChatBubbleLoomBench.user($0.id._internalGetInt64Value(), $1, "Bubble") }
            transaction.updatePeersInternal(members + [ChatBubbleLoomBench.group(chat.id._internalGetInt64Value(), title: "Bubble Group")], update: { _, updated in updated })
        }
        transaction.updatePeersInternal(ChatLoomDrawnRichCorpus.peers + ChatLoomDrawnVisualCorpus.peers, update: { _, updated in updated })
        transaction.updatePeerChatListInclusion(chat, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
        let messages = (1 ... count).map { id in
            let text = chat == filterPeerId && id == filterMessageId ? filterText : Self.text(id, chat: chat)
            return store(id, chat: chat, selfId: selfId, text: text)
        }
        _ = transaction.addMessages(messages, location: .UpperHistoryBlock)
        transaction.resetIncomingReadStates([chat: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: count, maxOutgoingReadId: count - ChatBubbleCorpus.unreadTail, maxKnownId: count, count: 0, markedUnread: false)]])
        transaction.removeHole(peerId: chat, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max)
    }

    private func make<Context: AccountContextProtocol>(_ context: Context, loom: Bool) -> ViewController {
        if tokens.contains("service") { ChatLoomDrawnServiceLab.seed(context) }
        if tokens.contains("cards") { ChatLoomDrawnServiceCardsLab.seed(context) }
        if let kind = ChatLoomDrawnChromeLab.kind(tokens) { ChatLoomDrawnChromeLab.seed(kind, context: context) }
        if ChatLoomDrawnVisualCorpus.visual.contains(corpus) {
            ChatLoomDrawnVisualCorpus.store(corpus, count: Self.count, mediaBox: context.account.postbox.mediaBox)
        }
        if !seededFamilies, corpus != .text {
            seed([chatPeerId])
            seededFamilies = true
        }
        if !didApplyTheme {
            let solid = tokens.contains("solid")
            ChatBubbleCorpus.applyTheme(dark: solid || ProcessInfo.processInfo.environment["TG_LOOM_LAB_DARK"] != nil,
                                       wallpaper: wallpaperKind, solidOutgoing: solid, bubbled: !tokens.contains("list"))
            if isFilterProbe {
                seed([Self.filterPeerId])
                telegramUpdateTheme(theme.withUpdatedColors(monochromePalette), animated: false)
            }
            didApplyTheme = true
        }
        let chat = chatPeerId
        let controller: ChatController<Context>
        if let lab = ChatLoomDrawnAssistantLab.lab(tokens) {
            let contents = ChatLoomDrawnAssistantLab(lab, accountPeerId: context.peerId)
            contents.seed(context)
            controller = ChatController(context: context, chatLocation: .peer(chat), mode: .customChatContents(contents: contents))
        } else {
            controller = ChatController(context: context, chatLocation: .peer(chat))
        }
        if loom && tokens.contains("service") && tokens.contains("wallet"), #available(macOS 10.15, *) {
            validateWalletCards = { [weak controller] in
                guard let controller else { return false }
                let cards = ChatLoomDrawnService.walletTransferEntries(in: controller.genericView.history.view, visibleOnly: true)
                return cards.contains { $0.item.message?.id.id == 21 && $0.view.isIncomingTransfer }
                    && cards.contains { $0.item.message?.id.id == 22 && !$0.view.isIncomingTransfer }
            }
        }
        let requestedShape = tokens.contains("drawn") ? ProcessInfo.processInfo.environment["TG_LOOM_LAB_BUBBLE_SHAPE"] : nil
        let bubbleShape = requestedShape.flatMap(ChatLoomBubbleShape.init(rawValue:)) ?? .direct
        if loom && !isFloor && tokens.contains("drawn") {
            var rows = ChatLoomDrawnRows.Options(measures: true, capturesVerificationGeometry: true)
            if tokens.contains("c1") { rows.families = [] }
            ChatLoomHistoryListHost.drawnLabs.setObject(
                .init(shape: bubbleShape, rows: rows),
                forKey: controller.chatInteraction
            )
            if tokens.contains("mut") {
                ChatLoomHistoryListHost.drawnOffsetForced.add(controller.chatInteraction)
            }
        }
        let selfId = context.peerId
        if tokens.contains("scrolled") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak controller] in
                guard let table = controller?.genericView.history else { return }
                table.setClipOrigin(NSMakePoint(0, table.documentOffset.y + 900), cancel: false)
            }
        }
        if tokens.contains("expanded") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak controller] in
                guard let controller else { return }
                for id in ChatLoomDrawnVisualCorpus.factCheckIds(count: ChatBubbleLoomLab.count) {
                    controller.chatInteraction.revealFactCheck(MessageId(peerId: chat, namespace: Namespaces.Message.Cloud, id: id))
                }
            }
        }
        if tokens.contains("arrive") {
            for k in Int32(1) ... 3 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.3 + Double(k - 1) * 0.12) {
                    _ = context.account.postbox.transaction { transaction -> Void in
                        let i = ChatBubbleLoomLab.count + k
                        guard transaction.getMessage(MessageId(peerId: chat, namespace: Namespaces.Message.Cloud, id: i)) == nil else { return }
                        _ = transaction.addMessages([ChatBubbleLoomLab.store(i, chat: chat, selfId: selfId, text: ChatBubbleLoomLab.text(i, chat: chat))], location: .UpperHistoryBlock)
                    }.start()
                }
            }
        }
        if tokens.contains("read") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) {
                _ = context.account.postbox.transaction { transaction -> Void in
                    transaction.applyOutgoingReadMaxId(MessageId(peerId: chat, namespace: Namespaces.Message.Cloud, id: ChatBubbleLoomLab.count))
                }.start()
            }
        }
        if tokens.contains("edit") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) {
                _ = context.account.postbox.transaction { transaction -> Void in
                    guard let i = (1 ... ChatBubbleLoomLab.count).reversed().first(where: { ChatBubbleCorpus.isOutgoing($0) }) else { return }
                    let id = MessageId(peerId: chat, namespace: Namespaces.Message.Cloud, id: i)
                    transaction.updateMessage(id, update: { current in
                        let text = ChatBubbleCorpus.editedText(i, long: true)
                        guard current.text != text else { return .skip }
                        var attributes = ChatBubbleCorpus.attributes(i, text: text, family: ChatBubbleLoomLab.family(of: chat), chat: chat).filter { !($0 is EditedMessageAttribute) }
                        attributes.append(EditedMessageAttribute(date: ChatBubbleCorpus.timestamp(i) + 30, isHidden: false))
                        return .update(StoreMessage(id: current.id, customStableId: nil, globallyUniqueId: current.globallyUniqueId, groupingKey: current.groupingKey, threadId: current.threadId, timestamp: current.timestamp, flags: StoreMessageFlags(current.flags), tags: current.tags, globalTags: current.globalTags, localTags: current.localTags, forwardInfo: current.forwardInfo.map(StoreMessageForwardInfo.init), authorId: current.author?.id, text: text, attributes: attributes, media: current.media))
                    })
                }.start()
            }
        }
        if tokens.contains("drawn") {
            let variant = self.variant
            let wallpaper = wallpaperKind
            let ids = operationIDs
            let expectsBubbles = !tokens.contains("empty")
            DispatchQueue.main.asyncAfter(deadline: .now() + settle - 0.2) { [weak controller] in
                guard let controller else { return }
                let side = loom ? "loom" : "legacy"
                let info = "variant=\(variant) requestedWallpaper=\(wallpaper) operationIDs=\(ids) requestedShape=\(requestedShape ?? bubbleShape.rawValue)"
                let report = Self.sample(controller, side: side, info: info, expectsBubbles: expectsBubbles)
                print(report, terminator: "")
                if let output = ProcessInfo.processInfo.environment["TG_LOOM_LAB"] {
                    try? report.write(toFile: output + "/bubble-\(side).txt", atomically: true, encoding: .utf8)
                }
            }
        }
        return ChatBubbleLoomLabHost(controller)
    }

    private var operationIDs: [Int32] {
        if tokens.contains("arrive") {
            return Array((Self.count + 1) ... (Self.count + 3))
        }
        if tokens.contains("read") {
            return ((Self.count - ChatBubbleCorpus.unreadTail + 1) ... Self.count).filter(ChatBubbleCorpus.isOutgoing)
        }
        if tokens.contains("edit") {
            return (1 ... Self.count).reversed().first(where: ChatBubbleCorpus.isOutgoing).map { [$0] } ?? []
        }
        return []
    }

    private static func sample<Context: AccountContextProtocol>(_ controller: ChatController<Context>, side: String, info: String, expectsBubbles: Bool = true) -> String {
        let table = controller.genericView.history
        let presentation = controller.genericView.chatTheme ?? theme
        let wallpaper: String
        switch presentation.wallpaper.wallpaper {
        case .color: wallpaper = "color"
        case .gradient: wallpaper = "gradient"
        case .none: wallpaper = "none"
        case .builtin: wallpaper = "builtin"
        case .file: wallpaper = "file"
        case .image: wallpaper = "image"
        case .custom: wallpaper = "custom"
        case .emoticon: wallpaper = "emoticon"
        }
        table.view.window?.displayIfNeeded()
        CATransaction.flush()
        var visibleDrawn = 0
        var visibleInk = 0
        var invalid = 0
        var unrealized = 0
        var rows: [String] = []
        var geometry: [String: (id: Int32, report: String)] = [:]
        let windowLayer = table.view.window?.contentView?.layer
        func sampleGeometry(_ id: Int32, incoming: Bool, drawn: Bool, _ report: @autoclosure () -> String) {
            let key = "\(incoming ? "incoming" : "outgoing") \(drawn ? "drawn fixture" : "hosted fixture")"
            if geometry[key].map({ $0.id >= id }) == true { return }
            geometry[key] = (id, report())
        }
        var registryReport = "registry=0 cost=0"
        let hosted: [HostedRowView]
        if let list = controller.genericView.loomHistoryList?.list,
           let drawn = list.drawnRows, let loom = list.loomView, let scroll = list.scrollElement,
           let windowLayer, let loomLayer = loom.layer {
            let probe = ChatBubbleRegistryProbe(drawn.registry)
            let registered = drawn.registered
            unrealized = table.count - drawn.realizedCount
            let ids = registered.values.flatMap { $0.registrations.map(\.id) }
            registryReport = "\(drawn.report) weakRegistryAlive=\(probe.isAlive) exactIDs=\(probe.liveIDs(ids).count == drawn.registry.count && drawn.registry.count == ids.count)"
            let rowViewport = loom.rect(of: scroll)
            let viewport = loomLayer.convert(rowViewport, to: windowLayer).intersection(windowLayer.bounds)
            rows.append("windowLayer=\(windowLayer.bounds) flipped=\(windowLayer.isGeometryFlipped) viewport=\(viewport) scale=\(windowLayer.contentsScale)")
            scroll.forEachDescendant { element in
                guard element.style.id.hasPrefix("m"), let key = Int(element.style.id.dropFirst()),
                      loom.rect(of: element).intersects(rowViewport),
                      let entry = registered[key], let item = (list.item(for: key) as? ChatHistoryMessageRow),
                      let id = item.message?.id.id, case let .record(bubbleRecord) = entry.value else { return }
                func paints(host: String?) -> Bool {
                    var painted = false
                    element.forEachDescendant { part in
                        guard !painted, let layer = part.renderObject as? CALayer else { return }
                        if let host {
                            guard case let .list(values) = part.style.spans, values.count == 1,
                                  case let .record(span) = values.first, span["host"]?.asString == host else { return }
                        }
                        guard let bounds = ChatBubbleLayerProbe.inkBounds(layer),
                              ChatBubbleLayerProbe.visibleRect(layer, local: bounds, in: windowLayer, viewport: viewport) != nil else { return }
                        painted = true
                    }
                    return painted
                }
                if bubbleRecord["sticker"] == .bool(true) {
                    let painted = paints(host: nil)
                    visibleDrawn += 1
                    if painted { visibleInk += 1 }
                    rows.append("drawn sticker #\(id) families=\(entry.families.list) ink=\(painted) regions=\(entry.regions.map { "\($0.region.rawValue)=\($0.frame)" }.joined(separator: ","))")
                    return
                }
                guard let source = entry.verificationSnapshot?.bubble else {
                    let unverifiedFamilies: ChatLoomBubbleFamilies = [.visual, .cards, .service, .files, .music, .voice, .roundVideo, .stickers, .dice, .bigEmoji]
                    guard !entry.families.intersection(unverifiedFamilies).isEmpty else {
                        invalid += 1
                        rows.append("drawn #\(id) missing verification geometry")
                        return
                    }
                    let painted = entry.registrations.first.map { paints(host: $0.id) } ?? paints(host: nil)
                    visibleDrawn += 1
                    if painted { visibleInk += 1 }
                    rows.append("drawn #\(id) unverified families=\(entry.families.list) ink=\(painted) regions=\(entry.regions.map { "\($0.region.rawValue)=\($0.frame)" }.joined(separator: ","))")
                    return
                }
                var owner: CALayer?
                var fill: CALayer?
                var nestedMask: CALayer?
                var icons = Set<String>()
                var spans: [String: Int] = [:]
                var ink: [String: CGRect] = [:]
                element.forEachDescendant { part in
                    guard let layer = part.renderObject as? CALayer else { return }
                    if part.style.mask == .string("content") {
                        owner = layer
                    } else if case let .record(mask) = part.style.mask,
                              let name = mask["image"]?.asString, name == bubbleRecord["mask"]?.asString {
                        owner = layer
                    }
                    if part.kind == .image {
                        if part.style.image == bubbleRecord["fill"]?.asString { fill = layer }
                        if part.style.image == bubbleRecord["mask"]?.asString { nestedMask = layer }
                        for name in ["state", "read"] {
                            if let imageName = bubbleRecord[name]?.asString, part.style.image == imageName,
                               let image = drawn.images.image(imageName), (layer.contents as AnyObject?) === image,
                               ChatBubbleLayerProbe.visibleRect(layer, local: layer.bounds, in: windowLayer, viewport: viewport) != nil {
                                icons.insert(name)
                            }
                        }
                    }
                    guard case let .list(values) = part.style.spans, values.count == 1,
                          case let .record(span) = values.first, let host = span["host"]?.asString,
                          let gen = span["gen"]?.asInt else { return }
                    spans[host] = gen
                    if let bounds = ChatBubbleLayerProbe.inkBounds(layer),
                       let rect = ChatBubbleLayerProbe.visibleRect(layer, local: bounds, in: windowLayer, viewport: viewport) {
                        ink[host] = rect
                    }
                }
                let maskHost = owner?.mask
                let imageMask = drawn.shape == .direct ? maskHost : nestedMask
                let bubble = owner.flatMap { ChatBubbleLayerProbe.visibleRect($0, local: $0.bounds, in: windowLayer, viewport: viewport) }
                let fillVisible = fill.flatMap { ChatBubbleLayerProbe.visibleRect($0, local: $0.bounds, in: windowLayer, viewport: viewport) } != nil
                let maskAttached = maskHost.map { host in imageMask.map { $0 === host || ChatBubbleLayerProbe.isAttached($0, to: host) } == true } == true
                let maskMatches = (imageMask?.contents as AnyObject?) === source.mask
                let fillMatches = (fill?.contents as AnyObject?) === source.fill
                let directModel = owner != nil && owner === fill && owner?.isGeometryFlipped == true
                    && imageMask?.contentsScale == source.assetScale && imageMask?.frame == owner?.bounds
                let ownerPresentation = owner?.presentation()
                let maskPresentation = ownerPresentation?.mask
                let directPresentation: Bool
                if let shownOwner = ownerPresentation, let shownMask = maskPresentation {
                    directPresentation = directModel && shownOwner !== owner && shownOwner.model() === fill
                        && shownMask !== imageMask && shownOwner.isGeometryFlipped && shownMask.model() === imageMask
                        && !shownMask.contentsAreFlipped() && shownMask.frame == shownOwner.bounds
                        && shownMask.contentsScale == source.assetScale
                        && (shownMask.contents as AnyObject?) === source.mask
                } else {
                    directPresentation = false
                }
                let isList = bubbleRecord["list"] == .bool(true)
                let textValid = spans.count == entry.registrations.count && entry.registrations.allSatisfy {
                    spans[$0.id] == Int(exactly: $0.gen) && $0.isValid(in: drawn.registry, palette: loom.theme.identity)
                }
                let bodyInk = entry.registrations.first.map { ink[$0.id] != nil } == true
                let bubbleValid: Bool = owner.map { ChatBubbleLayerProbe.isAttached($0, to: windowLayer) } == true
                    && fill.map { ChatBubbleLayerProbe.isAttached($0, to: windowLayer) } == true && fillMatches && maskAttached && maskMatches
                    && (drawn.shape != .direct || directModel)
                    && imageMask?.contentsGravity == .resize
                let valid = textValid && (isList ? owner == nil && fill == nil : bubbleValid)
                if !valid { invalid += 1 }
                if valid && (isList ? bodyInk : bubble != nil && fillVisible) { visibleDrawn += 1 }
                if bodyInk { visibleInk += 1 }
                let parts = entry.registrations.map { "\($0.id)@\($0.gen)=\(ink[$0.id].map { String(describing: $0) } ?? "clipped")" }
                rows.append("drawn #\(id) incoming=\(item.isIncoming) list=\(isList) bubble=\(String(describing: bubble)) expectedInRow=\(source.frame) shape=\(drawn.shape.rawValue) bodyOffset=\(drawn.textOffset) read=\(source.read != nil) valid=\(valid) fill=\(fillVisible && fillMatches) mask=\(maskAttached && maskMatches) directPresentation=\(directPresentation) stateVisible=\(icons.contains("state")) readVisible=\(icons.contains("read")) \(parts.joined(separator: " "))")
                let authoredGeometry = "authoredScale=\(source.assetScale) slice=\(source.slice)"
                if isList {
                    if !valid { rows.append("  #\(id) list text spans=\(spans.count)/\(entry.registrations.count) backdrop=\(owner != nil || fill != nil)") }
                } else if valid {
                    sampleGeometry(id, incoming: item.isIncoming, drawn: true,
                                   "\(authoredGeometry) \(layerReport(owner: owner, maskHost: maskHost, imageMask: imageMask, fill: fill, root: windowLayer))")
                } else {
                    rows.append("  #\(id) \(authoredGeometry) \(layerReport(owner: owner, maskHost: maskHost, imageMask: imageMask, fill: fill, root: windowLayer))")
                }
            }
            hosted = list.visibleRowViews
        } else {
            let visible = table.visibleRows()
            hosted = visible.location == NSNotFound ? [] : (visible.location ..< NSMaxRange(visible)).compactMap { table.viewNecessary(at: $0) }
        }

        if side == "loom", expectsBubbles, visibleDrawn == 0 || visibleInk == 0 { invalid += 1 }
        let visibleHosted = hosted.filter { !$0.isHiddenOrHasHiddenAncestor && !$0.visibleRect.isEmpty && $0.window != nil }
        for row in visibleHosted {
            rows.append("hosted \(type(of: row)) visible=\(row.convert(row.visibleRect, to: nil))")
        }
        let geometryRows = geometry.keys.sorted().compactMap { key in geometry[key].map { "layers \(key) #\($0.id) \($0.report)" } }
        return (["chat.bubbles side=\(side) \(info) wallpaper=\(wallpaper) palette=\(presentation.colors.name) drawn=\(visibleDrawn) ink=\(visibleInk) hosted=\(visibleHosted.count) unrealized=\(unrealized) invalid=\(invalid) \(registryReport)"] + rows + geometryRows).joined(separator: "\n") + "\n"
    }

    static func layerReport(owner: CALayer?, maskHost: CALayer?, imageMask: CALayer?, fill: CALayer?, root: CALayer) -> String {
        func describe(_ layer: CALayer?) -> String {
            guard let layer else { return "missing" }
            let size: String
            if let contents = layer.contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID {
                let image = contents as! CGImage
                size = "\(image.width)x\(image.height)"
            } else {
                size = "none"
            }
            return "{frame=\(layer.frame) bounds=\(layer.bounds) anchor=\(layer.anchorPoint) scale=\(layer.contentsScale) image=\(size) center=\(layer.contentsCenter) gravity=\(layer.contentsGravity.rawValue) flipped=\(layer.isGeometryFlipped) contentsFlipped=\(layer.contentsAreFlipped()) clip=\(layer.masksToBounds) aa=\(layer.allowsEdgeAntialiasing)/\(layer.edgeAntialiasingMask.rawValue) filters=\(layer.minificationFilter.rawValue)/\(layer.magnificationFilter.rawValue)}"
        }
        let ownerFrame = owner.flatMap { ChatBubbleLayerProbe.isAttached($0, to: root) ? $0.convert($0.bounds, to: root) : nil }
        let maskFrame: CGRect?
        if let owner, ownerFrame != nil, let host = maskHost, let mask = imageMask,
           mask === host || ChatBubbleLayerProbe.isAttached(mask, to: host) {
            let local = mask === host ? host.frame : mask.convert(mask.bounds, to: host)
                .offsetBy(dx: host.frame.minX - host.bounds.minX, dy: host.frame.minY - host.bounds.minY)
            maskFrame = owner.convert(local, to: root)
        } else {
            maskFrame = nil
        }
        let fillFrame = fill.flatMap { ChatBubbleLayerProbe.isAttached($0, to: root) ? $0.convert($0.bounds, to: root) : nil }
        return "bubbleWindow=\(String(describing: ownerFrame)) maskWindow=\(String(describing: maskFrame)) fillWindow=\(String(describing: fillFrame)) owner=\(describe(owner)) maskHost=\(describe(maskHost)) mask=\(describe(imageMask)) fill=\(describe(fill))"
    }


    @objc public func legacy() -> NSObject {
        guard let context = context as? any AccountContextProtocol else { return NSObject() }
        return make(context, loom: false)
    }

    @objc public func loom(_ environment: AnyObject) -> NSObject? {
        guard let context = context as? any AccountContextProtocol else { return nil }
        return make(context, loom: true)
    }
}
#endif
