import AppKit
import TGUIKit
import Postbox
import TelegramCore
import ChatUI
import ChatListUI

enum ForumSidebarScene {
    static let size = NSMakeSize(358, 640)
    static let topicCount = 80
    static let base: Int32 = 1_764_000_000
    static let users = ChatListLoomBench.sampleUsers(topicCount)

    static let scene = ScreenScene(
        name: "forumsidebar",
        summary: "forum topics sidebar (forum.sidebar with the ChatListUI forum.sidebar.rows view in its forum:rows slot) with 80 topics and the Create Topic pill; open = mount and first set; update: bump = a new message moves topic 6 to the top, scroll = 30 steps of 70 pt and back",
        variants: ["bump", "scroll"],
        windowSize: size,
        legacy: { side($0) },
        loom: { side($0) },
        prepare: prepare
    )

    static func prepare() {
        LabAccount.seed(users)
        LabAccount.open()
        var hooks = ChatUIHooks.isInstalled ? ChatUIHooks.shared : ChatUIHooks.placeholder
        hooks.makeForumSidebarRows = { context, onSelect in
            ForumSidebarRows(context: context as! LabAccountContext, onSelect: onSelect)
        }
        ChatUIHooks.install(hooks)
    }

    final class Host: ViewController {
        let bench: ForumSidebarLoomBench

        init(_ bench: ForumSidebarLoomBench) {
            self.bench = bench
            super.init()
            bar = NavigationBarStyle(height: 0)
        }

        override func viewDidLoad() {
            super.viewDidLoad()
            bench.view.frame = view.bounds
            bench.view.autoresizingMask = [.width, .height]
            view.addSubview(bench.view)
            readyOnce()
        }
    }

    static func side(_ variant: String) -> ScreenSide {
        let bench = ForumSidebarLoomBench(frame: NSRect(origin: .zero, size: size), context: LabAccount.context!)
        let items = ChatListLoomBench.sampleTopicItems(users, base: base)
        let parent = items[0].renderedPeer
        let title = "Design Forum"
        let host = Host(bench)
        var opened = false
        let side = ScreenSide(controller: host, content: host, update: {
            switch variant {
            case "scroll":
                let window = bench.view.window
                for _ in 0 ..< 30 {
                    bench.scroll(by: 70)
                    window?.displayIfNeeded()
                    Measure.finishPass()
                }
                for _ in 0 ..< 6 {
                    bench.scroll(by: -350)
                    window?.displayIfNeeded()
                    Measure.finishPass()
                }
            default:
                bench.set(items: ChatListLoomBench.sampleTopicItems(users, base: base, moved: 6), selectedThreadId: 101, title: title, parentPeer: parent)
            }
        }, applied: { bench.applied }, ready: {
            if !opened, bench.view.window != nil {
                opened = true
                bench.set(items: items, selectedThreadId: 1, title: title, parentPeer: parent)
            }
            return opened && bench.applied && bench.rowsMounted
        })
        side.scrollBy = { bench.scroll(by: $0) }
        return side
    }
}
