import AppKit
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramTheme
import FoundationUtils
import InputDataUI
import ShortPeerRow
import ChatListUI
import ChatUI
import LoomCore
import LoomUI
import LoomCompiler
import LoomTelegram

enum ListBenchSets {
    static let all: [ListBenchSet] = [chatList, chatList10k, chatListEmoji, chatListOnline, history, history400, drawnHistory10k, gifts60, gifts500, stickers, members, EmojiPanelScene.set, ProfilePhotosBenchScene.scrollSet]

    static let chatList = chatListSet(5000)
    static let chatList10k = chatListSet(10000)

    private static func chatListSet(_ count: Int) -> ListBenchSet {
        let variant = String(count)
        return ListBenchSet(
            name: "chatlist\(count)",
            summary: "\(count)-row main chat list in the Loom ChatListLoomBody",
            windowSize: NSMakeSize(400, 900),
            prepare: {
                ChatListMainScene.userCount = count
                ChatListMainScene.users = ChatListLoomBench.sampleUsers(count)
                ChatListMainScene.prepare()
            },
            legacy: nil,
            loom: { chatListSide(ChatListMainScene.loom(variant, scroll: false), variant: variant) }
        )
    }

    static let chatListEmoji = ListBenchSet(
        name: "chatlist5000emoji",
        summary: "5,000-row main chat list with emoji statuses on every other row and animated custom emoji in two of three previews in chatlist.list (hosted or Loom-native emoji, TG_LOOM_NATIVE_EMOJI)",
        windowSize: NSMakeSize(400, 900),
        prepare: {
            ChatListMainScene.userCount = 5000
            ChatListMainScene.prepare()
        },
        legacy: nil,
        loom: { chatListSide(ChatListMainScene.loom("emoji", scroll: false), variant: "emoji") }
    )

    static let chatListOnline = ListBenchSet(
        name: "chatlist5000online",
        summary: "5,000-row main chat list with every other user online (the online dot over the avatar) in chatlist.list",
        windowSize: NSMakeSize(400, 900),
        prepare: {
            ChatListMainScene.userCount = 5000
            ChatListMainScene.prepare()
        },
        legacy: nil,
        loom: { chatListSide(ChatListMainScene.loom("online", scroll: false), variant: "online") }
    )

    private static func chatListSide(_ side: ScreenSide, variant: String = "5000") -> ListBenchSide {
        let me = LabAccount.context!.peerId
        let base = ChatListMainScene.items(variant, updated: false, me: me)
        let touched = ChatListLoomBench.sampleItems(Array(ChatListMainScene.users.prefix(Int(variant) ?? 5000)), base: ChatListMainScene.base, moved: 0, mix: variant == "emoji" || variant == "online" ? variant : "", me: me)
        var updated = false
        var current = base
        func push(_ list: [EngineChatList.Item]) {
            ChatListMainScene.nextItems = list
            side.update()
        }
        return ListBenchSide(side: side, ops: [
            ListBenchOp(name: "update") {
                updated.toggle()
                current = updated ? touched : base
                push(current)
            },
            ListBenchOp(name: "delete") {
                var list = current
                list.remove(at: 5)
                push(list)
            },
            ListBenchOp(name: "insert") { push(current) },
        ])
    }

    static let history = historySet(1000)
    static let history400 = historySet(400)

    static let drawnHistory10k = ListBenchSet(
        name: "chathistoryscroll10000drawn",
        summary: "10,000-message plain-text corpus in the bottom-anchored chat history, with the drawn Loom bubble path",
        windowSize: NSMakeSize(600, 800),
        prepare: ChatBubblesScene.prepare,
        legacy: nil,
        loom: { ChatBubblesScene.listBenchSide(mode: .drawn, count: 10000) }
    )

    private static func historySet(_ count: Int) -> ListBenchSet {
        ListBenchSet(
        name: "history\(count)",
        summary: "\(count)-message chat history in the Loom history host (ChatLoomHistoryListHost)",
        windowSize: NSMakeSize(600, 800),
        wheelDirection: -1,
        prepare: ChatHistoryScene.prepare,
        legacy: nil,
        loom: { historySide(.host, count: count) }
        )
    }

    private static func historySide(_ mode: ChatHistoryLoomBench.Mode, count: Int) -> ListBenchSide {
        guard let bench = ChatHistoryLoomBench(context: LabAccount.context!, environment: LabLoom.environment, mode: mode, peer: ChatHistoryScene.peer, other: ChatHistoryScene.other, count: count, size: NSMakeSize(600, 800)) else {
            fatalError("chat.history did not open")
        }
        let host = ChatHistoryScene.Host(bench)
        let side = ScreenSide(controller: host, content: host, update: {})
        return ListBenchSide(side: side, scroll: { bench.scroll(by: $0) }, ops: [
            ListBenchOp(name: "insert") { bench.append() },
        ], applied: { true })
    }

    static let gifts60 = giftSet(60)
    static let gifts500 = giftSet(500)

    private static func giftSet(_ count: Int) -> ListBenchSet {
        ListBenchSet(
            name: "gifts\(count)",
            summary: "\(count)-gift profile grid: Loom chunked List of GiftRow",
            windowSize: NSMakeSize(600, 900),
            prepare: GiftCardsScene.prepare,
            legacy: nil,
            loom: { giftSide(GiftCardsScene.loom("\(count)", scroll: false), count: count) }
        )
    }

    private static func giftSide(_ side: ScreenSide, count: Int) -> ListBenchSide {
        var pinned = false
        func list(_ drop: Int?) -> [ProfileGiftsContext.State.StarGift] {
            (0 ..< count).filter { $0 != drop }.map { GiftCardsScene.gift($0, pinned: pinned && $0 == 2) }
        }
        func push(_ gifts: [ProfileGiftsContext.State.StarGift]) {
            GiftCardsScene.nextGifts = gifts
            side.update()
        }
        return ListBenchSide(side: side, ops: [
            ListBenchOp(name: "update") {
                pinned.toggle()
                push(list(nil))
            },
            ListBenchOp(name: "delete") { push(list(4)) },
            ListBenchOp(name: "insert") { push(list(nil)) },
        ])
    }

    static let stickers = ListBenchSet(
        name: "stickers250",
        summary: "250 installed sticker packs: Loom stickers.installed",
        windowSize: NSMakeSize(600, 900),
        prepare: InstalledStickersScene.prepare,
        legacy: nil,
        loom: { stickerSide(InstalledStickersScene.loom("p250")) }
    )

    private static func stickerSide(_ side: ScreenSide) -> ListBenchSide {
        return ListBenchSide(side: side, ops: [ListBenchOp(name: "toggleAll") { side.update() }])
    }

    static let memberCount = 10_000

    static let memberPeers: [Peer] = ChatListLoomBench.sampleUsers(memberCount)

    static func memberStatus(_ i: Int, touched: Bool) -> String {
        touched ? "online" : (i % 3 == 0 ? "last seen recently" : "last seen \(i % 59 + 1) minutes ago")
    }

    static let members = ListBenchSet(
        name: "members10k",
        summary: "10,000 group members: Loom List of PeerRow (50/36) with LoomPeerAvatars",
        windowSize: NSMakeSize(500, 900),
        prepare: { LabAccount.open() },
        legacy: nil,
        loom: membersLoom
    )

    private final class MemberState {
        var touched = false
        var dropped: Int?

        var list: [(Peer, String)] {
            ListBenchSets.memberPeers.enumerated().compactMap { i, peer in
                i == dropped ? nil : (peer, ListBenchSets.memberStatus(i, touched: touched && i == 2))
            }
        }

        func ops(_ push: @escaping () -> Void) -> [ListBenchOp] {
            [
                ListBenchOp(name: "update") { self.touched.toggle(); push() },
                ListBenchOp(name: "delete") { self.dropped = 3; push() },
                ListBenchOp(name: "insert") { self.dropped = nil; push() },
            ]
        }
    }

    static let membersBundle: Bundle = {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("screen-lab-members-\(getpid())")
        let loom = dir.appendingPathComponent("Loom")
        try! FileManager.default.createDirectory(at: loom, withIntermediateDirectories: true)
        let document = try! LoomCompiler.compile(membersSource, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app)
        try! document.encoded().write(to: loom.appendingPathComponent("lab.members.loomb"))
        return Bundle(url: dir)!
    }()

    static let membersSource = """
    import storageExceptions
    state data = ["ready": false, "items": []] from storageExceptions.list()
    ZStack(alignment: .bottom) {
        ScrollView {
            List(spacing: 0) {
                for e in data.items key e.id {
                    PeerRow(id: e.id, avatar: e.avatar, title: e.title, status: e.status, height: 50, photo: 36)
                }
            }
        }.background("background").fillWidth().fillHeight()
    }
    """

    private static func membersLoom() -> ListBenchSide {
        let context = LabAccount.context!
        let state = MemberState()
        var push: ((Value) -> Void)?
        func record() -> Value {
            .record(["ready": .bool(true), "items": .list(state.list.map { peer, status in
                .record(["id": .string(String(peer.id.toInt64())), "title": .string(peer.displayTitle), "avatar": .string(LoomPeerAvatars.name(peer.id)), "status": .string(status)])
            })])
        }
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        libraries.implementSource("storageExceptions.list") { _, _, update in
            push = update
            update(record())
            return {}
        }
        let avatars = LoomPeerAvatars(account: context.account)
        avatars.update(memberPeers)
        let controller = LoomScreens.make(.bundled(id: "lab.members", bundle: membersBundle), environment: LabLoom.environment, account: context, libraries: libraries, images: avatars)
        let offMain = ProcessInfo.processInfo.environment["LISTBENCH_PREPARE"] == "1"
        var expected = (count: 0, status: "")
        let side = ScreenSide.loom(controller) { _ in
            if offMain {
                expected = (state.list.count, memberStatus(2, touched: state.touched))
                prepareQueue.async { push?(record()) }
            } else {
                push?(record())
            }
        }
        let screen = controller as? LoomScreenController
        let applied: (() -> Bool)? = offMain ? {
            guard let view = screen?.loomView, case let .record(data)? = view.runtime.value(of: "data"), let items = data["items"]?.asList,
                  items.count == expected.count, items.count > 2, case let .record(row) = items[2], row["status"]?.text == expected.status else { return false }
            return !view.hasPendingUpdate
        } : nil
        return ListBenchSide(side: side, ops: state.ops { side.update() }, applied: applied)
    }
}
