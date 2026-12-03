import AppKit
import TGUIKit
import Postbox
import TelegramCore
import TelegramLinks
import TelegramTheme
import ChatUI
import LoomCore
import LoomUI

enum ChatHistoryScene {
    static let scrollScene = ScreenScene(
        name: "chathistoryscroll",
        summary: "S-403 scrolling the chat history (text, multi-line, emoji, links, replies, forwards, outgoing, reactions, service messages, date headers) in the Loom history: chat.history.list (a bottom-anchored Loom List owning scrolling) or, for the -host variants, the list as ChatController hosts it (ChatLoomHistoryListHost over ChatLoomHistoryModel); update = scroll up 60 steps of 45 pt, one layout and display pass per step, then back down in 60 steps",
        variants: ["80", "400", "80-host", "400-host", "80-host-topic", "0-host"],
        windowSize: NSMakeSize(ProcessInfo.processInfo.environment["SCREENLAB_HISTORY_WIDTH"].flatMap(Double.init).map { CGFloat($0) } ?? 600, 800),
        loom: { side($0, scroll: true) },
        prepare: prepare
    )

    static let updateScene = ScreenScene(
        name: "chathistoryupdate",
        summary: "S-403 updates of the chat history at the bottom: the same lists as chathistoryscroll; update = 10 new messages arrive one by one (animated insert at the bottom), one layout and display pass each",
        variants: ["80", "400", "80-host", "400-host"],
        windowSize: NSMakeSize(600, 800),
        loom: { side($0, scroll: false) },
        prepare: prepare
    )

    static let peer = ChatHistoryLoomBench.user(7_770_090, "History", "Lab")
    static let other = ChatHistoryLoomBench.user(7_770_091, "Forward", "Source")

    static func prepare() {
        LabAccount.seed([peer, other])
        LabAccount.open()
        LabChatHooks.install()
    }

    static func checkNavigation() -> Bool {
        Bootstrap.install()
        prepare()
        let variants: [(String, String, String)] = [
            ("public post", "https://t.me/alice/42", "chat:alice:42"),
            ("topic", "https://t.me/c/123/4/42", "topic:_private_123:4:42"),
            ("comments", "https://t.me/alice/42?comment=7", "comments:alice:42:7"),
            ("profile", "https://t.me/alice?profile", "profile:alice"),
        ]
        func destination(_ url: String) -> String? {
            switch parseInAppLink(url as NSString, options: .init(hasContext: true, hasOpenInfo: true)) {
            case let .followResolvedName(_, username, post, isProfile, _):
                return isProfile ? "profile:\(username)" : post.map { "chat:\(username):\($0)" }
            case let .topic(_, username, topic, post):
                return post.map { "topic:\(username):\(topic):\($0)" }
            case let .comments(_, username, thread, comment):
                return comment.map { "comments:\(username):\(thread):\($0)" }
            default:
                return nil
            }
        }
        let window = LabAccount.context!.window
        let size = NSSize(width: 600, height: 800)
        window.setContentSize(size)
        return variants.map { name, url, expected in
            NavigationBackendScreenScene.check(name) {
                NavigationBackendScreenScene.withNavigation(in: window) { navigation in
                    guard let bench = ChatHistoryLoomBench(context: LabAccount.context!, environment: LabLoom.environment, mode: .host,
                                                          peer: peer, other: other, count: 80, size: size) else { return false }
                    let history = Host(bench)
                    navigation.push(history, false)
                    Measure.finishPass()
                    let beforeScroll = bench.traceLine
                    bench.scroll(by: 240)
                    Measure.finishPass()
                    let offset = bench.traceLine
                    guard beforeScroll != offset, let route = destination(url), route == expected else { return false }
                    let target = ViewController()
                    target.readyOnce()
                    navigation.push(target)
                    guard Measure.spin(until: { navigation.controller === target && !navigation.isLocked }) else { return false }
                    navigation.back()
                    guard Measure.spin(until: { navigation.controller === history && !navigation.isLocked }) else { return false }
                    return navigation.stackCount == 2 && history.view.window === window && bench.traceLine == offset
                }
            }
        }.allSatisfy { $0 }
    }

    final class Host: ViewController {
        let bench: ChatHistoryLoomBench

        init(_ bench: ChatHistoryLoomBench) {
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

    private static func side(_ variant: String, scroll: Bool) -> ScreenSide {
        let context = LabAccount.context!
        if ProcessInfo.processInfo.environment["SCREENLAB_PHASES"] != nil, !ChatHistoryLoomBench.phases.isEmpty {
            print("phases " + ChatHistoryLoomBench.phases.sorted { $0.key < $1.key }.map { "\($0.key) \(String(format: "%.2f", $0.value))" }.joined(separator: " "))
        }
        let parts = variant.split(separator: "-")
        let count = Int(parts.first ?? "") ?? 80
        let mode: ChatHistoryLoomBench.Mode = parts.count > 1 && parts[1] == "host" ? .host : .list
        guard let bench = ChatHistoryLoomBench(context: context, environment: LabLoom.environment, mode: mode, peer: peer, other: other, count: count, size: NSMakeSize(600, 800), topicFixture: parts.contains("topic")) else {
            fatalError("chat.history did not open")
        }
        let host = Host(bench)
        if let path = ProcessInfo.processInfo.environment["SCREENLAB_RENDER"] {
            let up = CGFloat(Double(ProcessInfo.processInfo.environment["SCREENLAB_RENDER_UP"] ?? "") ?? 0)
            let appends = Int(ProcessInfo.processInfo.environment["SCREENLAB_RENDER_APPEND"] ?? "") ?? 0
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                if up != 0 { bench.scroll(by: up) }
                for _ in 0 ..< appends { bench.append() }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                ChatHistoryScene.render(bench.view, to: path + "-loom-\(variant)-\(Int(up))-\(appends).png")
            }
        }
        return ScreenSide(controller: host, content: host, update: {
            let window = bench.view.window
            if count == 0 { return }
            if scroll {
                let trace = ProcessInfo.processInfo.environment["SCREENLAB_TRACE"] != nil
                let repeats = Int(ProcessInfo.processInfo.environment["SCREENLAB_REPEAT"] ?? "") ?? 1
                for _ in 0 ..< repeats {
                for direction in [CGFloat(1), -1] {
                    for i in 0 ..< 60 {
                        bench.scroll(by: 45 * direction)
                        window?.displayIfNeeded()
                        Measure.finishPass()
                        if trace, i % 20 == 0 { print("trace " + bench.traceLine) }
                    }
                }
                }
            } else {
                for _ in 0 ..< 10 {
                    bench.append()
                    window?.displayIfNeeded()
                    Measure.finishPass()
                }
            }
        })
    }

    static func render(_ view: NSView, to path: String) {
        guard let layer = view.layer else { return }
        let scale: CGFloat = 1
        let size = view.bounds.size
        guard let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        context.setFillColor(theme.chatBackground.cgColor)
        context.fill(CGRect(origin: .zero, size: size))
        if !view.isFlipped {
            context.translateBy(x: 0, y: 0)
        }
        layer.presentation()?.render(in: context) ?? layer.render(in: context)
        if let image = context.makeImage() {
            let rep = NSBitmapImageRep(cgImage: image)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
    }
}
