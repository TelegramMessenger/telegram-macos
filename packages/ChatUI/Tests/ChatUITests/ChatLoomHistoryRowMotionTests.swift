import AppKit
import LoomCore
import LoomTelegram
import LoomUI
import XCTest
@testable import ChatUI
import LoomCompiler

final class ChatLoomHistoryRowMotionTests: XCTestCase {
    private func settle(_ layer: CALayer) { layer.removeAllAnimations(); layer.sublayers?.forEach(settle) }
    private func row(_ id: Int, height: Int = 40, revision: Int = 1) -> Value { .record(["h": .int(height), "k": .int(id), "r": .int(revision)]) }

    private func makeDrawnHistory(shareKey: Int? = nil, count: Int = 5) throws -> LoomView {
        var directory = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 3 { directory.deleteLastPathComponent() }
        let document = try Document(data: try LoomScreenBuild.binary(at: directory.appendingPathComponent("Sources/ChatUI/Loom/chat.history.list.drawn.loomb"), profile: .telegram), limits: .bundled)
        let libraries = LoomLibraries([LoomTelegramLibraries.app])
        libraries.implement("app.rowData") { args in
            guard args.count == 2, let key = args[0].asInt, let revision = args[1].asInt else { return .null }
            if revision == 3 { return .record(["hosted": .bool(true)]) }
            var rec: [String: Value] = [
                "list": .bool(true), "boxes": .list([.record(["w": .int(90), "h": .int(revision == 4 ? 86 : 30), "x": .int(45), "y": .int(4), "r": .int(8), "c": .string("accent")])]),
                "text": .list([.record(["text": .string("Message")])]), "tx": .int(60), "ty": .int(8),
                "time": .list([.record(["text": .string("12:00")])]), "dx": .int(120), "dy": .int(revision == 1 ? 16 : 46)
            ]
            if key == shareKey { rec["chrome"] = .record(["share": .record(["n": .string("share"), "w": .int(20), "h": .int(20), "x": .int(150), "y": .int(10)])]) }
            return .record(rec)
        }
        var context = LoomUIContext(theme: .light, localize: { $0 }); context.libraries = libraries
        var state: [String: Value] = ["rows": .list((1 ... count).map { row($0) })]
        if shareKey == nil { state["ix"] = .record(["4": .record(["ck": .record(["u": .string("check"), "uw": .int(16), "uh": .int(16), "w": .int(16), "h": .int(16), "x": .int(8), "y": .int(10)])])]) }
        let view = LoomView(document: document, context: context, initialState: state, frame: NSRect(x: 0, y: 0, width: 300, height: 120), trust: .app, startsSources: false)
        view.structuralAnimation = 0; view.renderMargins = (0, 0); view.updateNow()
        return view
    }

    private func withPresentedWindow(_ view: LoomView, _ body: (CALayer) throws -> Void) throws {
        let window = NSWindow(contentRect: view.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = view; window.orderFrontRegardless(); defer { window.close() }
        CATransaction.begin(); defer { CATransaction.commit() }
        LoomLayerPresentation.evaluatesAnimations = true; defer { LoomLayerPresentation.evaluatesAnimations = false }
        let root = try XCTUnwrap(view.layer); settle(root); try body(root)
    }

    private func freezeHalfway(_ mask: CALayer) throws -> CGFloat {
        let key = LoomRowMotion.clipKey
        let exp = try XCTUnwrap(mask.animation(forKey: key)?.copy() as? CAAnimationGroup)
        exp.speed = 0; exp.timeOffset = exp.duration * 0.5; exp.fillMode = .both; mask.add(exp, forKey: key)
        return try XCTUnwrap(LoomLayerPresentation.shownBounds(of: mask)).height
    }

    private func targets(_ view: LoomView, root: CALayer, presented: Bool, range: ClosedRange<Int> = 1 ... 6) -> [AnyHashable: LoomRowMotion.Target] {
        var result: [AnyHashable: LoomRowMotion.Target] = [:]
        for id in range { if let el = view.element(id: "m\(id)") { result[AnyHashable(id)] = LoomRowMotion.drawnTarget(of: el, view: view, root: root, presented: presented) } }
        return result
    }

    private func assertSliding(_ target: LoomRowMotion.Target, delta: CGFloat, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertTrue(target.isLayerless && target.layers.count >= 2, file: file, line: line)
        for layer in target.layers {
            let anim = try XCTUnwrap(layer.animation(forKey: LoomRowMotion.positionKey) as? CABasicAnimation, file: file, line: line)
            XCTAssertTrue(anim.isAdditive && anim.duration == 0.2 && anim.timingFunction == CAMediaTimingFunction(name: .easeOut) && layer.animation(forKey: LoomRowMotion.boundsKey) == nil, file: file, line: line)
            XCTAssertEqual(abs(try XCTUnwrap((anim.fromValue as? NSValue)?.pointValue.y, file: file, line: line)), delta, accuracy: 0.5, file: file, line: line)
        }
    }

    func testKeyedSendAnchoredMotionGlideExclusionAndFollowGlide() throws {
        let view = try makeDrawnHistory(), root = try XCTUnwrap(view.layer), before = try XCTUnwrap(targets(view, root: root, presented: false)[4])
        let motion = LoomRowMotion(policy: .chatHistory)
        var restoreDelay: TimeInterval?, restoreWork: (() -> Void)?
        motion.scheduleRestore = { restoreDelay = $0; restoreWork = $1 }

        motion.begin(view: view, targets: { self.targets($0, root: $1, presented: true) })
        XCTAssertTrue(view.runtime.applyListOps("rows", [.insert(at: 5, record: row(6))])); view.updateNow()
        motion.end(ChatLoomHistoryMotion(fadeIn: [6], enterOffset: [3: 40, 4: 40, 5: 40, 6: 40]), view: view, targets: { self.targets($0, root: $1, presented: false) })
        let afterTargets = targets(view, root: root, presented: false), after = try XCTUnwrap(afterTargets[4])
        XCTAssertTrue(try XCTUnwrap(afterTargets[3]).frame.maxY <= 0.5 && afterTargets[3]?.layers.first?.animation(forKey: LoomRowMotion.positionKey) != nil)
        XCTAssertTrue(abs(after.frame.minY - (before.frame.minY - 40)) <= 0.5 && after.layers.map(ObjectIdentifier.init) == before.layers.map(ObjectIdentifier.init))
        try assertSliding(after, delta: 40)
        XCTAssertTrue(try XCTUnwrap(afterTargets[6]).layers.allSatisfy { $0.animation(forKey: LoomRowMotion.enterKey) != nil })
        XCTAssertTrue(view.runtime.applyListOps("rows", [.update(key: .int(6), record: row(6, revision: 3), at: 5)])); view.updateNow()
        var hosted = false; view.element(id: "m6")?.forEachDescendant { if $0.kind == .media, $0.style.image == "chathistory:6" { hosted = true } }
        XCTAssertTrue(hosted); try assertSliding(try XCTUnwrap(targets(view, root: root, presented: false)[4]), delta: 40)
        XCTAssertTrue(restoreDelay == LoomRowMotion.Policy.chatHistory.duration && view.renderMargins.keep == 120)
        try XCTUnwrap(restoreWork)(); XCTAssertEqual(view.renderMargins.keep, 0)

        motion.begin(view: view, targets: { self.targets($0, root: $1, presented: true) }); view.renderMargins = (0, 240)
        motion.end(ChatLoomHistoryMotion(slides: true), view: view, targets: { self.targets($0, root: $1, presented: false) })
        try XCTUnwrap(restoreWork)(); XCTAssertTrue(view.renderMargins.create == 0 && view.renderMargins.keep == 240)

        motion.scheduleRestore = { _, _ in }
        let anchoredView = try makeDrawnHistory(), anchoredRoot = try XCTUnwrap(anchoredView.layer)
        motion.begin(view: anchoredView, targets: { self.targets($0, root: $1, presented: true) })
        XCTAssertTrue(anchoredView.runtime.applyListOps("rows", [.insert(at: 5, record: row(6))])); anchoredView.updateNow()
        var anchored = ChatLoomHistoryMotion(slides: true, fadeIn: [6]); anchored.anchor = AnyHashable(4)
        motion.end(anchored, view: anchoredView, targets: { self.targets($0, root: $1, presented: false) })
        let aAfter = targets(anchoredView, root: anchoredRoot, presented: false)
        for id in [4, 5] { XCTAssertTrue(try XCTUnwrap(aAfter[id]).layers.allSatisfy { $0.animation(forKey: LoomRowMotion.positionKey) == nil }) }
        XCTAssertTrue(try XCTUnwrap(aAfter[6]).layers.allSatisfy { $0.animation(forKey: LoomRowMotion.enterKey) == nil })

        let glideView = try makeDrawnHistory()
        try withPresentedWindow(glideView) { gRoot in
            let content = try XCTUnwrap(glideView.scrollContentLayers(of: try XCTUnwrap(glideView.firstScroll())).first)
            let glide = CABasicAnimation(keyPath: "position"); glide.fromValue = NSValue(point: CGPoint(x: 0, y: -900)); glide.toValue = glide.fromValue
            glide.isAdditive = true; glide.duration = 600; glide.fillMode = .both; glide.isRemovedOnCompletion = false
            content.add(glide, forKey: LoomView.glideAnimationKey)
            motion.begin(view: glideView, targets: { self.targets($0, root: $1, presented: true) })
            XCTAssertTrue(glideView.runtime.applyListOps("rows", [.update(key: .int(2), record: row(2, revision: 2), at: 1)])); glideView.updateNow()
            motion.end(ChatLoomHistoryMotion(slides: true), view: glideView, targets: { self.targets($0, root: $1, presented: false) })
            XCTAssertTrue(targets(glideView, root: gRoot, presented: false).values.allSatisfy { $0.layers.allSatisfy { $0.animation(forKey: LoomRowMotion.positionKey) == nil } })
        }

        let followView = try makeDrawnHistory(); followView.renderMargins = (0, 240)
        XCTAssertTrue(followView.runtime.applyListOps("rows", (6 ... 30).map { .insert(at: $0 - 1, record: row($0)) })); followView.updateNow(); followView.structuralAnimation = 0.2
        try withPresentedWindow(followView) { _ in
            let scroll = try XCTUnwrap(followView.firstScroll()), content = try XCTUnwrap(followView.scrollContentLayers(of: scroll).first)
            let slide: () -> CGFloat? = {
                guard let newest = (content.animationKeys() ?? []).filter({ $0.hasPrefix("loom.scroll.") }).max(by: { Int($0.dropFirst(12)) ?? 0 < Int($1.dropFirst(12)) ?? 0 }) else { return nil }
                return ((content.animation(forKey: newest) as? CABasicAnimation)?.fromValue as? NSValue)?.pointValue.y
            }
            let b = scroll.scrollOffset.y, held = try XCTUnwrap(followView.scrollPosition())
            CATransaction.begin()
            motion.begin(view: followView, targets: { self.targets($0, root: $1, presented: true) })
            followView.setScrollPosition(held, updateImmediately: false); followView.structuralAnimation = 0
            XCTAssertTrue(followView.runtime.applyListOps("rows", [.insert(at: 30, record: row(31))])); followView.updateNow()
            followView.structuralAnimation = 0.2; followView.setScrollPosition(nil)
            XCTAssertEqual(scroll.scrollOffset.y, b, accuracy: 0.5)
            var change = ChatLoomHistoryMotion(slides: true, fadeIn: [31]); change.follows = true; change.anchor = held.key.asInt.map { AnyHashable($0) }
            motion.end(change, view: followView, targets: { v, r in v.element(id: "m31").flatMap { LoomRowMotion.drawnTarget(of: $0, view: v, root: r, presented: false) }.map { [AnyHashable(31): $0] } ?? [:] })
            followView.scroll(scroll, toOffset: scroll.maxScrollOffset, animated: true, duration: LoomRowMotion.Policy.chatHistory.duration, timingFunction: CAMediaTimingFunction(name: .easeOut))
            CATransaction.commit()
            XCTAssertTrue(abs(scroll.scrollOffset.y - (b + 40)) <= 0.5 && abs((slide() ?? 0) - 40) <= 0.5)
            followView.updateNow()
            let rem = try XCTUnwrap(slide()); XCTAssertTrue(rem > 1 && rem <= 40.5)
        }
    }

    func testDrawnResizeInterruptedClipMasksAndLayerBackedClips() throws {
        let motion = LoomRowMotion(policy: .chatHistory); motion.scheduleRestore = { _, _ in }
        let view = try makeDrawnHistory(), root = try XCTUnwrap(view.layer), before = targets(view, root: root, presented: false)
        motion.begin(view: view, targets: { self.targets($0, root: $1, presented: true) })
        XCTAssertTrue(view.runtime.applyListOps("rows", [.update(key: .int(5), record: row(5, height: 70, revision: 2), at: 4)])); view.updateNow()
        motion.end(ChatLoomHistoryMotion(slides: true, resizes: true), view: view, targets: { self.targets($0, root: $1, presented: false) })
        let after = targets(view, root: root, presented: false)
        XCTAssertTrue(after[5]?.frame.maxY == before[5]?.frame.maxY && after[5]?.layers.first?.mask == nil)
        try assertSliding(try XCTUnwrap(after[4]), delta: 30)

        for (height, clips) in [(40, Set<AnyHashable>([5])), (96, Set<AnyHashable>()), (nil, Set<AnyHashable>())] as [(Int?, Set<AnyHashable>)] {
            let v = try makeDrawnHistory()
            try withPresentedWindow(v) { r in
                func resize(_ h: Int, _ c: Set<AnyHashable>) {
                    motion.begin(view: v, targets: { self.targets($0, root: $1, presented: true) })
                    XCTAssertTrue(v.runtime.applyListOps("rows", [.update(key: .int(5), record: row(5, height: h, revision: h == 96 ? 4 : 1), at: 4)])); v.updateNow()
                    motion.end(ChatLoomHistoryMotion(slides: true, resizes: true, clips: c), view: v, targets: { self.targets($0, root: $1, presented: false) })
                }
                resize(70, [5])
                let shown = try freezeHalfway(try XCTUnwrap(targets(v, root: r, presented: false)[5]?.layers.first?.mask)), dest = height ?? Int(shown.rounded())
                XCTAssertTrue(shown > 40 && shown < 70)
                resize(dest, clips)
                let updated = try XCTUnwrap(targets(v, root: r, presented: false)[5])
                XCTAssertEqual(updated.frame.height, CGFloat(dest))
                if height == nil { XCTAssertNil(updated.layers.first?.mask) }
                else {
                    let bounds = try XCTUnwrap((updated.layers.first?.mask?.animation(forKey: LoomRowMotion.clipKey) as? CAAnimationGroup)?.animations?.first as? CABasicAnimation)
                    XCTAssertEqual(try XCTUnwrap(bounds.fromValue as? NSValue).rectValue.height, shown, accuracy: 0.5)
                    XCTAssertEqual(try XCTUnwrap(bounds.toValue as? NSValue).rectValue.height, CGFloat(dest), accuracy: 0.5)
                }
            }
        }

        for replaced in [true, false] {
            let v = try makeDrawnHistory(), r = try XCTUnwrap(v.layer)
            motion.begin(view: v, targets: { self.targets($0, root: $1, presented: true) })
            XCTAssertTrue(v.runtime.applyListOps("rows", [.update(key: .int(5), record: row(5, height: 80, revision: 4), at: 4)])); v.updateNow()
            motion.end(ChatLoomHistoryMotion(slides: true, resizes: true, clips: [5]), view: v, targets: { self.targets($0, root: $1, presented: false) })
            let key = LoomRowMotion.clipKey, layer = try XCTUnwrap(targets(v, root: r, presented: false)[5]?.layers.first { $0.mask?.name == key }), mask = try XCTUnwrap(layer.mask), anim = try XCTUnwrap(mask.animation(forKey: key))
            if replaced { mask.add(CABasicAnimation(keyPath: "bounds"), forKey: key) } else { mask.removeAnimation(forKey: key) }
            try XCTUnwrap(anim.delegate).animationDidStop?(anim, finished: false)
            XCTAssertTrue(replaced ? (layer.mask === mask) : (layer.mask == nil))
        }

        let nfView = try makeDrawnHistory()
        try withPresentedWindow(nfView) { nfRoot in
            motion.begin(view: nfView, targets: { self.targets($0, root: $1, presented: true) })
            XCTAssertTrue(nfView.runtime.applyListOps("rows", [.update(key: .int(4), record: row(4, height: 80, revision: 4), at: 3)])); nfView.updateNow()
            let bubbleMask = CALayer(); bubbleMask.name = "bubbleMask"; try XCTUnwrap(targets(nfView, root: nfRoot, presented: false)[4]).layers[0].mask = bubbleMask
            motion.end(ChatLoomHistoryMotion(slides: true, resizes: true, clips: [4]), view: nfView, targets: { self.targets($0, root: $1, presented: false) })
            let nfAfter = try XCTUnwrap(targets(nfView, root: nfRoot, presented: false)[4])
            XCTAssertTrue(nfAfter.layers[0].mask === bubbleMask)
            _ = try freezeHalfway(try XCTUnwrap(nfAfter.layers.dropFirst().first { $0.mask?.name == LoomRowMotion.clipKey }?.mask))
            XCTAssertTrue(try XCTUnwrap(targets(nfView, root: nfRoot, presented: true)[4]).isClipping)
        }

        let layerDoc = try LoomCompiler.compile("meta background = \"clear\"\nmeta structuralAnimation = 0.2\nstate rows = []\nScrollView(anchor: .bottom) { List(spacing: 0) { for row in rows key row.k { ZStack(alignment: .topLeading) { Rect().background(\"#2266cc\").frame(width: 90, height: row.h - 10).offset(x: 45, y: 4) }.background(\"#00000001\").frame(height: row.h).fillWidth().id(\"m\\(row.k)\") } }.fillWidth() }.fill()")
        let lbView = LoomView(document: layerDoc, context: LoomUIContext(theme: .light, localize: { $0 }), initialState: ["rows": .list((1 ... 5).map { .record(["h": .int(40), "k": .int($0)]) })], frame: NSRect(x: 0, y: 0, width: 300, height: 120), trust: .app, startsSources: false)
        lbView.structuralAnimation = 0; lbView.renderMargins = (0, 0); lbView.updateNow()
        try withPresentedWindow(lbView) { lbRoot in
            XCTAssertFalse(try XCTUnwrap(targets(lbView, root: lbRoot, presented: false, range: 1 ... 5)[5]).isLayerless)
            func resize(_ h: Int, _ c: Set<AnyHashable>) {
                motion.begin(view: lbView, targets: { self.targets($0, root: $1, presented: true, range: 1 ... 5) })
                XCTAssertTrue(lbView.runtime.applyListOps("rows", [.update(key: .int(5), record: .record(["h": .int(h), "k": .int(5)]), at: 4)])); lbView.updateNow()
                motion.end(ChatLoomHistoryMotion(slides: true, resizes: true, clips: c), view: lbView, targets: { self.targets($0, root: $1, presented: false, range: 1 ... 5) })
            }
            resize(70, [5])
            let shown = try freezeHalfway(try XCTUnwrap(targets(lbView, root: lbRoot, presented: false, range: 1 ... 5)[5]?.layers.first?.mask))
            let captured = try XCTUnwrap(targets(lbView, root: lbRoot, presented: true, range: 1 ... 5)[5])
            XCTAssertTrue(captured.isClipping && abs(captured.frame.height - shown) <= 0.5)
            resize(96, [])
            let bounds = try XCTUnwrap((targets(lbView, root: lbRoot, presented: false, range: 1 ... 5)[5]?.layers.first?.mask?.animation(forKey: LoomRowMotion.clipKey) as? CAAnimationGroup)?.animations?.first as? CABasicAnimation)
            let fromH = try XCTUnwrap(bounds.fromValue as? NSValue).rectValue.height, toH = try XCTUnwrap(bounds.toValue as? NSValue).rectValue.height
            XCTAssertTrue(abs(fromH - shown) <= 0.5 && abs(toH - 96) <= 0.5)
        }
    }

    func testReinsertReturningDeletionHiddenDeletionContainerMoveAndHover() throws {
        let motion = LoomRowMotion(policy: .chatHistory); motion.scheduleRestore = { _, _ in }

        let reView = try makeDrawnHistory(), reRoot = try XCTUnwrap(reView.layer), before = try XCTUnwrap(targets(reView, root: reRoot, presented: false)[5])
        CATransaction.begin()
        motion.begin(view: reView, removing: [5], targets: { self.targets($0, root: $1, presented: true) })
        XCTAssertTrue(reView.runtime.applyListOps("rows", [.remove(key: .int(5), at: 4), .insert(at: 3, record: row(5)), .insert(at: 5, record: row(6))])); reView.updateNow()
        motion.end(ChatLoomHistoryMotion(slides: true, fadeIn: [5, 6], fadeOut: [5]), view: reView, targets: { self.targets($0, root: $1, presented: false) })
        let reAfter = targets(reView, root: reRoot, presented: false), moved = try XCTUnwrap(reAfter[5])
        XCTAssertTrue(abs(moved.frame.minY - (before.frame.minY - 80)) <= 0.5 && !(reRoot.sublayers?.contains { $0.zPosition == 1 && $0.contents != nil } ?? false) && moved.layers.allSatisfy { $0.animation(forKey: "opacity") == nil })
        XCTAssertEqual((reAfter[6]?.layers.first?.animation(forKey: "opacity") as? CABasicAnimation)?.fromValue as? NSNumber, 0)
        CATransaction.commit()

        for arrival in [ChatLoomHistoryMotion(fadeIn: [5]), ChatLoomHistoryMotion()] {
            let v = try makeDrawnHistory(), r = try XCTUnwrap(v.layer), b = targets(v, root: r, presented: false)
            let removed = try XCTUnwrap(b[5]), neighbour = try XCTUnwrap(b[4])
            CATransaction.begin(); defer { CATransaction.commit() }
            motion.begin(view: v, removing: [4, 5], targets: { self.targets($0, root: $1, presented: true) })
            XCTAssertTrue(v.runtime.applyListOps("rows", [.remove(key: .int(5), at: 4), .remove(key: .int(4), at: 3)])); v.updateNow()
            motion.end(ChatLoomHistoryMotion(slides: true, fadeOut: [4, 5]), view: v, targets: { self.targets($0, root: $1, presented: false) })
            let snaps = r.sublayers?.filter { $0.zPosition == 1 && $0.contents != nil }, old = try XCTUnwrap(snaps?.first { $0.frame == removed.frame }), other = try XCTUnwrap(snaps?.first { $0.frame == neighbour.frame })
            motion.begin(view: v, targets: { self.targets($0, root: $1, presented: true) })
            XCTAssertTrue(v.runtime.applyListOps("rows", [.insert(at: 3, record: row(5, revision: 2))])); v.updateNow()
            motion.end(arrival, view: v, targets: { self.targets($0, root: $1, presented: false) })
            XCTAssertTrue(old.superlayer == nil && other.superlayer === r)
        }

        let hidView = try makeDrawnHistory(), hidRoot = try XCTUnwrap(hidView.layer)
        try XCTUnwrap(targets(hidView, root: hidRoot, presented: false)[5]).layers.forEach { $0.isHidden = true }
        let layerCount = hidRoot.sublayers?.count
        motion.begin(view: hidView, removing: [5], targets: { self.targets($0, root: $1, presented: true) })
        XCTAssertTrue(hidView.runtime.applyListOps("rows", [.remove(key: .int(5), at: 4)])); hidView.updateNow()
        motion.end(ChatLoomHistoryMotion(slides: true, fadeOut: [5]), view: hidView, targets: { self.targets($0, root: $1, presented: false) })
        XCTAssertEqual(hidRoot.sublayers?.count, layerCount); try assertSliding(try XCTUnwrap(targets(hidView, root: hidRoot, presented: false)[4]), delta: 40)

        let root = CALayer(); root.frame = CGRect(x: 0, y: 0, width: 400, height: 400)
        let container = CALayer(); container.frame = CGRect(x: 10, y: 20, width: 380, height: 360); container.isGeometryFlipped = true; root.addSublayer(container)
        let reactions = CALayer(); reactions.frame = CGRect(x: 60, y: 140, width: 120, height: 30); container.addSublayer(reactions)
        motion.move(reactions, from: root.convert(CGRect(x: 40, y: 100, width: 120, height: 30), from: container), to: root.convert(reactions.frame, from: container), root: root)
        let moveAnim = try XCTUnwrap(reactions.animation(forKey: LoomRowMotion.positionKey) as? CABasicAnimation)
        XCTAssertTrue(moveAnim.isAdditive && (moveAnim.fromValue as? NSValue)?.pointValue == NSPoint(x: -20, y: -40))
        reactions.removeAllAnimations(); motion.move(reactions, from: reactions.frame, to: reactions.frame, root: container)
        XCTAssertNil(reactions.animation(forKey: LoomRowMotion.positionKey))

        let hoverView = try makeDrawnHistory(shareKey: 2, count: 2)
        func hoverTarget(_ id: String) throws -> Element {
            let row = try XCTUnwrap(hoverView.element(id: id))
            var found: Element? = row.style.onHover != nil ? row : nil
            row.forEachDescendant { if found == nil, $0.style.onHover != nil { found = $0 } }
            return try XCTUnwrap(found)
        }
        let noShare = try hoverTarget("m1"), share = try hoverTarget("m2")
        hoverView.runtime.perform(action: try XCTUnwrap(noShare.style.onHover), on: noShare, arguments: [.bool(true)])
        XCTAssertTrue(hoverView.runtime.value(of: "chromeHover") == .int(-1) && hoverView.runtime.flush().changed.isEmpty)
        hoverView.runtime.perform(action: try XCTUnwrap(share.style.onHover), on: share, arguments: [.bool(true)])
        XCTAssertTrue(hoverView.runtime.value(of: "chromeHover") == .int(2) && !hoverView.runtime.flush().changed.isEmpty)
        hoverView.runtime.perform(action: try XCTUnwrap(share.style.onHover), on: share, arguments: [.bool(false)])
        XCTAssertEqual(hoverView.runtime.value(of: "chromeHover"), .int(-1))
    }
}
