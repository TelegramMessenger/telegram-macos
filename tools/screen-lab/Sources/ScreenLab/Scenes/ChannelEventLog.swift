import AppKit
import TGUIKit
import Postbox
import TelegramCore
import TelegramTheme
import ChatUI
import ChannelAdminUI

enum ChannelEventLogScene {
    private static let size = NSSize(width: 600, height: 800)
    static let group = ChatEventLogLoomBench.supergroup(7_770_300, title: "Event Log Lab")
    static let members: [Peer] = [
        ChatHistoryLoomBench.user(7_770_301, "Alice", "Admin"),
        ChatHistoryLoomBench.user(7_770_302, "Bob", "Member"),
        ChatHistoryLoomBench.user(7_770_303, "Carol", "Moderator"),
    ]

    static let scene = ScreenScene(
        name: "channeleventlog",
        summary: "Recent Actions: event log rows in the Loom history host, legacy items hosted vs compact drawn rows; variants <set>-<day|night>[-list], sets text, service, edit, media, audio, delete (day/night alone mean text)",
        variants: ["day", "night"] + ChannelEventLogLoomBench.sets.flatMap { set in ["day", "night", "day-list", "night-list"].map { "\(set)-\($0)" } },
        windowSize: size,
        legacy: { side($0, compact: false) },
        loom: { side($0, compact: true) },
        prepare: {
            LabAccount.seed([group] + members)
            LabAccount.open()
            LabChatHooks.install()
        }
    )

    private static func side(_ variant: String, compact: Bool) -> ScreenSide {
        let parts = variant.split(separator: "-").map(String.init)
        let set = ChannelEventLogLoomBench.sets.contains(parts[0]) ? parts[0] : "text"
        ChatBubbleCorpus.applyTheme(dark: parts.contains("night"), wallpaper: "none", bubbled: !parts.contains("list"))
        guard let bench = ChannelEventLogLoomBench(context: LabAccount.context!, environment: LabLoom.environment,
                                                   group: group, members: members, size: size, compact: compact && ProcessInfo.processInfo.environment["SCREENLAB_NO_COMPACT"] == nil, set: set) else {
            fatalError("Could not prepare the event log fixture")
        }
        let host = Host(bench.view)
        var reported = false
        return ScreenSide(controller: host, content: host, update: {}, ready: {
            guard bench.ready else { return false }
            if !reported, ProcessInfo.processInfo.environment["SCREENLAB_NATIVE_CENSUS"] == "1" {
                reported = true
                print("channeleventlog \(variant) \(compact ? "loom" : "legacy") natives: \(nativeCensus(bench.view))")
            }
            return true
        })
    }

    static func nativeCensus(_ view: NSView) -> String {
        var counts: [String: Int] = [:]
        func walk(_ view: NSView) {
            counts[String(describing: type(of: view)), default: 0] += 1
            view.subviews.forEach(walk)
        }
        walk(view)
        return counts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
    }

    private final class Host: ViewController {
        private let content: NSView

        init(_ content: NSView) {
            self.content = content
            super.init()
            bar = NavigationBarStyle(height: 0)
        }

        override func viewDidLoad() {
            super.viewDidLoad()
            content.frame = view.bounds
            content.autoresizingMask = [.width, .height]
            view.addSubview(content)
            readyOnce()
        }
    }
}
