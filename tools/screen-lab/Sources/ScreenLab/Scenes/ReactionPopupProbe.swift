import AppKit
import ChatUI
import TGUIKit
import TelegramMediaUtils
import EntertainmentUI
import InputDataUI
import LoomUI
import Postbox
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils

private final class ReactionPopupProbeStrip: View, StickerFramesCollector {
    func collect() -> [StickerFrame] { [] }
}

enum ReactionPopupProbe {
    private static let panelName = "screenlab.reactionPopup"
    private static let showMoreIcon: NSImage = {
        let image = Assets.named("Icon_Reactions_ShowMore")
        _ = image.setName("Icon_Reactions_ShowMore")
        return image
    }()

    static func run(mode: String, material: String, opens: Int) -> Bool {
        Bootstrap.install()
        _ = LabLoom.environment
        EmojiPanelScene.packCount = Int(ProcessInfo.processInfo.environment["REACTION_PACKS"] ?? "") ?? 14
        EmojiPanelScene.prepare()
        System.liquidGlass = material == "glass" && System.liquidGlassAvailable
        System.blurEnabled = material != "plain"
        guard let context = LabAccount.context, let screen = NSScreen.main else { return false }
        let traceFrames = mode == "reactions" && ProcessInfo.processInfo.environment["REACTION_EXPANSION_FRAMES"] == "1"
        if traceFrames {
            _ = showMoreIcon
            EmojiScrollProbe.installRenderer()
        }
        let reactions = traceFrames ? seedReactions() : []
        if traceFrames && reactions.count < 8 { return false }
        let visible = screen.visibleFrame
        let parentFrame = NSRect(x: visible.minX + 80, y: visible.minY + 80, width: 760, height: 640)
        let parent = Window(contentRect: parentFrame, styleMask: [.borderless], backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        parent.backgroundColor = theme.colors.background
        parent.contentView = View(frame: NSRect(origin: .zero, size: parentFrame.size))
        parent.orderFrontRegardless()
        defer { parent.close() }
        Measure.pump(1.0)
        let f0 = Measure.footprintKB()
        let emojiMode: EmojiesControllerMode = mode == "messageEffects" ? .messageEffects : .reactions
        print("reactionpopup mode=\(mode) material=\(material) glass=\(System.liquidGlass) blur=\(System.blurEnabled) scale=\(parent.backingScaleFactor) packs=\(EmojiPanelScene.packCount)")
        for index in 0 ..< opens {
            let temperature = index == 0 ? "cold" : "warm"
            var ok = true
            autoreleasepool {
                let strip: NSView & StickerFramesCollector
                if traceFrames {
                    let bar = ContextAddReactionsListView(frame: NSMakeRect(120, 320, 330, 60), context: context, list: Array(reactions.prefix(7)), add: { _, _, _ in }, revealReactions: { _ in }, parentWindow: parent)
                    bar.updateLayout(size: bar.bounds.size, transition: .immediate)
                    strip = bar
                } else {
                    strip = ReactionPopupProbeStrip(frame: NSMakeRect(120, 320, 330, 60))
                }
                parent.contentView?.addSubview(strip)
                Measure.pump(0.2)
                let before = Measure.footprintKB()
                if traceFrames && !Measure.spin(until: { strip.collect().count == 7 }, timeout: 5) {
                    print("reactionpopup: quick bar loaded \(strip.collect().count) of seven reactions")
                    ok = false
                    return
                }
                if traceFrames {
                    guard let player = strip.collect().first?.player, let animation = player.animation else {
                        ok = false
                        return
                    }
                    player.set(animation.withUpdatedPolicy(.loop), saveContext: true)
                    guard Measure.spin(until: { player.currentState == .playing && strip.collect().count == 7 }) else {
                        ok = false
                        return
                    }
                }
                let sources = strip.collect().compactMap { source in
                    screenFrame(source.layer, in: parent).map { (source, $0) }
                }
                for (source, frame) in sources { print("reactionpopup reaction=\(source.fileId.id) before=\(frame)") }
                let playbackBefore = sources.first?.0.player?.currentFrame
                var controller: ReactionsWindowController?
                let (openSample, ready) = Sample.take {
                    let selected = reactions.filter(\.isSelected).map { EmojiesSectionRowItem.SelectedItem(source: .custom($0.fileId), type: .normal) }
                    controller = ReactionsWindowController(context, peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_202)), selectedItems: selected, react: { _, _ in }, name: panelName, moveTop: emojiMode == .messageEffects, mode: emojiMode, parentWindow: parent)
                    controller?.show(strip)
                    return Measure.spin(until: {
                        guard strip.superview == nil, let view = loomView() else { return false }
                        return !view.hasPendingUpdate
                    }, timeout: 15)
                }
                guard ready else { ok = false; return }
                if traceFrames {
                    ok = popupPanel().map { traceExpansion(sources, playbackBefore: playbackBefore, in: $0) } ?? false
                }
                let settle = Sample.settle(0.8)
                let f1 = Measure.footprintKB()
                let panel = popupPanel()
                if let out = ProcessInfo.processInfo.environment["REACTION_SHOT"], let panel, let image = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(panel.windowNumber), [.boundsIgnoreFraming, .bestResolution]) {
                    let rep = NSBitmapImageRep(cgImage: image)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out + "/\(mode)-\(material)-\(temperature).png"))
                }
                let layerCount = Measure.layers(panel?.contentView?.layer)
                let viewCount = Measure.views(panel?.contentView)
                var steps: [Double] = []
                if let view = loomView(), let scroll = view.firstScroll() {
                    for step in 0 ..< 30 {
                        let (sample, _) = Sample.take {
                            view.scroll(scroll, by: step < 20 ? 40 : -60)
                            panel?.displayIfNeeded()
                            return true
                        }
                        steps.append(sample.instructions)
                        Measure.pump(0.016)
                    }
                }
                Measure.pump(0.5)
                let fScroll = Measure.footprintKB()
                controller = nil
                closePopup(parent)
                _ = Measure.spin(until: { popupPanel() == nil }, timeout: 5)
                Measure.pump(2.0)
                let fClosed = Measure.footprintKB()
                let sorted = steps.sorted()
                let mean = steps.isEmpty ? 0 : steps.reduce(0, +) / Double(steps.count)
                let p99 = sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.99))]
                print(String(format: "reactionpopup %@ %@ %@ open=%.3f settle=%.3f scrollMean=%.3f scrollP99=%.3f before=%.0f f0=%.0f f1=%.0f scrolled=%.0f closed=%.0f peak=%.0f layers=%d views=%d", mode, material, temperature, openSample.instructions, settle.instructions, mean, p99, before - f0, f0, f1 - f0, fScroll - f0, fClosed - f0, Measure.footprintKB(peak: true), layerCount, viewCount))
                fflush(stdout)
            }
            if !ok {
                print("reactionpopup: expansion verification failed")
                return false
            }
        }
        return true
    }

    private static func seedReactions() -> [ContextReaction] {
        let account = LabAccount.account
        let fixtures = [("👍", "smart_guy"), ("❤️", "gift"), ("🔥", "chiken_born"), ("😂", "fly_dollar"), ("🎉", "birthday_cake"), ("😮", "monkey_see"), ("😢", "keychain"), ("👏", "think_spectacular")]
        let files = fixtures.enumerated().compactMap { index, fixture -> (String, TelegramMediaFile)? in
            guard let data = try? Data(contentsOf: Repo.url("Resources/tgs/\(fixture.1).tgs")) else { return nil }
            let id = 970_000 + Int64(index)
            let resource = LocalFileMediaResource(fileId: id)
            account.postbox.mediaBox.storeResourceData(resource.id, data: data, synchronous: true)
            return (fixture.0, TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: nil, attributes: [.FileName(fileName: "AnimatedSticker.tgs"), .ImageSize(size: PixelDimensions(width: 512, height: 512))], alternativeRepresentations: []))
        }
        let available = AvailableReactions(hash: 1, reactions: files.map { emoji, file in
            AvailableReactions.Reaction(isEnabled: true, isPremium: false, value: .builtin(emoji), title: emoji, staticIcon: file, appearAnimation: file, selectAnimation: file, activateAnimation: file, effectAnimation: file, aroundAnimation: nil, centerAnimation: nil)
        })
        var seeded = false
        _ = account.postbox.transaction { transaction -> Void in
            let key = ValueBoxKey(length: 8)
            key.setInt64(0, value: 0)
            if let entry = CodableEntry(available) {
                transaction.putItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.availableReactions, key: key), entry: entry)
            }
            let entries = files.compactMap { emoji, _ -> OrderedItemListEntry? in
                let reaction = RecentReactionItem(.builtin(emoji))
                return CodableEntry(reaction).map { OrderedItemListEntry(id: reaction.id.rawValue, contents: $0) }
            }
            transaction.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.CloudTopReactions, items: entries)
        }.start(completed: { seeded = true })
        guard Measure.spin(until: { seeded }) else { return [] }
        return files.map { emoji, file in .builtin(value: .builtin(emoji), staticFile: file, selectFile: file, appearFile: file, isSelected: emoji == "🔥") }
    }

    private static func screenFrame(_ layer: CALayer, in window: NSWindow, presented: Bool = true) -> CGRect? {
        guard let content = window.contentView, let root = content.layer else { return nil }
        var ancestor: CALayer? = layer
        while let current = ancestor, current !== root { ancestor = current.superlayer }
        guard ancestor != nil else { return nil }
        let rect: CGRect
        if presented, let sample = layer.presentation(), let presentedRoot = root.presentation() {
            rect = sample.convert(sample.bounds, to: presentedRoot)
        } else {
            rect = layer.convert(layer.bounds, to: root)
        }
        return window.convertToScreen(content.convert(rect, to: nil))
    }

    private static func traceExpansion(_ sources: [(StickerFrame, CGRect)], playbackBefore: Int32?, in panel: NSWindow) -> Bool {
        var stable = sources.count == 7
        var playback: [Int32] = []
        for frame in 1 ... 5 {
            if frame > 1 { Measure.pump(1.0 / 60) }
            if let player = sources.first?.0.player, player.currentState == .playing, let current = player.currentFrame {
                playback.append(current)
            }
            for (source, before) in sources {
                guard let current = screenFrame(source.layer, in: panel) else {
                    print("reactionpopup reaction=\(source.fileId.id) frame=\(frame) missing")
                    stable = false
                    continue
                }
                print("reactionpopup reaction=\(source.fileId.id) frame=\(frame) screen=\(current) delta=(\(current.minX - before.minX), \(current.minY - before.minY), \(current.width - before.width), \(current.height - before.height))")
                stable = stable && current == before && screenFrame(source.layer, in: panel, presented: false) == before
            }
        }
        print("reactionpopup playback before=\(playbackBefore ?? -1) frames=\(playback)")
        return stable && playbackBefore != nil && playback.count == 5 && Set(playback).count > 1
    }

    private static func popupPanel() -> Window? {
        NSApp.windows.compactMap { $0 as? Window }.first { $0.name == panelName && $0.isVisible }
    }

    private static func loomView() -> LoomView? {
        guard let root = popupPanel()?.contentView else { return nil }
        func find(_ view: NSView) -> LoomView? {
            if let loom = view as? LoomView { return loom }
            for child in view.subviews {
                if let found = find(child) { return found }
            }
            return nil
        }
        return find(root)
    }

    private static func closePopup(_ parent: Window) {
        let point = NSMakePoint(20, 20)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: parent.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0) {
                parent.sendEvent(event)
            }
        }
    }
}
