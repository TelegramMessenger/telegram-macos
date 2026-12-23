import ChatCore
import ChatDrawnRows
import FoundationUtils
import HostedRows
import InputDataUI
import LoomCore
import LoomUI
import PlatformServices
import Postbox
import TelegramTheme
import TelegramUtils

final class ChatHistoryPhotos: ChatHistoryPins {
    private final class Live {
        weak var control: ChatLoomInlineAvatarControl?
    }

    private var inset: CGFloat = 0
    private var facts: [Int: (item: ObjectIdentifier, empty: Bool, value: Value)] = [:]
    private var names: [PeerId: (look: [AnyHashable], name: String)] = [:]
    private var live: [String: Live] = [:]
    private var press: PlatformInputEvent?

    var isEnabled = false {
        didSet { if oldValue != isEnabled { update() } }
    }

    func setInset(_ inset: CGFloat, animated: Bool) {
        guard self.inset != inset else { return }
        self.inset = inset
        guard !isHeld else { return update() }
        hold()
        update()
        release(animated ? .chatHistory : nil)
    }

    func metricsChanged() {
        facts = [:]
        update()
    }

    override func update() {
        guard let list else { return }
        let items = isEnabled ? list.lastList : []
        guard let first = items.lazy.compactMap({ $0 as? any ChatFloatingAvatarRow }).first, let screen = screen ?? open(first, over: list) else {
            return screen == nil ? () : show(.null, [])
        }
        let metrics = ChatHistoryMetrics.current, size = list.view.bounds.size
        screen.presentationOverride = first.presentation
        show(.record([
            "w": .double(size.width), "h": .double(size.height), "size": .double(metrics.avatarSize), "shift": .double(metrics.avatarShift),
            "inset": .double(inset), "lift": .double(ChatHistoryMetrics.bubbleRowMargins / 2 + metrics.avatarLift), "mirror": .bool(LoomView.interfaceRightToLeft),
            "selecting": .bool(first.chatInteraction.presentation.isSelecting), "lite": .bool(TelegramUtilsHooks.shared.isLite(.animations))
        ]), rows(items, over: list))
    }

    func reveal(released: Bool = false) {
        guard let list, let screen else { return }
        var next: Value = .null
        if list.hasDrawnReveals, let rows = list.historyRows, rows.count == list.lastList.count {
            var tops: [String: Value] = [:], moved: [Value] = []
            let range = rows.newestRange(intersecting: 0 ... rows.viewportHeight)
            for index in range.location ..< range.location + range.length {
                let item = list.lastList[index], top = rows.top(newest: index), bottom = top + rows.height(newest: index)
                tops[String(list.key(for: item))] = .list([.double(top), .double(bottom)])
                if let row = item as? any ChatFloatingAvatarRow, let offset = list.drawnRevealOffset(for: row) { moved.append(.list([.double(top), .double(bottom), .double(offset)])) }
            }
            next = .record(["rows": .record(LoomRecord(tops)), "moved": .list(moved)])
        }
        if changed("reveals", next) { screen.handle("photoReveals", [next, .bool(released)]) }
    }

    func storySlot(for messageId: MessageId?) -> ObjectIdentifier? {
        guard let messageId, let list, let start = list.lastList.firstIndex(where: { ($0 as? ChatHistoryMessageRow)?.messages.contains { $0.id == messageId } == true }) else { return nil }
        for index in stride(from: start, through: 0, by: -1) {
            let key = list.key(for: list.lastList[index])
            if let slot = live.values.first(where: { $0.control?.key == key })?.control?.storyControl { return ObjectIdentifier(slot) }
        }
        return nil
    }

    private func show(_ page: Value, _ rows: [Value]) {
        publish("page", page)
        if changed("rows", .list(rows)) { screen?.handle("photoRows", [.list(rows), .bool(isHeld)]) }
        screen?.view.updateNow()
    }

    private func rows(_ items: [HostedRowItem], over list: ChatLoomHistoryList) -> [Value] {
        let known = facts, images = list.drawnRows.images.chrome
        facts = [:]
        facts.reserveCapacity(items.count)
        return items.reversed().map { item in
            let key = list.key(for: item), empty = item.height <= 0
            let old = known[key].flatMap { $0.item == ObjectIdentifier(item) && $0.empty == empty ? $0.value : nil }
            let value = old ?? row(item, key: key, empty: empty, images: images)
            facts[key] = (ObjectIdentifier(item), empty, value)
            return value
        }
    }

    private func row(_ item: HostedRowItem, key: Int, empty: Bool, images: ChatLoomDrawnChromeAvatars?) -> Value {
        var value: LoomRecord = ["key": .int(key), "empty": .bool(empty)]
        if let row = item as? any ChatFloatingAvatarRow, row.canHasFloatingPhoto, let author = row.lastMessage?.author?.id {
            let peer = row.peer, short: Bool
            if case .Short = row.itemType { short = true } else { short = false }
            value = [
                "key": .int(key), "author": .string(String(author.toInt64())), "short": .bool(short), "bubbled": .bool(row.isBubbled),
                "gap": .double(row.bubbleGapDelta), "inset": .double(row.leftInset), "tip": .string(row.nameHide ?? ""),
                "image": peer.map { .string(image($0, row: row, images: images)) } ?? .null,
                "label": .string(row.nameHide.flatMap { $0.isEmpty ? nil : $0 } ?? peer?.displayTitle ?? ""), "menu": .bool(peer?.id.id._internalGetInt64Value() != 0),
                "stories": .bool(row.entry.additionalData.authorStoryStats != nil), "premium": .bool(peer?.isPremium == true), "video": .bool(peer?.hasVideo == true)
            ]
        }
        return .record(value)
    }

    private func image(_ peer: Peer, row: any ChatFloatingAvatarRow, images: ChatLoomDrawnChromeAvatars?) -> String {
        let look: [AnyHashable] = [peer.smallProfileImage?.resource.id.stringRepresentation ?? "", peerDisplayLetters(peer), row.presentation.contentFilter]
        let base = ChatLoomDrawnChromeAvatars.name(peer, message: row.message)
        let known = names[peer.id].flatMap { $0.look == look ? $0.name : nil }
        let name = known ?? (base.hasPrefix(ChatLoomDrawnChromeAvatars.messagePrefix) ? base + "#\(look.hashValue)" : base)
        images?.register([(peer: peer, message: row.message, name: name, frame: .zero)], account: row.context.account)
        names[peer.id] = (look, name)
        return name
    }

    private func open(_ item: any ChatFloatingAvatarRow, over list: ChatLoomHistoryList) -> LoomEmbeddedScreen? {
        open("chat.history.photos", context: item.context as AnyObject, isDark: item.presentation.colors.isDark, images: list.drawnRows.images.chrome,
             media: { [weak self] element, _ in self?.control(element) })
    }

    private func control(_ element: Element) -> LoomNativeControl? {
        let parts = element.style.image.split(separator: ":")
        guard parts.count == 3, let key = Int(parts[2]), let list, let item = list.item(for: key) as? any ChatFloatingAvatarRow else { return nil }
        live = live.filter { $0.value.control != nil }
        let slot = live[String(parts[1])] ?? Live()
        let control = slot.control ?? ChatLoomInlineAvatarControl(item: item, owner: list.drawnRows, key: key, size: element.frame.size)
        control?.show(key)
        slot.control = control
        live[String(parts[1])] = slot
        return control
    }

    override func perform(_ name: String, _ arguments: [Value]) {
        guard let view = screen?.view, let key = arguments.first?.asInt, let row = list?.item(for: key) as? any ChatFloatingAvatarRow, let peer = row.peer else { return }
        switch name {
        case "openAuthor":
            controlClickHandled()
            row.openInfo()
        case "selectMessage":
            controlClickHandled()
            row.chatInteraction.toggleUnderMouseMessage()
        case "photoPress":
            press = arguments.last?.isTruthy == true ? Platform.current.input.currentEvent : nil
        case "photoHold", "photoMenu":
            guard let event = name == "photoHold" ? press : view.menuEvent, event.hostWindow === view.window, event.clickCount == 1 || name == "photoHold",
                  let menu = ChatAvatarContextMenu.photoContextMenu(row, peer: peer, setOpenProgress: { _ in })() else { return }
            view.showMenu(menu, event: event)
        default:
            break
        }
    }
}
