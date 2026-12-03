import AppKit
import ChatUI
import Postbox
import SwiftSignalKit
import TGUIKit

enum ChatOpenScene {
    private static let peers: [Peer] = ProcessInfo.processInfo.environment["SCREENLAB_GROUP_MEDIA"] != nil
        ? [ChatBubblesScene.group, ChatBubblesScene.channel]
        : [ChatHistoryScene.peer, ChatHistoryLoomBench.user(7_770_092, "Second", "Chat")]
    private static let size = NSSize(width: 600, height: 800)

    private static let requiredNamedImages: [NSImage] = [
        "Icon_OnceView",
        "Icon_OnceView_Filled",
        "Icon_ChannelFeature_VoiceToText",
    ].map { name in
        let directory = Assets.catalog.appendingPathComponent("\(name).imageset")
        guard let image = Assets.load(directory), image.setName(name) else {
            FileHandle.standardError.write(Data("screen-lab: chatopen could not load and register \(name) from \(directory.path)\n".utf8))
            exit(1)
        }
        return image
    }

    static func headerChecks(shots: String?) -> Bool {
        Bootstrap.install()
        _ = LabLoom.environment
        _ = requiredNamedImages
        LabAccount.seed(peers + [ChatHistoryScene.other])
        LabAccount.open()
        LabChatHooks.install()
        ChatBubbleCorpus.applyTheme(dark: ProcessInfo.processInfo.environment["SCREENLAB_DARK"] != nil, wallpaper: "gradient", bubbled: true)
        ChatInputUIHooks.install(.placeholder)
        guard let context = LabAccount.context, let peer = peers.first else { return false }
        var peerView: PeerView?
        let observation = (context.account.viewTracker.peerView(peer.id) |> take(1) |> deliverOnMainQueue).start(next: { peerView = $0 })
        guard Measure.spin(until: { peerView != nil }), let peerView else { return false }
        observation.dispose()
        let history = ChatOpenLoomBench.messages(count: 40, peer: peer, forwardSource: ChatHistoryScene.other, accountPeerId: context.peerId)
        ChatOpenLoomBench.prepareMedia(context: context, histories: [history])

        let window = Window(contentRect: NSRect(origin: NSMakePoint(80, 80), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.backgroundColor = .black
        window.contentView = View(frame: NSRect(origin: .zero, size: size))
        window.level = .floating
        window.orderFrontRegardless()
        defer { window.close() }
        guard let root = window.contentView else { return false }
        Measure.pump(0.3)

        func shoot(_ name: String) {
            guard let shots else { return }
            for (index, delay) in [0.0, 0.05, 0.1, 0.2, 0.35].enumerated() {
                Measure.pump(delay - (index == 0 ? 0 : [0.0, 0.05, 0.1, 0.2, 0.35][index - 1]))
                if let image = Shot.captureOnScreen(window) {
                    Shot.write(image, "\(shots)/\(name)-\(index).png")
                }
            }
        }

        func report(_ name: String, _ motions: [String]) {
            print("chat-header-open: \(name) \(motions.count) motions")
            motions.forEach { print("  \($0)") }
        }

        return ChatOpenLoomBench.withDrawnChat {
            var first: ChatOpenLoomBench? = ChatOpenLoomBench(context: context, peer: peer, peerView: peerView, messages: history, frame: root.bounds, pinned: false)
            guard let opening = first, Measure.spin(until: { opening.historyComplete }) else { return false }
            opening.setHeaderAccessories(pinned: true, translate: true, animated: true)
            root.addSubview(opening.view)
            window.displayIfNeeded()
            let open = opening.headerMotions
            report("open", open)
            shoot("open")
            Measure.pump(0.6)
            opening.view.removeFromSuperview()
            first = nil
            Measure.pump(0.3)

            var second: ChatOpenLoomBench? = ChatOpenLoomBench(context: context, peer: peer, peerView: peerView, messages: history, frame: root.bounds, pinned: false)
            guard let opened = second else { return false }
            root.addSubview(opened.view)
            guard Measure.spin(until: {
                window.displayIfNeeded()
                return opened.firstViewportReady
            }) else { return false }
            Measure.pump(0.6)
            opened.setHeaderAccessories(pinned: true, translate: true, animated: true)
            window.displayIfNeeded()
            let show = opened.headerMotions
            report("show while open", show)
            shoot("show")
            Measure.pump(0.6)

            opened.setHeaderAccessories(pinned: true, translate: false, animated: true)
            window.displayIfNeeded()
            let hide = opened.headerMotions
            report("hide while open", hide)
            shoot("hide")
            Measure.pump(0.6)

            opened.view.removeFromSuperview()
            second = nil
            let checks = [
                ("first presentation is still", open.isEmpty),
                ("a bar shown while open fades in", show.contains { $0.contains("[appear] opacity") }),
                ("a bar hidden while open fades out", hide.contains { $0.contains("[retire] opacity") }),
            ]
            for (name, pass) in checks {
                print("chat-header-open: \(name): \(pass ? "ok" : "FAIL")")
            }
            return checks.allSatisfy { $0.1 }
        }
    }

    static func searchChecks(shots: String?, cycles: Int) -> Bool {
        Bootstrap.install()
        _ = LabLoom.environment
        _ = requiredNamedImages
        LabAccount.seed(peers + [ChatHistoryScene.other])
        LabAccount.open()
        LabChatHooks.install()
        let environment = ProcessInfo.processInfo.environment
        ChatBubbleCorpus.applyTheme(dark: environment["SCREENLAB_DARK"] != nil, wallpaper: "gradient", bubbled: environment["SCREENLAB_LIST_MODE"] != "1")
        ChatInputUIHooks.install(.placeholder)
        guard let context = LabAccount.context, let peer = peers.first else { return false }
        var peerView: PeerView?
        let observation = (context.account.viewTracker.peerView(peer.id) |> take(1) |> deliverOnMainQueue).start(next: { peerView = $0 })
        guard Measure.spin(until: { peerView != nil }), let peerView else { return false }
        observation.dispose()
        let history = ChatOpenLoomBench.messages(count: 40, peer: peer, forwardSource: ChatHistoryScene.other, accountPeerId: context.peerId)
        ChatOpenLoomBench.prepareMedia(context: context, histories: [history])

        if let shots {
            try? FileManager.default.createDirectory(atPath: shots, withIntermediateDirectories: true)
        }
        let window = Window(contentRect: NSRect(origin: NSMakePoint(80, 80), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.backgroundColor = .black
        window.contentView = View(frame: NSRect(origin: .zero, size: size))
        window.level = .floating
        window.orderFrontRegardless()
        defer { window.close() }
        guard let root = window.contentView else { return false }
        Measure.pump(0.3)

        return ChatOpenLoomBench.withDrawnChat {
            guard let bench = ChatOpenLoomBench(context: context, peer: peer, peerView: peerView, messages: history, frame: root.bounds, pinned: false) else { return false }
            root.addSubview(bench.view)
            guard Measure.spin(until: {
                window.displayIfNeeded()
                return bench.firstViewportReady
            }) else { return false }
            Measure.pump(0.6)

            func shoot(_ name: String) {
                guard let shots else { return }
                window.displayIfNeeded()
                if let image = Shot.captureOnScreen(window) {
                    Shot.write(image, "\(shots)/\(name).png")
                }
            }
            func describe(_ name: String) {
                print("chatsearch state \(name): inset=\(bench.searchInset) views=\(Measure.views(root)) layers=\(Measure.layers(root.layer))")
            }
            func step(_ body: () -> Void) -> Double {
                let (sample, _) = Sample.take {
                    body()
                    window.displayIfNeeded()
                    return true
                }
                Measure.pump(0.5)
                window.displayIfNeeded()
                return sample.instructions
            }

            for cycle in 0 ..< cycles {
                let baseline = Measure.footprintKB()
                let open = step { bench.setSearch(true, animated: true) }
                if cycle == 0 { describe("search"); shoot("search") }
                let closePlain = step { bench.setSearch(false, animated: true) }
                let openPeer = step { bench.setSearch(true, peer: ChatHistoryScene.other, animated: true) }
                let peerFootprint = Measure.footprintKB()
                if cycle == 0 { describe("peer"); shoot("peer") }
                let from = step { bench.searchFrom() }
                if cycle == 0 { describe("from"); shoot("from") }
                let close = step { bench.setSearch(false, animated: true) }
                if cycle == 0 { describe("closed") }
                let after = Measure.footprintKB()
                let metrics: [(String, Double)] = [
                    ("openMInstr", open), ("closePlainMInstr", closePlain), ("openPeerMInstr", openPeer), ("fromMInstr", from), ("closeMInstr", close),
                    ("baselineKiB", baseline), ("peerKiB", peerFootprint), ("afterKiB", after),
                ]
                print("chatsearch cycle \(cycle + 1) " + metrics.map { "\($0.0)=\($0.1)" }.joined(separator: " "))
            }
            bench.view.removeFromSuperview()
            return true
        }
    }

    static func run(messages: Int, opens: Int) -> Bool {
        Bootstrap.install()
        _ = LabLoom.environment
        _ = requiredNamedImages
        LabAccount.seed(peers + [ChatHistoryScene.other])
        LabAccount.open()
        LabChatHooks.install()
        let environment = ProcessInfo.processInfo.environment
        ChatBubbleCorpus.applyTheme(dark: environment["SCREENLAB_DARK"] != nil, wallpaper: "gradient", bubbled: environment["SCREENLAB_LIST_MODE"] != "1")
        ChatInputUIHooks.install(.placeholder)
        guard let context = LabAccount.context else { return false }

        var peerViews: [PeerView] = []
        for peer in peers {
            let observation = (context.account.viewTracker.peerView(peer.id) |> take(1) |> deliverOnMainQueue).start(next: { peerViews.append($0) })
            let received = Measure.spin(until: { peerViews.last?.peerId == peer.id })
            observation.dispose()
            guard received else { return false }
        }
        let histories = peers.map {
            ChatOpenLoomBench.messages(count: messages, peer: $0, forwardSource: ChatHistoryScene.other, accountPeerId: context.peerId)
        }

        ChatOpenLoomBench.prepareMedia(context: context, histories: histories)

        let window = PerfSide.window(size, index: 0)
        defer { window.close() }
        guard let root = window.contentView else { return false }
        Measure.pump(0.5)
        return ChatOpenLoomBench.withDrawnChat {
            for index in 0 ..< opens {
                let ok: Bool = autoreleasepool {
                let peerIndex = index % peers.count
                let baseline = Measure.footprintKB()
                var bench: ChatOpenLoomBench?
                let (open, opened) = Sample.take {
                    autoreleasepool {
                        bench = ChatOpenLoomBench(context: context, peer: peers[peerIndex], peerView: peerViews[peerIndex],
                                                  messages: histories[peerIndex], frame: root.bounds)
                        guard let bench else { return false }
                        root.addSubview(bench.view)
                        return Measure.spin(until: {
                            window.displayIfNeeded()
                            return bench.firstViewportReady
                        })
                    }
                }
                guard opened, let firstRows = bench?.view.historyCount, firstRows > 0, open.instructions > 0 else {
                    print("chatopen: first viewport failed on open \(index + 1)")
                    return false
                }
                let firstFootprint = Measure.footprintKB()
                let (remainder, completed) = Sample.take {
                    Measure.spin(until: {
                        window.displayIfNeeded()
                        return bench?.historyComplete == true && bench?.firstViewportReady == true
                    })
                }
                guard completed, let rows = bench?.view.historyCount, rows >= messages else {
                    print("chatopen: history did not finish on open \(index + 1)")
                    return false
                }
                let settle = Sample.settle(0.25)
                let footprint = Measure.footprintKB()
                let peak = Measure.footprintKB(peak: true)
                autoreleasepool {
                    bench?.view.removeFromSuperview()
                    bench = nil
                }
                if let pause = ProcessInfo.processInfo.environment["SCREENLAB_PAUSE_CLOSED"], Int(pause) == index + 1 { kill(getpid(), SIGSTOP) }
                Measure.pump(0.25)
                let afterClose = Measure.footprintKB()
                _ = malloc_zone_pressure_relief(nil, 0)
                let afterRelief = Measure.footprintKB()
                let metrics: [(String, Double)] = [
                    ("baselineKiB", baseline), ("firstMInstr", open.instructions), ("firstWallMs", open.wall),
                    ("firstFootprintKiB", firstFootprint), ("firstRows", Double(firstRows)), ("rows", Double(rows)),
                    ("completeMInstr", open.instructions + remainder.instructions),
                    ("openMInstr", open.instructions + remainder.instructions + settle.instructions),
                    ("footprintKiB", footprint), ("peakKiB", peak), ("afterCloseKiB", afterClose), ("afterReliefKiB", afterRelief),
                ]
                print("chatopen \(index == 0 ? "first" : "warm") \(index + 1) " + metrics.map { "\($0.0)=\($0.1)" }.joined(separator: " "))
                if let pause = ProcessInfo.processInfo.environment["SCREENLAB_PAUSE_AFTER"], Int(pause) == index + 1 { kill(getpid(), SIGSTOP) }
                return true
                }
                if !ok { return false }
            }
            return true
        }
    }
}
