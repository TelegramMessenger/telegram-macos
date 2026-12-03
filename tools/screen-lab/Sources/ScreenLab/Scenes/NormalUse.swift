import AppKit
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import ChatUI
import EntertainmentUI
import InputDataUI
import LoomUI

enum NormalUseScene {
    private static let environment = ProcessInfo.processInfo.environment
    private static let out = environment["NORMALUSE_OUT"]
    private static let probes = environment["NORMALUSE_PROBES"] != "0"
    private static let relief = environment["NORMALUSE_NO_RELIEF"] == nil
    private static let idle = Double(environment["NORMALUSE_IDLE"] ?? "") ?? 30

    private static func step(_ name: String) {
        Measure.pump(0.3)
        let mb = Measure.footprintKB() / 1024
        let peak = Measure.footprintKB(peak: true) / 1024
        print(String(format: "normaluse step=%@ footprintMB=%.1f peakMB=%.1f textCacheMB=%.1f imageCacheMB=%.1f", name, mb, peak, Double(LoomCaches.textBytes) / 1048576, Double(LoomCaches.imageBytes) / 1048576))
        fflush(stdout)
        if environment["NORMALUSE_LAYERS"] != nil, let root = NSApp.windows.first(where: { $0.isVisible })?.contentView?.layer { layerCensus(root, name) }
        guard probes, let out else { return }
        let pid = "\(getpid())"
        run("/usr/bin/vmmap", ["--summary", pid], to: "\(out)/\(name).vmmap.txt")
        run("/usr/bin/heap", ["-s", "--sortBySize", pid], to: "\(out)/\(name).heap.txt")
    }

    private static func layerCensus(_ root: CALayer, _ name: String) {
        var stats: [String: (count: Int, mb: Double)] = [:]
        func visit(_ layer: CALayer) {
            if layer.contents != nil {
                var mb = Double(layer.bounds.width * layer.bounds.height * layer.contentsScale * layer.contentsScale * 4) / 1048576
                if let image = layer.contents.map({ $0 as AnyObject }), CFGetTypeID(image) == CGImage.typeID {
                    let cg = image as! CGImage
                    mb = Double(cg.bytesPerRow * cg.height) / 1048576
                }
                let key = "\(type(of: layer))/\(layer.delegate.map { "\(type(of: $0))" } ?? "-")\((layer.delegate as? NSView)?.isHiddenOrHasHiddenAncestor == true ? " hidden" : "")\((layer.delegate as? NSView)?.window == nil ? " nowindow" : "")"
                let old = stats[key] ?? (0, 0)
                stats[key] = (old.count + 1, old.mb + mb)
            }
            layer.sublayers?.forEach(visit)
        }
        visit(root)
        let total = stats.values.reduce(0) { $0 + $1.mb }
        print(String(format: "layers step=%@ contentsMB=%.1f", name, total))
        for (key, value) in stats.sorted(by: { $0.value.mb > $1.value.mb }).prefix(8) {
            print(String(format: "  %6.1f MB %4d %@", value.mb, value.count, key))
        }
    }

    private static func run(_ tool: String, _ arguments: [String], to path: String) {
        FileManager.default.createFile(atPath: path, contents: nil)
        guard let handle = FileHandle(forWritingAtPath: path) else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = handle
        process.standardError = handle
        try? process.run()
        process.waitUntilExit()
        try? handle.close()
    }

    private static func scrollHistory(_ bench: ChatOpenLoomBench, window: NSWindow) {
        for _ in 0 ..< 40 { let moved: Bool = autoreleasepool {
            let moved = bench.scrollHistory(by: -300)
            window.displayIfNeeded()
            Measure.pump(0.03)
            return moved
        }; if !moved { break } }
        for _ in 0 ..< 10 { autoreleasepool {
            _ = bench.scrollHistory(by: 1200)
            window.displayIfNeeded()
            Measure.pump(0.03)
        } }
    }

    private static func panel(_ controller: ViewController, ready: @escaping () -> Bool, host: NSView, window: NSWindow) {
        controller.view.frame = host.bounds
        controller.viewWillAppear(false)
        host.addSubview(controller.view)
        controller.viewDidAppear(false)
        _ = Measure.spin(until: ready, timeout: 10)
        let loom = (controller as? LoomScreenController)?.loomView
        if let view = loom, let scroll = view.firstScroll() {
            var steps = 0
            while scroll.scrollOffset.y + host.bounds.height < scroll.contentSize.height, steps < 400 {
                autoreleasepool {
                    view.scroll(scroll, by: 300)
                    window.displayIfNeeded()
                    Measure.pump(0.03)
                }
                steps += 1
            }
        }
        controller.viewWillDisappear(false)
        controller.view.removeFromSuperview()
        controller.viewDidDisappear(false)
        if relief { LoomCaches.relieveAllocatorSoon() }
    }

    static func run() -> Bool {
        Bootstrap.install()
        _ = LabLoom.environment
        let chats: [Peer] = [ChatHistoryScene.peer, ChatBubblesScene.group, ChatBubblesScene.channel, ChatBubblesScene.commentsChannel, ChatHistoryLoomBench.user(7_770_092, "Second", "Chat")]
        LabAccount.seed(chats + [ChatHistoryScene.other] + ChatListMainScene.users)
        LabAccount.open()
        LabChatHooks.install()
        ChatListMainScene.seedEmoji()
        EmojiPanelScene.prepare()
        ChatBubbleCorpus.applyTheme(dark: false, wallpaper: "gradient", bubbled: true)
        ChatInputUIHooks.install(.placeholder)
        guard let context = LabAccount.context else { return false }
        let window = PerfSide.window(NSMakeSize(1000, 800), index: 0)
        defer { window.close() }
        guard let root = window.contentView else { return false }
        Measure.pump(1)
        step("launch")

        let list = autoreleasepool { ChatListMainScene.loom("emoji", scroll: true, width: 380) }
        list.controller.view.frame = NSMakeRect(0, 0, 380, root.bounds.height)
        list.controller.viewWillAppear(false)
        root.addSubview(list.controller.view)
        list.controller.viewDidAppear(false)
        _ = Measure.spin(until: list.ready, timeout: 10)
        autoreleasepool { list.update() }
        step("chatlist")

        var peerViews: [PeerView] = []
        for peer in chats {
            let observation = (context.account.viewTracker.peerView(peer.id) |> take(1) |> deliverOnMainQueue).start(next: { peerViews.append($0) })
            guard Measure.spin(until: { peerViews.last?.peerId == peer.id }) else { return false }
            observation.dispose()
        }
        let histories = chats.map {
            ChatOpenLoomBench.messages(count: 200, peer: $0, forwardSource: ChatHistoryScene.other, accountPeerId: context.peerId)
        }
        ChatOpenLoomBench.prepareMedia(context: context, histories: histories)
        let frame = NSMakeRect(380, 0, root.bounds.width - 380, root.bounds.height)
        let names = ["text", "group", "channel", "comments", "second", "list"]
        let ok: Bool = ChatOpenLoomBench.withDrawnChat {
            for (index, name) in names.enumerated() {
                if name == "list" { ChatBubbleCorpus.applyTheme(dark: false, wallpaper: "gradient", bubbled: false) }
                let peerIndex = index % chats.count
                let opened: Bool = autoreleasepool {
                    guard let bench = ChatOpenLoomBench(context: context, peer: chats[peerIndex], peerView: peerViews[peerIndex], messages: histories[peerIndex], frame: frame) else { return false }
                    root.addSubview(bench.view)
                    guard Measure.spin(until: { window.displayIfNeeded(); return bench.historyComplete && bench.firstViewportReady }, timeout: 20) else { return false }
                    if environment["NORMALUSE_LAYERS"] != nil, let layer = root.layer { layerCensus(layer, "before-scroll-\(name)") }
                    scrollHistory(bench, window: window)
                    if environment["NORMALUSE_LAYERS"] != nil, let layer = root.layer { Measure.pump(2); layerCensus(layer, "settled-\(name)"); print("rows \(name) \(bench.realizedHistoryRows)"); if environment["NORMALUSE_PAUSE_CHAT"] == name { print("pause \(getpid())"); fflush(stdout); kill(getpid(), SIGSTOP) } }
                    if index == 0 {
                        step("chat-\(name)")
                        if let emoji = EmojiesController(context, mode: .emoji, panel: EmojiesPanel()) {
                            let host = NSView(frame: NSMakeRect(root.bounds.width - 350, 0, 350, 400))
                            root.addSubview(host)
                            panel(emoji, ready: { emoji.loomView.map { !$0.hasPendingUpdate && $0.element(id: "pack_950000") != nil } ?? false }, host: host, window: window)
                            host.removeFromSuperview()
                        }
                        Measure.pump(1)
                        step("emoji-closed")
                        if let stickers = StickersPanelController(context, mode: .common, chat: StickersPanelChat()) {
                            let host = NSView(frame: NSMakeRect(root.bounds.width - 350, 0, 350, 400))
                            root.addSubview(host)
                            panel(stickers, ready: ScreenSide.contentShown(stickers), host: host, window: window)
                            host.removeFromSuperview()
                        }
                        Measure.pump(1)
                        step("stickers-closed")
                    } else {
                        step("chat-\(name)")
                    }
                    bench.view.removeFromSuperview()
                    if relief { LoomCaches.relieveAllocatorSoon() }
                    return true
                }
                if !opened { print("normaluse: chat \(name) did not open"); return false }
            }
            return true
        }
        guard ok else { return false }
        ChatBubbleCorpus.applyTheme(dark: false, wallpaper: "gradient", bubbled: true)
        step("back-to-list")
        Measure.pump(idle)
        step("idle")
        if environment["NORMALUSE_PAUSE"] != nil { print("pause \(getpid())"); fflush(stdout); kill(getpid(), SIGSTOP) }
        list.controller.view.removeFromSuperview()
        return true
    }
}
