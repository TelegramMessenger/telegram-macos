import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomTelegram
@testable import LoomUI

final class ChatListForumSwitchLayerTests: XCTestCase {
    private final class Avatars: LoomImageSource {
        let image: CGImage = {
            let c = CGContext(data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
            c.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
            c.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
            return c.makeImage()!
        }()
        func handles(_ name: String) -> Bool { name.hasPrefix("peer:") }
        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            update(image, false)
            return nil
        }
    }

    private func chat(_ n: Int, hidden: Bool, badge: String = "") -> Value {
        let id = "cp\(n).\(n).-1"
        return .record([
            "id": .string(id), "kind": .string("chat"), "peerId": .string(id), "avatar": .string("peer:" + id),
            "title": .string("Chat \(n)"), "titleColor": .string("text"), "secret": .bool(false), "mark": .string(""),
            "status": .string(""), "statusWidth": .int(16), "muted": .bool(false), "pinned": .bool(false),
            "date": .string("09:30"), "state": .string(""), "sender": .list([]),
            "text": .list([.record(["text": .string("Hello")])]), "typing": .string(""),
            "badge": .string(badge), "badgeMuted": .bool(false), "mention": .bool(false), "reaction": .bool(false),
            "assistant": .bool(false), "online": .bool(n == 2), "compact": .bool(hidden), "label": .string("Chat"),
            "ring": .string(""), "storyTap": .bool(false), "canDrop": .bool(true), "miniApp": .bool(false), "tags": .list([]),
            "swipeLeading": .list([]), "swipeTrailing": .list([.record(["id": .string("pin"), "title": .string("Pin")])]),
            "gram": .bool(false), "poll": .bool(false), "archived": .bool(false), "call": .bool(false), "star": .bool(false), "community": .bool(false), "timer": .string(""), "live": .bool(false), "liveTop": .double(0), "monoforum": .bool(false),
            "topic": .string(""), "senderMax": .double(0), "topicMax": .double(0), "topics": .bool(false), "forum": .bool(false), "stack": .bool(false), "hidden": .bool(hidden),
            "topicIcon": .string(""), "closed": .bool(false), "inset": .double(70), "canMove": .bool(false),
            "iconSize": .double(30), "iconY": .double(15), "next": .string(""),
        ])
    }

    private var push: ((Value) -> Void)?
    private let ids = [1, 2, 3, 4]

    private func rows(hidden: Bool) -> Value {
        .record(["head": .list([]), "pinned": .list([]), "rest": .list(ids.map { chat($0, hidden: hidden, badge: $0 == 4 ? "2" : "") })])
    }

    private func opacities(_ view: LoomView) -> [String] {
        var out: [String] = []
        view.runtime.root.forEachDescendant { e in
            guard e.kind == .image, e.style.image.hasPrefix("peer:") || e.style.image.hasPrefix("icon.chatListOnline") else { return }
            guard var layer = e.renderObject as? CALayer else { return }
            var chain: CALayer? = layer
            while let l = chain, l !== view.layer {
                let keys = (l.animationKeys() ?? []).filter { key in
                    guard let a = l.animation(forKey: key) else { return false }
                    if let b = a as? CABasicAnimation { return b.keyPath == "opacity" }
                    if let g = a as? CAAnimationGroup { return g.animations?.contains { ($0 as? CABasicAnimation)?.keyPath == "opacity" } == true }
                    if let k = a as? CAKeyframeAnimation { return k.keyPath == "opacity" }
                    return false
                }
                if l.opacity < 0.999 || (l.presentation()?.opacity ?? 1) < 0.999 || !keys.isEmpty { out.append("\(e.style.image) \(type(of: l)) opacity \(l.opacity) \(keys)") }
                layer = l
                chain = l.superlayer
            }
        }
        return out
    }

    func testForumSwitchNeverFadesTheAvatars() throws {
        try checkForumSwitch(layerBacked: false)
        try checkForumSwitch(layerBacked: true)
    }

    private func checkForumSwitch(layerBacked: Bool) throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let url = root.appendingPathComponent("ChatListUI/Sources/ChatListUI/Loom/chatlist.list.loom")
        let source = try String(contentsOf: url, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("chatList.rows") { [weak self] _, _, update in
            self?.push = update
            update(self?.rows(hidden: false) ?? .null)
            return {}
        }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app,
                                                     modules: LoomScreenBuild.moduleFiles(root: url.deletingLastPathComponent())).encoded())
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let view = LoomView(document: doc, context: context, frame: NSRect(x: 0, y: 0, width: 380, height: 700))
        if layerBacked { view.preferLayerBackedListRendering() }
        let avatars = Avatars()
        view.images = avatars
        view.trust = .app
        view.structuralAnimation = 0.2
        let window = NSWindow(contentRect: NSRect(x: -12000, y: -12000, width: 380, height: 700), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.updateNow()
        CATransaction.flush()
        var onlineDot: Element?
        view.runtime.root.forEachDescendant { e in
            if e.kind == .image, e.style.image == "icon.chatListOnline" { onlineDot = e }
        }
        let dot = try XCTUnwrap(onlineDot)
        let dotLayer = layerBacked ? try XCTUnwrap(dot.renderObject as? ImageLayer) : nil
        func strip(_ l: CALayer) {
            l.removeAllAnimations()
            l.sublayers?.forEach(strip)
        }
        func step(_ label: String, _ change: () -> Void) {
            if let l = view.layer { strip(l) }
            change()
            view.updateNow()
            CATransaction.flush()
            XCTAssertEqual(opacities(view), [], label)
            if let dotLayer { XCTAssertTrue(dot.renderObject === dotLayer, label) }
            var shown = 0
            view.runtime.root.forEachDescendant { e in
                if e.kind == .image, e.style.image.hasPrefix("peer:"), e.renderObject is ImageLayer { shown += 1 }
            }
            XCTAssertEqual(shown, ids.count, label)
        }
        for collapse in [true, false, true] {
            step("\(collapse) start") {
                view.runtime.set("hideAnimated", .bool(false))
                view.runtime.set("hideFlip", .bool(!collapse))
                view.runtime.set("hideProgress", .double(collapse ? 1 : 0))
                push?(rows(hidden: collapse))
            }
            step("\(collapse) fade") {
                view.runtime.set("hideAnimated", .bool(true))
                view.runtime.set("hideProgress", .double(collapse ? 0 : 1))
            }
            step("\(collapse) settle") {
                view.runtime.set("hideAnimated", .bool(false))
                view.runtime.set("hideFlip", .bool(false))
                view.runtime.set("hideProgress", .double(-1))
            }
        }
        window.close()
    }
}
