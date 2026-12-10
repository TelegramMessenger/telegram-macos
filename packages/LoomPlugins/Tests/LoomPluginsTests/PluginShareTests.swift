import AppKit
import ImageIO
import Loom3D
import LoomCore
import LoomStore
import LoomUI
import XCTest
@testable import LoomPlugins

final class PluginShareTests: XCTestCase {
    private typealias JSON = [String: Any]

    private let source = """
    import plugin
    state context = [:]
    state shot = "none"
    state sent = "none"
    on snap(target, scale) {
        let handle = await plugin.snapshot(target, scale)
        shot = handle == nil ? "nil" : handle
    }
    on share(image, text, url) {
        let ok = await plugin.share(["image": image, "text": text, "url": url])
        sent = ok ? "yes" : "no"
    }
    on invite(text, peer) {
        let ok = await plugin.share(["text": text, "peer": peer])
        sent = ok ? "yes" : "no"
    }
    VStack(spacing: 0) {
        Text("Farm").id("title")
        Text("Tile").frame(width: 100, height: 50).id("tile")
    }.fillWidth().fillHeight()
    """

    private func files(grants: [String] = ["share"], engine: String = "1.8.0", source: String? = nil) throws -> [String: Data] {
        let manifest: JSON = [
            "format": 1, "id": "org.example.share", "name": "Farm", "version": "1.0.0", "author": "Tests",
            "minimumEngineVersion": engine, "documents": ["main": "documents/main.loom"],
            "permissions": grants.map { ["id": $0, "required": false, "reason": "Share a picture of the farm"] },
            "extensions": [["id": "settings", "point": "settings", "document": "main", "title": "Farm"]]
        ]
        return ["plugin.json": try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys),
                "documents/main.loom": Data((source ?? self.source).utf8)]
    }

    private func scratch() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("loom-plugin-share-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    private func waitFor(_ condition: () -> Bool) -> Bool {
        let deadline = Date(timeIntervalSinceNow: 5)
        while !condition(), Date() < deadline { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02)) }
        return condition()
    }

    private func open(size: CGSize = CGSize(width: 600, height: 400), source: String? = nil, grants: [String] = ["share"],
                      visible: @escaping (LoomPluginPeer) -> Bool = { _ in true }) throws -> (LoomPluginRuntime, LoomPluginSession, LoomView) {
        _ = NSApplication.shared
        let package = try LoomPluginPackage(files: files(grants: grants, source: source))
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        try registry.install(registry.prepare(package), consent: Set(grants))
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: visible)
        let item = try XCTUnwrap(runtime.contributions(LoomPluginPoint.settings).first)
        let session = try runtime.open(item, context: .settings)
        let view = try XCTUnwrap(session.makeView(theme: .light, frame: CGRect(origin: .zero, size: size)))
        addTeardownBlock { _ = runtime; session.cancel() }
        return (runtime, session, view)
    }

    private func snap(_ view: LoomView, _ target: Value = .null, scale: Value = .int(2)) -> String? {
        view.runtime.set("shot", .string("pending"))
        view.handle("snap", [target, scale])
        guard waitFor({ view.runtime.value(of: "shot") != .string("pending") }) else { return nil }
        guard case let .string(handle)? = view.runtime.value(of: "shot"), handle != "nil" else { return nil }
        return handle
    }

    private func share(_ view: LoomView, image: String?, text: String = "Join my farm", url: String = "https://t.me/farm_bot?start=ref_1",
                       directInput: Bool = true) {
        view.runtime.set("sent", .string("pending"))
        view.handle("share", [image.map(Value.string) ?? .null, .string(text), .string(url)], directInput: directInput)
    }

    private func outcome(_ view: LoomView) -> String? {
        guard waitFor({ view.runtime.value(of: "sent") != .string("pending") }) else { return "pending" }
        return view.runtime.value(of: "sent")?.asString
    }

    private func pixelSize(_ png: Data) -> CGSize? {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        return CGSize(width: image.width, height: image.height)
    }

    func testSnapshotAndShareNeedTheShareGrantAndEngineOneEight() throws {
        XCTAssertThrowsError(try LoomPluginPackage(files: files(grants: []))) {
            XCTAssertEqual($0 as? LoomPluginError, .denied("Declare share to call plugin.snapshot"))
        }
        let declared = try LoomPluginPackage(files: files())
        XCTAssertEqual(LoomPluginEngine.required(declared), LoomPluginEngine.characters)
        XCTAssertNoThrow(try LoomPluginEngine.check(declared))
        let old = try LoomPluginPackage(files: files(engine: "1.7.0"))
        XCTAssertThrowsError(try LoomPluginEngine.check(old)) { error in
            let text = error.localizedDescription
            XCTAssertTrue(text.contains("the share permission (1.8.0)"), text)
            XCTAssertTrue(text.contains("plugin.snapshot in main (1.8.0)"), text)
        }
        let grantOnly = try LoomPluginPackage(files: files(engine: "1.7.0", source: "state context = [:]\nText(\"x\")"))
        XCTAssertEqual(LoomPluginEngine.required(grantOnly), LoomPluginEngine.characters)
    }

    func testReviewCountsTheShareGrantAsUsedAndRatesIt() throws {
        let package = try LoomPluginPackage(files: files(grants: ["share", "chats.read"]))
        let done = expectation(description: "review")
        LoomPluginReview.analyze(package) { review in
            XCTAssertFalse(review.unused.contains("share"))
            XCTAssertEqual(review.assessment(for: ["share"]).findings.first { $0.key == "Share" }?.severity, .low)
            XCTAssertEqual(review.assessment(for: ["share", "chats.read"]).findings.first { $0.key == "ReadShare" }?.severity, .moderate)
            XCTAssertFalse(review.assessment(for: ["share", "chats.read"]).findings.contains { $0.key == "PrivateData" })
            XCTAssertFalse(review.assessment(for: []).findings.contains { $0.key == "Share" || $0.key == "ReadShare" })
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
    }

    func testShareContentIsValidatedBeforeAnySheet() throws {
        let item = LoomPluginSnapshot(handle: "snapshot-1", pluginID: "a.b", digest: "d", png: Data([1]),
                                      preview: try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()),
                                      created: 0)
        func parse(_ fields: [String: Value]) -> LoomPluginShareRequest? {
            LoomPluginShareRequest(.record(LoomRecord(fields)), pluginName: "Farm", snapshot: { $0 == item.handle ? item : nil },
                                   peer: { $0.id != "peer:0:7" })
        }
        let full = try XCTUnwrap(parse(["image": .string("snapshot-1"), "text": .string("  Join my farm\n"), "url": .string("https://t.me/farm_bot?start=ref_1")]))
        XCTAssertEqual(full.image, Data([1]))
        XCTAssertNotNil(full.preview)
        XCTAssertEqual(full.caption, "Join my farm\nhttps://t.me/farm_bot?start=ref_1")
        XCTAssertEqual(parse(["text": .string("Hi"), "image": .null])?.caption, "Hi")
        XCTAssertNil(parse(["text": .string("Hi"), "image": .null])?.image)
        XCTAssertEqual(parse(["url": .string("https://example.com/a")])?.caption, "https://example.com/a")
        XCTAssertNotNil(parse(["image": .string("snapshot-1")]))
        XCTAssertNil(parse([:]), "nothing to share")
        XCTAssertNil(parse(["text": .string("   ")]))
        XCTAssertNil(parse(["text": .string("Hi"), "chat": .string("1")]), "unknown keys are refused")
        XCTAssertNil(parse(["image": .string("snapshot-2"), "text": .string("Hi")]), "a missing or expired handle is refused")
        XCTAssertNil(parse(["image": .int(1)]))
        XCTAssertNil(parse(["text": .string("Hi"), "url": .string("http://example.com")]), "only https links")
        XCTAssertNil(parse(["text": .string("Hi"), "url": .string("tg://resolve?domain=durov")]))
        XCTAssertNil(parse(["text": .string("Hi"), "url": .string("https://user:pw@example.com")]))
        XCTAssertNil(parse(["text": .string("a\u{7}b")]), "control characters are refused")
        XCTAssertNil(parse(["text": .string(String(repeating: "a", count: LoomPluginLimits.shareTextBytes + 1))]))
        XCTAssertNil(parse(["url": .string("https://example.com/" + String(repeating: "a", count: LoomPluginLimits.shareURLBytes))]))
        XCTAssertNil(full.peer)
        XCTAssertEqual(parse(["text": .string("Hi"), "peer": .string("peer:0:42")])?.peer, LoomPluginPeer("peer:0:42"))
        XCTAssertEqual(parse(["text": .string("Hi"), "peer": .string("peer:2:1000000000")])?.peer?.id, "peer:2:1000000000")
        XCTAssertNil(parse(["peer": .string("peer:0:42")]), "a peer alone is nothing to share")
        for invalid: Value in [.string("peer:0:7"), .string("42"), .string("peer:3:42"), .string("peer:0:042"), .string("peer:0:-1"),
                               .string("peer:0:0"), .string(" peer:0:42"), .string("peer:0:42:1"), .string("peer:0:" + String(repeating: "9", count: 40)),
                               .string(""), .int(42), .null, .list([.string("peer:0:42")])] {
            let request = parse(["text": .string("Hi"), "peer": invalid])
            XCTAssertEqual(request?.caption, "Hi", "an unusable peer never fails the share: \(invalid)")
            XCTAssertNil(request?.peer, "\(invalid)")
        }
    }

    func testSnapshotStoreKeepsTheNewestPerPluginAndExpires() throws {
        let preview = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        let store = LoomPluginSnapshotStore()
        XCTAssertTrue(store.admits(plugin: "a.b", now: 10))
        store.begin(plugin: "a.b", now: 10)
        XCTAssertFalse(store.admits(plugin: "a.b", now: 20), "one capture at a time")
        store.end(plugin: "a.b")
        XCTAssertFalse(store.admits(plugin: "a.b", now: 10.5), "one a second")
        XCTAssertTrue(store.admits(plugin: "a.b", now: 11))
        XCTAssertTrue(store.admits(plugin: "c.d", now: 10.5))
        let first = store.insert(Data([1]), preview: preview, plugin: "a.b", digest: "d", now: 10)
        let second = store.insert(Data([2]), preview: preview, plugin: "a.b", digest: "d", now: 11)
        let third = store.insert(Data([3]), preview: preview, plugin: "a.b", digest: "d", now: 12)
        XCTAssertNil(store.item(first, plugin: "a.b", digest: "d", now: 12), "only the newest two are kept")
        XCTAssertEqual(store.item(second, plugin: "a.b", digest: "d", now: 12)?.png, Data([2]))
        XCTAssertEqual(store.item(third, plugin: "a.b", digest: "d", now: 12)?.png, Data([3]))
        XCTAssertNil(store.item(third, plugin: "c.d", digest: "d", now: 12), "another plugin can't use the handle")
        XCTAssertNil(store.item(third, plugin: "a.b", digest: "other", now: 12), "an updated plugin can't use the handle")
        XCTAssertNotNil(store.item(third, plugin: "a.b", digest: "d", now: 12 + LoomPluginLimits.snapshotLifetime))
        XCTAssertNil(store.item(third, plugin: "a.b", digest: "d", now: 13 + LoomPluginLimits.snapshotLifetime))
        for index in 0..<(LoomPluginLimits.snapshots + 2) {
            _ = store.insert(Data([UInt8(index)]), preview: preview, plugin: "p\(index).x", digest: "d", now: 1000)
        }
        XCTAssertEqual(store.items.count, LoomPluginLimits.snapshots)
        store.remove(plugin: "p\(LoomPluginLimits.snapshots + 1).x")
        XCTAssertEqual(store.items.count, LoomPluginLimits.snapshots - 1)
    }

    func testSnapshotRendersTheOwnViewWithinTheSizeLimitAndSharesIt() throws {
        let (runtime, session, view) = try open(size: CGSize(width: 3000, height: 1000))
        var requests: [LoomPluginShareRequest] = []
        var complete: ((Bool) -> Void)?
        runtime.shareAction = { record, request, done in
            XCTAssertEqual(record.manifest.id, session.id)
            requests.append(request)
            complete = done
        }
        let handle = try XCTUnwrap(snap(view))
        XCTAssertTrue(handle.hasPrefix("snapshot-"))
        XCTAssertNil(snap(view), "one snapshot a second")
        let stored = try XCTUnwrap(runtime.snapshots.items.first)
        XCTAssertEqual(pixelSize(stored.png), CGSize(width: 2048, height: 682), "the long side is capped at 2048 px")
        XCTAssertEqual(stored.preview.width, LoomPluginLimits.snapshotPreviewDimension)

        share(view, image: handle)
        XCTAssertEqual(requests.count, 1)
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.image, stored.png)
        XCTAssertEqual(request.pluginName, "Farm")
        XCTAssertEqual(request.caption, "Join my farm\nhttps://t.me/farm_bot?start=ref_1")
        XCTAssertEqual(view.runtime.value(of: "sent"), .string("pending"), "the plugin waits for the user")
        complete?(true)
        XCTAssertEqual(outcome(view), "yes")
        XCTAssertTrue(runtime.registry.journal(session.id).contains { $0.operation == "plugin.share" && $0.allowed })
    }

    func testSnapshotOfAnElementIsCroppedToIt() throws {
        let (runtime, _, view) = try open()
        XCTAssertNil(snap(view, .string("missing")))
        runtime.uptime = { ProcessInfo.processInfo.systemUptime + 10 }
        _ = try XCTUnwrap(snap(view, .string("tile"), scale: .int(2)))
        let stored = try XCTUnwrap(runtime.snapshots.items.last)
        XCTAssertEqual(pixelSize(stored.png), CGSize(width: 200, height: 100))
        runtime.uptime = { ProcessInfo.processInfo.systemUptime + 20 }
        _ = try XCTUnwrap(snap(view, .string("tile"), scale: .int(9)))
        XCTAssertEqual(pixelSize(try XCTUnwrap(runtime.snapshots.items.last).png), CGSize(width: 300, height: 150), "scale is at most 3")
    }

    func testShareNeedsAFreshUserActionAndCoolsDownAfterCancel() throws {
        let (runtime, _, view) = try open()
        var calls = 0
        var complete: ((Bool) -> Void)?
        runtime.shareAction = { _, _, done in
            calls += 1
            complete = done
        }
        var clock = ProcessInfo.processInfo.systemUptime
        runtime.uptime = { clock }

        share(view, image: nil, directInput: false)
        XCTAssertEqual(outcome(view), "no", "no click or key press yet")
        XCTAssertEqual(calls, 0)

        share(view, image: nil)
        XCTAssertEqual(calls, 1)
        view.runtime.set("sent", .string("pending"))
        view.handle("share", [.null, .string("Again"), .string("")])
        XCTAssertEqual(outcome(view), "no", "one sheet per user action")
        XCTAssertEqual(calls, 1)
        complete?(false)

        share(view, image: nil)
        XCTAssertEqual(outcome(view), "no", "a cancel holds the next sheet back")
        XCTAssertEqual(calls, 1)

        clock += LoomPluginLimits.shareCancelCooldown
        share(view, image: "snapshot-unknown")
        XCTAssertEqual(outcome(view), "no", "an unknown handle is refused without a sheet")
        XCTAssertEqual(calls, 1)

        share(view, image: nil)
        XCTAssertEqual(calls, 2)
        complete?(true)
        XCTAssertEqual(outcome(view), "yes")
    }

    private func invite(_ view: LoomView, peer: Value) {
        view.runtime.set("sent", .string("pending"))
        view.handle("invite", [.string("Join my farm"), peer], directInput: true)
    }

    func testShareCarriesAVisiblePeerOnlyWithAReadGrant() throws {
        var requests: [LoomPluginShareRequest] = []
        let (runtime, _, view) = try open(grants: ["share", "chats.read"], visible: { $0.id != "peer:0:9" })
        var complete: ((Bool) -> Void)?
        runtime.shareAction = { _, request, done in
            requests.append(request)
            complete = done
        }
        var clock = ProcessInfo.processInfo.systemUptime
        runtime.uptime = { clock }

        invite(view, peer: .string("peer:0:42"))
        XCTAssertEqual(requests.last?.peer?.id, "peer:0:42")
        XCTAssertEqual(requests.last?.caption, "Join my farm")
        complete?(true)
        XCTAssertEqual(outcome(view), "yes")

        invite(view, peer: .string("peer:0:9"))
        XCTAssertEqual(requests.count, 2, "a hidden chat still opens the sheet")
        XCTAssertNil(requests.last?.peer, "but nobody is selected")
        complete?(false)
        XCTAssertEqual(outcome(view), "no")

        invite(view, peer: .string("peer:0:42"))
        XCTAssertEqual(outcome(view), "no", "the cancel cooldown still applies with a peer")
        XCTAssertEqual(requests.count, 2)

        clock += LoomPluginLimits.shareCancelCooldown
        invite(view, peer: .string("nobody"))
        XCTAssertEqual(requests.count, 3)
        XCTAssertNil(requests.last?.peer)
        complete?(true)
        XCTAssertEqual(outcome(view), "yes")

        view.runtime.set("sent", .string("pending"))
        view.handle("invite", [.string("Again"), .string("peer:0:42")], directInput: false)
        XCTAssertEqual(outcome(view), "no", "a peer doesn't lift the user action rule")
        XCTAssertEqual(requests.count, 3)
    }

    func testShareDropsThePeerWithoutAReadGrant() throws {
        var requests: [LoomPluginShareRequest] = []
        let (runtime, _, view) = try open()
        runtime.shareAction = { _, request, done in
            requests.append(request)
            done(true)
        }
        invite(view, peer: .string("peer:0:42"))
        XCTAssertEqual(outcome(view), "yes")
        XCTAssertEqual(requests.count, 1)
        XCTAssertNil(requests.first?.peer, "share alone can't preselect a chat")
    }

    func testSnapshotIncludesTheMetalScene() throws {
        Loom3D.install()
        let (runtime, _, view) = try open(size: CGSize(width: 200, height: 200), source: """
        import plugin
        state context = [:]
        state shot = "none"
        on snap(target, scale) {
            let handle = await plugin.snapshot(target, scale)
            shot = handle == nil ? "nil" : handle
        }
        Scene3D(background: "#ff0000") {
            Light(.ambient, color: "#ffffff", intensity: 1)
            Mesh(.box).size([6, 6, 6]).material(.unlit("#00ff00"))
        }.frame(width: 200, height: 200)
        """)
        view.updateNow()
        guard let scene = view.plugin(LoomScenePlugin.self), scene.stats.metal else { throw XCTSkip("Metal is unavailable") }
        _ = try XCTUnwrap(snap(view, scale: .int(1)))
        let png = try XCTUnwrap(runtime.snapshots.items.last?.png)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(png as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let color = try XCTUnwrap(NSBitmapImageRep(cgImage: image).colorAt(x: 100, y: 100)?.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(color.greenComponent, 0.8, "the scene's Metal drawing is in the picture: \(color)")
        XCTAssertLessThan(color.redComponent, 0.2, "\(color)")
    }
}
