import AppKit
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import InputDataUI
import ChatUI
import EmojiData
import EntertainmentUI
import LoomCore
import LoomUI
import InlineStickerLayer

enum EmojiPanelScene {
    static var packCount = 30
    static var perPack = 100

    private static let animations = ["smart_guy", "fly_dollar", "gift", "keychain", "keyboard_typing", "swap_money", "write_words", "chiken_born", "sad", "success", "monkey_unsee", "monkey_see", "think_spectacular", "brilliant_static", "freeze_duck", "direct_messages", "birthday_cake", "affiliate_link", "business_chatbot", "code_note"]

    static func prepare() {
        LabAccount.open()
        if !EntertainmentUIHooks.isInstalled {
            let ordering = EmojiOrdering.bundled
            let categories = EmojiPanel.build(ordering: ordering, inventory: EmojiPanelStore.enumerateFont(ordering)).categories
            var hooks = EntertainmentUIHooks(makePreviewSender: { _, _ in nil }, makeTopicIconFile: { title, color, general in
                ChatInterfaceHooks.shared.makeTopicIconFile(title, color, general)
            }, previewViewType: { kind in
                switch kind {
                case .gif: return GifPreviewModalView.self
                case .animatedSticker: return AnimatedStickerPreviewModalView.self
                case .sticker: return StickerPreviewModalView.self
                }
            })
            hooks.emojiPanelCategories = { categories }
            EntertainmentUIHooks.install(hooks)
        }
        seed()
    }

    private static func seed() {
        let account = LabAccount.account
        let namespace = Namespaces.ItemCollection.CloudEmojiPacks
        let payloads = animations.compactMap { try? Data(contentsOf: Repo.url("Resources/tgs/\($0).tgs")) }
        var infos: [(ItemCollectionId, ItemCollectionInfo)] = []
        var items: [ItemCollectionId: [ItemCollectionItem]] = [:]
        for p in 0 ..< packCount {
            let id = ItemCollectionId(namespace: namespace, id: 950_000 + Int64(p))
            let info = StickerPackCollectionInfo(id: id, flags: [.isEmoji], accessHash: 1, title: "Lab Emoji \(p + 1)", shortName: "labemoji\(p)", thumbnail: nil, thumbnailFileId: nil, immediateThumbnailData: nil, hash: Int32(p + 1), count: Int32(perPack))
            infos.append((id, info))
            var list: [ItemCollectionItem] = []
            for i in 0 ..< perPack {
                let fileId = 960_000 + Int64(p * 1000 + i)
                let resource = LocalFileMediaResource(fileId: fileId)
                account.postbox.mediaBox.storeResourceData(resource.id, data: payloads[(p * 7 + i) % payloads.count])
                let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: fileId), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: nil, attributes: [.FileName(fileName: "AnimatedSticker.tgs"), .ImageSize(size: PixelDimensions(width: 512, height: 512)), .CustomEmoji(isPremium: false, isSingleColor: false, alt: "\u{1F600}", packReference: .id(id: id.id, accessHash: 1))], alternativeRepresentations: [])
                list.append(StickerPackItem(index: ItemCollectionItemIndex(index: Int32(i), id: fileId), file: file, indexKeys: []))
            }
            items[id] = list
        }
        var done = false
        _ = account.postbox.transaction { transaction -> Void in
            transaction.replaceItemCollectionInfos(namespace: namespace, itemCollectionInfos: infos)
            for (id, list) in items {
                transaction.replaceItemCollectionItems(collectionId: id, items: list)
            }
        }.start(completed: { done = true })
        _ = Measure.spin(until: { done }, timeout: 60)
        Measure.pump(0.5)
    }

    static func side() -> ListBenchSide {
        var started = false
        var shots = 0
        let modes: [String: EmojiesControllerMode] = ["emoji": .emoji, "status": .status, "reactions": .reactions, "quickReaction": .quickReaction, "selectAvatar": .selectAvatar]
        let mode = ProcessInfo.processInfo.environment["EMOJIPANEL_MODE"].flatMap { modes[$0] } ?? .emoji
        guard let screen = EmojiesController(LabAccount.context!, mode: mode, panel: EmojiesPanel(), ignorePremium: mode != .emoji) else { fatalError("entertainment.emojies did not open") }
        let side = ScreenSide(controller: screen, content: screen, update: {}, applied: { [weak screen] in
            screen?.loomView?.hasPendingUpdate != true
        }, ready: { [weak screen] in
            guard let screen, let view = screen.loomView else { return true }
            let ok = screen.didSetReady && !view.hasPendingUpdate && view.element(id: "pack_950000") != nil
            let env = ProcessInfo.processInfo.environment
            if ok, let keep = env["EMOJIPANEL_KEEP"].flatMap(Double.init) {
                view.renderMargins = (min(view.renderMargins.create, CGFloat(keep)), CGFloat(keep))
            }
            if env["EMOJIPANEL_VISIBLE"] != nil { LoomView.framesIgnoreOcclusion = true }
            if ok, !started, let start = ProcessInfo.processInfo.environment["EMOJIPANEL_START"].flatMap(Double.init), let scroll = view.firstScroll() {
                started = true
                view.scroll(scroll, by: CGFloat(start))
                Measure.pump(0.3)
            }
            if ok, ProcessInfo.processInfo.environment["EMOJIPANEL_CENSUS"] != nil {
                var media = 0, text = 0
                func visit(_ e: Element) {
                    if e.kind == .media { media += 1 }
                    if e.kind == .text { text += 1 }
                    e.children.forEach(visit)
                }
                visit(view.runtime.root)
                Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak view] _ in
                    guard let view else { return }
                    var m = 0
                    func walk(_ e: Element) { if e.kind == .media { m += 1 }; e.children.forEach(walk) }
                    walk(view.runtime.root)
                    var live = 0, empty = 0, total = 0, stickers = 0, shown = 0
                    func layers(_ l: CALayer) {
                        total += 1
                        if l is InlineStickerItemLayer { stickers += 1; if !l.isHidden { shown += 1 } }
                        if let s = l as? InlineStickerItemLayer, let root = view.layer {
                            let r = s.convert(s.bounds, to: root)
                            if r.intersects(view.visibleRect) {
                                live += 1
                                if s.contents == nil && (s.sublayers ?? []).isEmpty { empty += 1 }
                            }
                        }
                        l.sublayers?.forEach(layers)
                    }
                    if let root = view.layer { layers(root) }
                    if let out = ProcessInfo.processInfo.environment["EMOJIPANEL_SHOT"], let window = view.window, let image = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(window.windowNumber), [.boundsIgnoreFraming]) {
                        shots += 1
                        let rep = NSBitmapImageRep(cgImage: image)
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out + "/shot\(shots).png"))
                    }
                    print("census players created=\(InlineStickerPlayerCounters.created) destroyed=\(InlineStickerPlayerCounters.destroyed)")
                    print("census tree layers=\(total) stickerLayers=\(stickers) unhidden=\(shown) footprintMB=\(Int(Measure.footprintKB() / 1024))")
                    print("census t visibleStickers=\(live) empty=\(empty) media=\(m) offset=\(view.firstScroll()?.scrollOffset.y ?? -1) content=\(view.firstScroll()?.contentSize.height ?? -1)")
                }
                print("census media=\(media) text=\(text) layers=\(view.layer?.sublayers?.count ?? 0)")
            }
            return ok
        })
        let reopen = ListBenchOp(name: "reopen") { [weak screen] in
            guard let screen, let view = screen.loomView, let host = screen.view.superview else { return }
            let shown = Measure.footprintKB()
            screen.viewWillDisappear(false)
            screen.view.removeFromSuperview()
            screen.viewDidDisappear(false)
            let env = ProcessInfo.processInfo.environment
            if env["EMOJIPANEL_PURGE_TEXT"] != nil { view.textSystem.reset() }
            if env["EMOJIPANEL_PURGE_SHARED"] != nil { LoomCaches.purge() }
            Measure.pump(9)
            let released = Measure.footprintKB()
            let t0 = CACurrentMediaTime()
            screen.viewWillAppear(false)
            host.addSubview(screen.view)
            screen.viewDidAppear(false)
            _ = Measure.spin(until: { !view.hasPendingUpdate && view.element(id: "pack_950000") != nil }, timeout: 10)
            let ms = (CACurrentMediaTime() - t0) * 1000
            print(String(format: "emojipanel reopen=%.1f ms shownMB=%.1f releasedMB=%.1f", ms, shown / 1024, released / 1024))
        }
        let drop = ListBenchOp(name: "drop") { [weak screen] in
            guard let host = screen?.view.superview else { return }
            let before = Measure.footprintKB()
            autoreleasepool {
                var extra = EmojiesController(LabAccount.context!, mode: .emoji, panel: EmojiesPanel())
                guard let panel = extra else { return }
                panel.view.frame = host.bounds
                panel.viewWillAppear(false)
                host.addSubview(panel.view)
                panel.viewDidAppear(false)
                _ = Measure.spin(until: { panel.loomView.map { !$0.hasPendingUpdate && $0.element(id: "pack_950000") != nil } ?? false }, timeout: 10)
                if let view = panel.loomView, let scroll = view.firstScroll() {
                    var steps = 0
                    while scroll.scrollOffset.y + host.bounds.height < scroll.contentSize.height, steps < 400 {
                        view.scroll(scroll, by: 300)
                        Measure.pump(0.03)
                        steps += 1
                    }
                }
                let shown = Measure.footprintKB()
                panel.viewWillDisappear(false)
                panel.view.removeFromSuperview()
                panel.viewDidDisappear(false)
                extra = nil
                Measure.pump(9)
                print(String(format: "emojipanel drop beforeMB=%.1f shownMB=%.1f droppedMB=%.1f textCacheMB=%.1f", before / 1024, shown / 1024, Measure.footprintKB() / 1024, Double(LoomCaches.textBytes) / 1048576))
            }
            if ProcessInfo.processInfo.environment["EMOJIPANEL_PAUSE_DROP"] != nil { kill(getpid(), SIGSTOP) }
        }
        let env = ProcessInfo.processInfo.environment
        return ListBenchSide(side: side, ops: env["EMOJIPANEL_DROP"] != nil ? [drop] : env["EMOJIPANEL_REOPEN"] != nil ? [reopen] : [])
    }

    static func soloDrop() {
        Bootstrap.install()
        _ = LabLoom.environment
        prepare()
        let window = PerfSide.window(NSMakeSize(350, 400), index: 0)
        defer { window.close() }
        guard let host = window.contentView else { return }
        Measure.pump(0.5)
        let before = Measure.footprintKB()
        var shown = 0.0
        var openMs = 0.0
        autoreleasepool {
            var extra = EmojiesController(LabAccount.context!, mode: .emoji, panel: EmojiesPanel())
            guard let panel = extra else { return }
            let t0 = CACurrentMediaTime()
            panel.view.frame = host.bounds
            panel.viewWillAppear(false)
            host.addSubview(panel.view)
            panel.viewDidAppear(false)
            _ = Measure.spin(until: { panel.loomView.map { !$0.hasPendingUpdate && $0.element(id: "pack_950000") != nil } ?? false }, timeout: 10)
            openMs = (CACurrentMediaTime() - t0) * 1000
            let i0 = Measure.counters().instructions
            var steps = 0
            if let view = panel.loomView, let scroll = view.firstScroll() {
                while scroll.scrollOffset.y + host.bounds.height < scroll.contentSize.height, steps < 400 {
                    view.scroll(scroll, by: 300)
                    window.displayIfNeeded()
                    Measure.pump(0.03)
                    steps += 1
                }
            }
            let instr = Measure.counters().instructions - i0
            shown = Measure.footprintKB()
            print(String(format: "emojisolo openMs=%.1f scrollSteps=%d scrollMInstrPerStep=%.2f shownMB=%.1f textCacheMB=%.1f", openMs, steps, instr / Double(max(1, steps)), shown / 1024, Double(LoomCaches.textBytes) / 1048576))
            panel.viewWillDisappear(false)
            panel.view.removeFromSuperview()
            panel.viewDidDisappear(false)
            extra = nil
        }
        Measure.pump(10)
        print(String(format: "emojisolo beforeMB=%.1f shownMB=%.1f droppedMB=%.1f textCacheMB=%.1f", before / 1024, shown / 1024, Measure.footprintKB() / 1024, Double(LoomCaches.textBytes) / 1048576))
        if ProcessInfo.processInfo.environment["EMOJIPANEL_PAUSE_DROP"] != nil { kill(getpid(), SIGSTOP) }
    }

    static let set = ListBenchSet(
        name: "emojipanel",
        summary: "entertainment.emojies (EmojiesController, real library and hosted InlineStickerItemLayer cells) on the lab account: all system emoji plus 30 installed custom emoji packs of 100 animated .tgs emoji each; both sides are the Loom panel",
        windowSize: NSMakeSize(350, 400),
        prepare: prepare,
        legacy: side,
        loom: side
    )
}
