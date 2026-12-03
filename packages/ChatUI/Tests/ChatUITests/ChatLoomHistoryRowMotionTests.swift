import AppKit
import LoomCore
import LoomTelegram
import LoomUI
import XCTest
@testable import ChatUI
import LoomCompiler

final class ChatLoomHistoryRowMotionTests: XCTestCase {
    private func row(_ id: Int, height: Int = 40, revision: Int = 1) -> Value {
        .record(["h": .int(height), "k": .int(id), "r": .int(revision)])
    }

    private func makeDrawnHistory() throws -> LoomView {
        var directory = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 3 { directory.deleteLastPathComponent() }
        let url = directory.appendingPathComponent("Sources/ChatUI/Loom/chat.history.list.drawn.loomb")
        let document = try Document(data: try LoomScreenBuild.binary(at: url, profile: .telegram))
        let libraries = LoomLibraries([LoomTelegramLibraries.chatHistoryDrawn])
        libraries.implement("chatHistoryDrawn.presentation") { args in
            guard args.count == 2, let revision = args[1].asInt else { return .null }
            if revision == 3 { return .record(["hosted": .bool(true)]) }
            return .record([
                "list": .bool(true),
                "boxes": .list([.record(["w": .int(90), "h": .int(30), "x": .int(45), "y": .int(4), "r": .int(8), "c": .string("accent")])]),
                "text": .list([.record(["text": .string("Message")])]), "tx": .int(60), "ty": .int(8),
                "time": .list([.record(["text": .string("12:00")])]), "dx": .int(120), "dy": .int(revision == 1 ? 16 : 46)
            ])
        }
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let check = Value.record(["ck": .record(["u": .string("check"), "uw": .int(16), "uh": .int(16), "w": .int(16), "h": .int(16), "x": .int(8), "y": .int(10)])])
        let state: [String: Value] = ["rows": .list((1 ... 5).map { row($0) }), "ix": .record(["4": check])]
        let view = LoomView(document: document, context: context, initialState: state,
                            frame: NSRect(x: 0, y: 0, width: 300, height: 120), trust: .app, startsSources: false)
        view.structuralAnimation = 0
        view.renderMargins = (0, 0)
        view.updateNow()
        return view
    }

    private func targets(_ view: LoomView, root: CALayer, presented: Bool) -> [AnyHashable: ChatLoomHistoryRowMotion.Target] {
        var result: [AnyHashable: ChatLoomHistoryRowMotion.Target] = [:]
        for id in 1 ... 6 {
            guard let element = view.element(id: "m\(id)") else { continue }
            result[AnyHashable(id)] = ChatLoomHistoryRowMotion.drawnTarget(of: element, view: view, root: root, presented: presented)
        }
        return result
    }

    private func assertSliding(_ target: ChatLoomHistoryRowMotion.Target, delta: CGFloat, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertTrue(target.isLayerless, file: file, line: line)
        XCTAssertGreaterThanOrEqual(target.layers.count, 2, file: file, line: line)
        for layer in target.layers {
            let animation = try XCTUnwrap(layer.animation(forKey: ChatLoomHistoryRowMotion.positionKey) as? CABasicAnimation, file: file, line: line)
            XCTAssertTrue(animation.isAdditive, file: file, line: line)
            XCTAssertEqual(abs(try XCTUnwrap((animation.fromValue as? NSValue)?.pointValue.y, file: file, line: line)), delta, accuracy: 0.5, file: file, line: line)
            XCTAssertEqual(animation.duration, 0.2, file: file, line: line)
            XCTAssertEqual(animation.timingFunction, CAMediaTimingFunction(name: .easeOut), file: file, line: line)
            XCTAssertNil(layer.animation(forKey: ChatLoomHistoryRowMotion.boundsKey), file: file, line: line)
        }
    }

    func testKeyedSendSlidesEveryPaintedPartOfTheSurvivingDrawnRow() throws {
        let view = try makeDrawnHistory()
        let root = try XCTUnwrap(view.layer)
        let before = try XCTUnwrap(targets(view, root: root, presented: false)[4])
        let motion = ChatLoomHistoryRowMotion()
        var restoreDelay: TimeInterval?
        var restoreWork: (() -> Void)?
        motion.scheduleRestore = { delay, work in
            restoreDelay = delay
            restoreWork = work
        }
        motion.begin(view: view, targets: { self.targets($0, root: $1, presented: true) })
        XCTAssertTrue(view.runtime.applyListOps("rows", [.insert(at: 5, record: row(6))]))
        view.updateNow()
        motion.end(ChatLoomHistoryMotion(fadeIn: [6], enterOffset: [3: 40, 4: 40, 5: 40, 6: 40]), view: view,
                   targets: { self.targets($0, root: $1, presented: false) })

        let afterTargets = targets(view, root: root, presented: false)
        let leaving = try XCTUnwrap(afterTargets[3])
        XCTAssertLessThanOrEqual(leaving.frame.maxY, 0.5)
        XCTAssertNotNil(leaving.layers.first?.animation(forKey: ChatLoomHistoryRowMotion.positionKey))
        XCTAssertEqual(view.renderMargins.create, 0)
        let after = try XCTUnwrap(afterTargets[4])
        XCTAssertEqual(after.frame.minY, before.frame.minY - 40, accuracy: 0.5)
        XCTAssertEqual(after.layers.map(ObjectIdentifier.init), before.layers.map(ObjectIdentifier.init))
        try assertSliding(after, delta: 40)
        let inserted = try XCTUnwrap(targets(view, root: root, presented: false)[6])
        XCTAssertTrue(inserted.layers.allSatisfy { $0.animation(forKey: ChatLoomHistoryRowMotion.enterKey) != nil })

        XCTAssertTrue(view.runtime.applyListOps("rows", [.update(key: .int(6), record: row(6, revision: 3), at: 5)]))
        view.updateNow()
        var hostedForFlight = false
        view.element(id: "m6")?.forEachDescendant { element in
            if element.kind == .media, element.style.image == "chathistory:6" { hostedForFlight = true }
        }
        XCTAssertTrue(hostedForFlight)
        let surviving = try XCTUnwrap(targets(view, root: root, presented: false)[4])
        XCTAssertEqual(surviving.layers.map(ObjectIdentifier.init), after.layers.map(ObjectIdentifier.init))
        try assertSliding(surviving, delta: 40)

        XCTAssertEqual(restoreDelay, ChatLoomHistoryRowMotion.duration)
        XCTAssertEqual(view.renderMargins.keep, 120)
        try XCTUnwrap(restoreWork)()
        XCTAssertEqual(view.renderMargins.keep, 0)
    }

    func testAnAnchoredMotionLeavesRowsThatKeptTheirPlaceAroundTheHeldRow() throws {
        let view = try makeDrawnHistory()
        let root = try XCTUnwrap(view.layer)
        let motion = ChatLoomHistoryRowMotion()
        motion.scheduleRestore = { _, _ in }
        motion.begin(view: view, targets: { self.targets($0, root: $1, presented: true) })
        XCTAssertTrue(view.runtime.applyListOps("rows", [.insert(at: 5, record: row(6))]))
        view.updateNow()
        var change = ChatLoomHistoryMotion(slides: true, fadeIn: [6])
        change.anchor = AnyHashable(4)
        motion.end(change, view: view, targets: { self.targets($0, root: $1, presented: false) })

        let after = targets(view, root: root, presented: false)
        for id in [4, 5] {
            let target = try XCTUnwrap(after[id])
            XCTAssertFalse(target.layers.isEmpty)
            XCTAssertTrue(target.layers.allSatisfy { $0.animation(forKey: ChatLoomHistoryRowMotion.positionKey) == nil })
        }
        let inserted = try XCTUnwrap(after[6])
        XCTAssertTrue(inserted.layers.allSatisfy { $0.animation(forKey: ChatLoomHistoryRowMotion.positionKey) == nil && $0.animation(forKey: ChatLoomHistoryRowMotion.enterKey) == nil })
        XCTAssertTrue(inserted.layers.contains { !($0.animationKeys() ?? []).isEmpty })
    }

    func testRowsThatKeepTheirPlaceDoNotSlideByTheGlideOfTheirContent() throws {
        let view = try makeDrawnHistory()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 120), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderFrontRegardless()
        defer { window.close() }
        let root = try XCTUnwrap(view.layer)
        let scroll = try XCTUnwrap(view.firstScroll())
        let content = try XCTUnwrap(view.scrollContentLayers(of: scroll).first)
        let glide = CABasicAnimation(keyPath: "position")
        glide.fromValue = NSValue(point: CGPoint(x: 0, y: -900))
        glide.toValue = NSValue(point: CGPoint(x: 0, y: -900))
        glide.isAdditive = true
        glide.duration = 600
        glide.fillMode = .both
        glide.isRemovedOnCompletion = false
        content.add(glide, forKey: LoomView.glideAnimationKey)
        CATransaction.flush()
        let motion = ChatLoomHistoryRowMotion()
        motion.scheduleRestore = { _, _ in }
        motion.begin(view: view, targets: { self.targets($0, root: $1, presented: true) })
        XCTAssertTrue(view.runtime.applyListOps("rows", [.update(key: .int(2), record: row(2, revision: 2), at: 1)]))
        view.updateNow()
        motion.end(ChatLoomHistoryMotion(slides: true), view: view, targets: { self.targets($0, root: $1, presented: false) })

        let after = targets(view, root: root, presented: false)
        XCTAssertFalse(after.isEmpty)
        for target in after.values {
            XCTAssertTrue(target.layers.allSatisfy { $0.animation(forKey: ChatLoomHistoryRowMotion.positionKey) == nil }, "the glide moves the content, not the rows inside it")
        }
    }

    func testDrawnResizeSlidesTheNeighbourAboveTheBottomAnchor() throws {
        let view = try makeDrawnHistory()
        let root = try XCTUnwrap(view.layer)
        let motion = ChatLoomHistoryRowMotion()
        let before = targets(view, root: root, presented: false)
        motion.begin(view: view, targets: { self.targets($0, root: $1, presented: true) })
        XCTAssertTrue(view.runtime.applyListOps("rows", [.update(key: .int(5), record: row(5, height: 70, revision: 2), at: 4)]))
        view.updateNow()
        motion.end(ChatLoomHistoryMotion(slides: true, resizes: true), view: view,
                   targets: { self.targets($0, root: $1, presented: false) })

        let after = targets(view, root: root, presented: false)
        XCTAssertEqual(after[5]?.frame.maxY, before[5]?.frame.maxY)
        let edited = try XCTUnwrap(after[5]?.layers.first)
        let slide = try XCTUnwrap(edited.animation(forKey: ChatLoomHistoryRowMotion.positionKey) as? CABasicAnimation)
        XCTAssertEqual(abs(try XCTUnwrap((slide.fromValue as? NSValue)?.pointValue.y)), 30, accuracy: 0.5)
        try assertSliding(try XCTUnwrap(after[4]), delta: 30)
    }

    func testHiddenDrawnDeletionSlidesItsNeighbourWithoutCreatingAFadeGhost() throws {
        let view = try makeDrawnHistory()
        let root = try XCTUnwrap(view.layer)
        let before = targets(view, root: root, presented: false)
        let removed = try XCTUnwrap(before[5])
        removed.layers.forEach { $0.isHidden = true }
        let rootLayerCount = root.sublayers?.count
        let motion = ChatLoomHistoryRowMotion()
        motion.begin(view: view, removing: [5], targets: { self.targets($0, root: $1, presented: true) })
        XCTAssertTrue(view.runtime.applyListOps("rows", [.remove(key: .int(5), at: 4)]))
        view.updateNow()
        motion.end(ChatLoomHistoryMotion(slides: true, fadeOut: [5]), view: view,
                   targets: { self.targets($0, root: $1, presented: false) })

        let after = targets(view, root: root, presented: false)
        XCTAssertNil(after[5])
        XCTAssertEqual(root.sublayers?.count, rootLayerCount)
        try assertSliding(try XCTUnwrap(after[4]), delta: 40)
    }

    func testAReactionsContainerMovingInsideItsRowSlidesFromItsOwnOldFrameOnBothAxes() throws {
        let root = CALayer()
        root.frame = CGRect(x: 0, y: 0, width: 400, height: 400)
        let container = CALayer()
        container.frame = CGRect(x: 10, y: 20, width: 380, height: 360)
        container.isGeometryFlipped = true
        root.addSublayer(container)
        let reactions = CALayer()
        reactions.frame = CGRect(x: 60, y: 140, width: 120, height: 30)
        container.addSublayer(reactions)
        let old = root.convert(CGRect(x: 40, y: 100, width: 120, height: 30), from: container)
        let new = root.convert(reactions.frame, from: container)
        ChatLoomHistoryRowMotion.move(reactions, from: old, to: new, root: root)
        let animation = try XCTUnwrap(reactions.animation(forKey: ChatLoomHistoryRowMotion.positionKey) as? CABasicAnimation)
        XCTAssertTrue(animation.isAdditive)
        XCTAssertEqual((animation.fromValue as? NSValue)?.pointValue, NSPoint(x: -20, y: -40))
        XCTAssertEqual(animation.duration, ChatLoomHistoryRowMotion.duration)
        XCTAssertEqual(animation.timingFunction, CAMediaTimingFunction(name: .easeOut))
    }

    func testAnArrivalHeldAtTheBottomSlidesInFromBelowWithTheFollowGlide() throws {
        let view = try makeDrawnHistory()
        view.renderMargins = (0, 240)
        XCTAssertTrue(view.runtime.applyListOps("rows", (6 ... 30).map { .insert(at: $0 - 1, record: row($0)) }))
        view.updateNow()
        view.structuralAnimation = 0.2
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 300, height: 120), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderFrontRegardless()
        defer { window.close() }
        CATransaction.flush()
        let scroll = try XCTUnwrap(view.firstScroll())
        let content = try XCTUnwrap(view.scrollContentLayers(of: scroll).first)
        func slide() -> CGFloat? {
            let keys = (content.animationKeys() ?? []).filter { $0.hasPrefix("loom.scroll.") }
            guard let newest = keys.max(by: { Int($0.dropFirst("loom.scroll.".count)) ?? 0 < Int($1.dropFirst("loom.scroll.".count)) ?? 0 }) else { return nil }
            return ((content.animation(forKey: newest) as? CABasicAnimation)?.fromValue as? NSValue)?.pointValue.y
        }
        XCTAssertEqual(scroll.scrollOffset.y, scroll.maxScrollOffset, accuracy: 0.5)
        let before = scroll.scrollOffset.y
        let held = try XCTUnwrap(view.scrollPosition())
        let motion = ChatLoomHistoryRowMotion()
        motion.scheduleRestore = { _, _ in }
        CATransaction.begin()
        motion.begin(view: view, targets: { self.targets($0, root: $1, presented: true) })
        view.setScrollPosition(held, updateImmediately: false)
        view.structuralAnimation = 0
        XCTAssertTrue(view.runtime.applyListOps("rows", [.insert(at: 30, record: row(31))]))
        view.updateNow()
        view.structuralAnimation = 0.2
        view.setScrollPosition(nil)
        XCTAssertEqual(scroll.scrollOffset.y, before, accuracy: 0.5, "the history stays where it was while the arrival waits below the viewport")
        var change = ChatLoomHistoryMotion(slides: true, fadeIn: [31])
        change.follows = true
        change.anchor = held.key.asInt.map { AnyHashable($0) }
        motion.end(change, view: view, targets: { view, root in
            view.element(id: "m31").flatMap { ChatLoomHistoryRowMotion.drawnTarget(of: $0, view: view, root: root, presented: false) }.map { [AnyHashable(31): $0] } ?? [:]
        })
        view.scroll(scroll, toOffset: scroll.maxScrollOffset, animated: true, duration: ChatLoomHistoryRowMotion.duration, timingFunction: CAMediaTimingFunction(name: .easeOut))
        CATransaction.commit()
        XCTAssertEqual(scroll.scrollOffset.y, before + 40, accuracy: 0.5)
        XCTAssertEqual(try XCTUnwrap(slide()), 40, accuracy: 0.5, "the content starts the glide where the history was shown, so the arrival comes in from below")
        view.updateNow()
        let remaining = try XCTUnwrap(slide(), "an update during the glide keeps the slide")
        XCTAssertGreaterThan(remaining, 1)
        XCTAssertLessThanOrEqual(remaining, 40.5)
    }

    func testAContainerThatStaysInPlaceGetsNoMove() {
        let root = CALayer()
        root.frame = CGRect(x: 0, y: 0, width: 400, height: 400)
        let reactions = CALayer()
        reactions.frame = CGRect(x: 60, y: 140, width: 120, height: 30)
        root.addSublayer(reactions)
        ChatLoomHistoryRowMotion.move(reactions, from: reactions.frame, to: reactions.frame, root: root)
        XCTAssertNil(reactions.animation(forKey: ChatLoomHistoryRowMotion.positionKey))
    }
}
