import AppKit
import XCTest
@testable import LoomUI
import LoomCompiler
import LoomCore
import LoomTelegram

final class ChatHistoryDrawnVisualFlowTests: XCTestCase {
    private func document() throws -> Document {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 4 { packages.deleteLastPathComponent() }
        let directory = packages.appendingPathComponent("ChatUI/Sources/ChatUI/Loom")
        let file = directory.appendingPathComponent("chat.history.list.drawn")
        let source = try String(contentsOf: file.appendingPathExtension("loom"), encoding: .utf8)
        let module = try String(contentsOf: directory.appendingPathComponent("chat.history.drawn.visual.loom"), encoding: .utf8)
        XCTAssertTrue(source.contains("import \"./chat.history.drawn.visual.loom\""))
        XCTAssertTrue(source.contains("b.vm"))
        for field in ["c.img", "c.ps", "c.sp", "c.pin", "c.still", "b.pill", "b.bd", "b.cells", "Media(c.player.s)", "backdrop(material: \"window\""] {
            XCTAssertTrue(module.contains(field), field)
        }
        let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app,
                                                modules: LoomModules.fileResolver(root: directory))
        XCTAssertEqual(compiled.encoded(), try LoomScreenBuild.binary(at: file.appendingPathExtension("loomb"), profile: .telegram))
        return compiled
    }

    private func span(_ part: String) -> Value {
        .list([.record(["host": .string("scope/3.1.\(part)"), "gen": .int(5), "text": .string(part)])])
    }

    private func cell(_ name: String, x: Int, progress: String = "", spoiler: Bool = false, pin: Bool = false,
                      width: Int = 120, height: Int = 90, radius: Int = 0, key: String? = nil,
                      copyProtected: Bool = false, protectedSource: String? = nil) -> Value {
        .record([
            "x": .int(x), "y": .int(4), "w": .int(width), "h": .int(height), "img": .string(name), "k": key.map(Value.string) ?? .null,
            "ix": .int(0), "iy": .int(0), "iw": .int(width), "ih": .int(height), "pc": .bool(copyProtected), "sp": .bool(spoiler),
            "protectedImage": protectedSource.map(Value.string) ?? .null,
            "pin": pin ? .record(["n": .string("pin"), "w": .int(20), "h": .int(30), "x": .int(50), "y": .int(30)]) : .null,
            "ps": .string(progress), "pp": .double(0.4), "pd": .int(40), "px": .int(40), "py": .int(25), "pb": .string("#00000099"),
            "tl": .int(radius), "tr": .int(radius), "bl": .int(radius), "br": .int(radius)
        ])
    }

    private func visual(cells: [Value], pill: Bool, blur: Bool = true, backdrop: Bool = true) -> Value {
        .record([
            "vm": .bool(true), "kind": .string("photo"),
            "bd": backdrop ? .record(["assetScale": .double(2), "direct": .bool(false), "fill": .string("fill"), "fm": .string("stretch"),
                                      "h": .int(98), "mask": .string("mask"), "slice": .string("slice 16 21 15 16"),
                                      "w": .int(250), "x": .int(31), "y": .int(2)]) : .null,
            "boxes": .list([]), "cells": .list(cells),
            "pill": pill ? .record(["x": .int(200), "y": .int(70), "w": .int(44), "h": .int(18), "r": .int(9), "blur": .bool(blur), "c": .string("#00000033")]) : .null,
            "parts": .list([.record(["s": span("d"), "x": .int(206), "y": .int(72)])]),
            "marks": .list([]), "media": .list([])
        ])
    }

    private func row(_ key: Int, revision: Int, height: Int = 104) -> Value {
        .record(["h": .double(Double(height)), "k": .int(key), "r": .int(revision)])
    }

    private func realized(_ payloads: [Int: Value], revision: Int) throws -> Element {
        let libraries = LoomLibraries([LoomTelegramLibraries.chatHistoryDrawn])
        libraries.implement("chatHistoryDrawn.presentation") { arguments in
            guard arguments.count == 2, arguments[0] == .int(3), let revision = arguments[1].asInt else { return .null }
            return payloads[revision] ?? .null
        }
        let runtime = LoomRuntime(document: try document(), libraries: libraries, trust: .app)
        runtime.set("rows", .list([row(3, revision: revision)]))
        _ = runtime.flush()
        let list = try XCTUnwrap(runtime.lazyForEaches.first)
        let element = try XCTUnwrap(runtime.realize(list, row: 0))
        var tagged: [Element] = []
        element.forEachDescendant { if $0.style.id.hasPrefix("m") { tagged.append($0) } }
        XCTAssertEqual(tagged.count, 1)
        return try XCTUnwrap(tagged.first)
    }

    private func descendants(_ element: Element) -> [Element] {
        var result: [Element] = []
        element.forEachDescendant { result.append($0) }
        return result
    }

    func testVisualPayloadDrawsCellsPillAndStatusInsteadOfTheHostedRow() throws {
        let row = try realized([1: visual(cells: [cell("chatvisual:s/a", x: 34, progress: "fetching")], pill: true)], revision: 1)
        let all = descendants(row)
        XCTAssertFalse(all.contains { $0.kind == .media && $0.style.image.hasPrefix("chathistory:") })
        XCTAssertEqual(all.filter { $0.kind == .image && $0.style.image == "chatvisual:s/a" }.count, 1)
        XCTAssertEqual(all.filter { $0.kind == .radialProgress }.count, 1)
        XCTAssertEqual(all.filter { $0.style.backdrop != .null }.count, 1)
        XCTAssertEqual(all.filter { $0.kind == .text }.count, 1)
        XCTAssertTrue(all.contains { $0.kind == .image && $0.style.image == "fill" })
    }

    func testProtectedVisualUsesOnlyTheDirectDisplaySurface() throws {
        let photo = "chatvisual:s/protected"
        let source = "chatprotectedimage:" + photo
        let plain = "chatvisual:s/plain"
        let legacy = "chatvisual:s/older-system"
        let row = try realized([1: visual(cells: [
            cell(photo, x: 12, copyProtected: true, protectedSource: source),
            cell(plain, x: 140),
            cell(legacy, x: 268, copyProtected: true)
        ], pill: false)], revision: 1)
        let all = descendants(row)
        XCTAssertEqual(all.filter { $0.kind == .media && $0.style.image == source && !$0.style.preventsCapture }.count, 1)
        XCTAssertFalse(all.contains { $0.style.image == photo })
        XCTAssertTrue(all.contains { $0.kind == .image && $0.style.image == plain && !$0.style.preventsCapture })
        XCTAssertTrue(all.contains { $0.kind == .image && $0.style.image == legacy && $0.style.preventsCapture })
    }

    func testKeyedPortraitUpdateKeepsItsClipAndTheUnreadLabel() throws {
        _ = NSApplication.shared
        let unread: Value = .record(["svc": .bool(true), "kind": .string("unread"), "layers": .list([
            .record(["t": .string("fill"), "k": .string("fill"), "x": .int(10), "y": .int(6), "w": .int(480),
                     "h": .int(20), "r": .int(10), "c": .string("#223040")]),
            .record(["t": .string("text"), "k": .string("text.u"), "x": .int(200), "y": .int(8), "s": span("Unread Messages")])
        ])])
        let wide = visual(cells: [cell("chatvisual:s/wide", x: 12, width: 320, height: 80, radius: 16)], pill: false, backdrop: false)
        let portrait = visual(cells: [cell("chatvisual:s/portrait", x: 12, width: 140, height: 320, radius: 16)], pill: false, backdrop: false)
        let libraries = LoomLibraries([LoomTelegramLibraries.chatHistoryDrawn])
        libraries.implement("chatHistoryDrawn.presentation") { arguments in
            guard arguments.count == 2 else { return .null }
            switch (arguments[0], arguments[1]) {
            case (.int(2), .int(1)): return unread
            case (.int(3), .int(1)): return wide
            case (.int(3), .int(2)): return portrait
            default: return .null
            }
        }
        var context = LoomUIContext(theme: .dark, localize: { $0 })
        context.libraries = libraries
        let view = LoomView(document: try document(), context: context,
                            initialState: ["rows": .list([row(2, revision: 1, height: 32), row(3, revision: 1, height: 88)])],
                            frame: CGRect(x: 0, y: 0, width: 500, height: 400), trust: .app)
        let oldPhoto = try XCTUnwrap(view.element(id: "m3"))
        XCTAssertEqual(oldPhoto.frame.height, 88)
        XCTAssertTrue(view.runtime.applyListOps("rows", [.update(key: .int(3), record: row(3, revision: 2, height: 328), at: 1)]))
        view.updateNow()

        let photo = try XCTUnwrap(view.element(id: "m3"))
        XCTAssertEqual(photo.frame.height, 328)
        let image = try XCTUnwrap(descendants(photo).first { $0.style.image == "chatvisual:s/portrait" })
        let clip = try XCTUnwrap(image.layoutParent)
        XCTAssertEqual(clip.frame.size, CGSize(width: 140, height: 320))
        XCTAssertEqual(image.frame.size, clip.frame.size)
        XCTAssertTrue(try XCTUnwrap(clip.renderObject as? CALayer).masksToBounds)

        let separator = try XCTUnwrap(view.element(id: "m2"))
        let label = try XCTUnwrap(descendants(separator).first { $0.kind == .text })
        XCTAssertEqual(label.style.spans, span("Unread Messages"))
        XCTAssertGreaterThan(label.frame.width, 0)
        XCTAssertNotNil(label.renderObject)
    }

    func testLocalStatusDropsTheProgressAndASolidPillHasNoBackdrop() throws {
        let row = try realized([2: visual(cells: [cell("chatvisual:s/a", x: 34)], pill: true, blur: false)], revision: 2)
        let all = descendants(row)
        XCTAssertTrue(all.filter { $0.kind == .radialProgress }.isEmpty)
        XCTAssertTrue(all.filter { $0.style.backdrop != .null }.isEmpty)
    }

    func testListStillKeepsItsKeyAndReleasesThePreviousRenderSize() throws {
        final class Images: LoomImageSource {
            var loads: [String: CGSize] = [:]
            var cancelled = Set<String>()

            func handles(_ name: String) -> Bool { name.hasPrefix("chatvisual:") }
            func contentIdentity(_ name: String) -> String { "still" }

            func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
                loads[name] = size
                return LoomImageRequest { [weak self] in self?.cancelled.insert(name) }
            }
        }

        func still(_ name: String, width: Int) -> Value {
            let record: Value = .record(["still": .bool(true), "img": .string(name), "k": "still", "x": 10, "y": 4, "w": .int(width), "h": 90])
            return visual(cells: [record], pill: false, backdrop: false)
        }

        _ = NSApplication.shared
        let images = Images()
        let initial = "chatvisual:s/128x90"
        let resized = "chatvisual:s/240x90"
        let payloads = [1: still(initial, width: 128), 2: still(resized, width: 240)]
        let libraries = LoomLibraries([LoomTelegramLibraries.chatHistoryDrawn])
        libraries.implement("chatHistoryDrawn.presentation") { args in payloads[args.last?.asInt ?? 0] ?? .null }
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let view = LoomView(document: try document(), context: context,
                            initialState: ["rows": .list([row(3, revision: 1)])],
                            frame: CGRect(x: 0, y: 0, width: 480, height: 420), images: images, trust: .app)
        view.updateNow()
        func photo(_ id: String) -> Element? {
            view.element(id: "m3").flatMap { descendants($0).first { $0.kind == .image && $0.style.image == id } }
        }

        let original = try XCTUnwrap(photo(initial))
        XCTAssertEqual(images.loads[initial], CGSize(width: 128, height: 90))
        view.runtime.set("rows", .list([row(3, revision: 2)]))
        view.updateNow()
        XCTAssertTrue(photo(resized) === original)
        XCTAssertEqual(images.loads[resized], CGSize(width: 240, height: 90))
        XCTAssertTrue(images.cancelled.contains(initial))
        view.runtime.set("rows", .list([]))
        view.updateNow()
        XCTAssertNil(photo(resized))
        XCTAssertTrue(images.cancelled.contains(resized))
    }

    func testListAlbumStillsKeepTheirKeysThroughResizeAndADownloadOverlay() throws {
        final class Images: LoomImageSource {
            var loads: [String: CGSize] = [:]
            var cancelled = Set<String>()

            func handles(_ name: String) -> Bool { name.hasPrefix("chatvisual:") }
            func contentIdentity(_ name: String) -> String { String(name.split(separator: "/").dropLast().joined(separator: "/")) }

            func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
                loads[name] = size
                return LoomImageRequest { [weak self] in self?.cancelled.insert(name) }
            }
        }

        func still(_ id: String, x: Int, width: Int) -> Value {
            .record(["still": .bool(true), "img": .string("chatvisual:s/\(id)/\(width)x90"), "k": .string("chatvisual:s/\(id)"),
                     "x": .int(x), "y": .int(4), "w": .int(width), "h": 90])
        }

        func overlay(_ id: String, x: Int, width: Int) -> Value {
            cell("chatvisual:s/\(id)/\(width)x90", x: x, progress: "fetching", width: width, key: "chatvisual:s/\(id)")
        }

        _ = NSApplication.shared
        let images = Images()
        let narrow = visual(cells: [still("a", x: 10, width: 120), still("b", x: 132, width: 120), still("c", x: 254, width: 120)], pill: false, backdrop: false)
        let wide = visual(cells: [still("a", x: 10, width: 140), overlay("b", x: 152, width: 140), still("c", x: 294, width: 140)], pill: false, backdrop: false)
        let payloads = [1: narrow, 2: wide]
        let libraries = LoomLibraries([LoomTelegramLibraries.chatHistoryDrawn])
        libraries.implement("chatHistoryDrawn.presentation") { args in payloads[args.last?.asInt ?? 0] ?? .null }
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let view = LoomView(document: try document(), context: context,
                            initialState: ["rows": .list([row(3, revision: 1)])],
                            frame: CGRect(x: 0, y: 0, width: 480, height: 420), images: images, trust: .app)
        view.updateNow()
        func photos() -> [Element] {
            view.element(id: "m3").map { descendants($0).filter { $0.kind == .image && $0.style.image.hasPrefix("chatvisual:") } } ?? []
        }

        let first = photos()
        XCTAssertEqual(first.map(\.style.image), ["chatvisual:s/a/120x90", "chatvisual:s/b/120x90", "chatvisual:s/c/120x90"])
        XCTAssertTrue(first.allSatisfy { images.loads[$0.style.image] == CGSize(width: 120, height: 90) })
        XCTAssertTrue(view.element(id: "m3").map { descendants($0).filter { $0.kind == .radialProgress }.isEmpty } ?? false)

        view.runtime.set("rows", .list([row(3, revision: 2)]))
        view.updateNow()
        let second = photos()
        XCTAssertEqual(second.map(\.style.image), ["chatvisual:s/a/140x90", "chatvisual:s/b/140x90", "chatvisual:s/c/140x90"])
        guard first.count == 3, second.count == 3 else { return XCTFail("album tiles \(first.count) -> \(second.count)") }
        XCTAssertTrue(second[0] === first[0])
        XCTAssertTrue(second[2] === first[2])
        XCTAssertEqual(images.loads["chatvisual:s/a/140x90"], CGSize(width: 140, height: 90))
        XCTAssertEqual(images.loads["chatvisual:s/c/140x90"], CGSize(width: 140, height: 90))
        XCTAssertTrue(images.cancelled.isSuperset(of: ["chatvisual:s/a/120x90", "chatvisual:s/c/120x90"]))
        XCTAssertEqual(view.element(id: "m3").map { descendants($0).filter { $0.kind == .radialProgress }.count }, 1)
    }

    private final class SendImages: LoomImageSource {
        var held: [String: (CGImage?, Bool) -> Void] = [:]
        let uploaded = SendImages.image(0.8)
        let decoded = SendImages.image(0.3)

        static func image(_ gray: CGFloat) -> CGImage {
            let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            context.setFillColor(CGColor(gray: gray, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
            return context.makeImage()!
        }

        func handles(_ name: String) -> Bool { name.hasPrefix("chatvisual:") }

        func contentIdentity(_ name: String) -> String {
            name.split(separator: "/", omittingEmptySubsequences: false).filter { !$0.hasPrefix("~") && !$0.contains("x") }.joined(separator: "/")
        }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            if name.contains("~local") {
                update(uploaded, false)
                return nil
            }
            held[name] = update
            return LoomImageRequest {}
        }
    }

    private func sendView(_ images: SendImages, _ payloads: [Int: Value]) throws -> LoomView {
        _ = NSApplication.shared
        let libraries = LoomLibraries([LoomTelegramLibraries.chatHistoryDrawn])
        libraries.implement("chatHistoryDrawn.presentation") { args in payloads[args.last?.asInt ?? 0] ?? .null }
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let view = LoomView(document: try document(), context: context, initialState: ["rows": .list([row(3, revision: 1, height: 190)])],
                            frame: CGRect(x: 0, y: 0, width: 480, height: 420), images: images, trust: .app)
        view.updateNow()
        return view
    }

    private func sentPhoto(_ view: LoomView) -> Element? {
        view.element(id: "m3").flatMap { descendants($0).first { $0.kind == .image && $0.style.image.hasPrefix("chatvisual:") } }
    }

    func testASentPhotoKeepsItsCellAndImageUntilTheCloudCopyDecodes() throws {
        let images = SendImages()
        let local = "chatvisual:s/77.0/~local/~7_123/240.0x180.0/c/f"
        let cloud = "chatvisual:s/77.0/~cloud/~0_456/240.0x180.0/c/f"
        let view = try sendView(images, [
            1: visual(cells: [cell(local, x: 34, progress: "fetching", width: 240, height: 180, key: images.contentIdentity(local))], pill: true),
            2: visual(cells: [cell(cloud, x: 34, width: 240, height: 180, key: images.contentIdentity(cloud))], pill: true)
        ])
        let uploading = try XCTUnwrap(sentPhoto(view))
        let layer = try XCTUnwrap(uploading.renderObject as? CALayer)
        let shown = try XCTUnwrap(layer.contents as AnyObject?)
        XCTAssertEqual(view.element(id: "m3").map { descendants($0).filter { $0.kind == .radialProgress }.count }, 1)

        view.runtime.set("rows", .list([row(3, revision: 2, height: 190)]))
        view.updateNow()
        let sent = try XCTUnwrap(sentPhoto(view))
        XCTAssertTrue(sent === uploading)
        XCTAssertEqual(sent.style.image, cloud)
        XCTAssertTrue(sent.renderObject as? CALayer === layer)
        XCTAssertTrue(layer.contents as AnyObject? === shown, "the uploaded picture stays until the cloud copy decodes")
        XCTAssertEqual(view.element(id: "m3").map { descendants($0).filter { $0.kind == .radialProgress }.count }, 0)

        try XCTUnwrap(images.held[cloud])(images.decoded, false)
        XCTAssertNotNil(layer.contents)
        XCTAssertFalse(layer.contents as AnyObject? === shown)
    }

    func testAListPhotoThatLosesItsUploadRingWhenSentKeepsItsImageAsAStill() throws {
        let images = SendImages()
        let local = "chatvisual:s/78.0/~local/~7_124/240.0x180.0/c/f"
        let cloud = "chatvisual:s/78.0/~cloud/~0_457/240.0x180.0/c/f"
        let still: Value = .record(["still": .bool(true), "img": .string(cloud), "k": .string(images.contentIdentity(cloud)),
                                    "x": .int(34), "y": .int(4), "w": .int(240), "h": .int(180)])
        let view = try sendView(images, [
            1: visual(cells: [cell(local, x: 34, progress: "fetching", width: 240, height: 180, key: images.contentIdentity(local))], pill: false, backdrop: false),
            2: visual(cells: [still], pill: false, backdrop: false)
        ])
        let uploading = try XCTUnwrap(sentPhoto(view))
        XCTAssertNotNil((uploading.renderObject as? CALayer)?.contents)

        view.runtime.set("rows", .list([row(3, revision: 2, height: 190)]))
        view.updateNow()
        let sent = try XCTUnwrap(sentPhoto(view))
        XCTAssertEqual(sent.style.image, cloud)
        let layer = try XCTUnwrap(sent.renderObject as? CALayer)
        XCTAssertNotNil(layer.contents, "the still takes the uploaded picture until the cloud copy decodes")

        try XCTUnwrap(images.held[cloud])(images.decoded, false)
        XCTAssertNotNil(layer.contents)
        XCTAssertTrue(ImageLayer.handoff.isEmpty)
    }

    func testAlbumWithoutBubbleDrawsEveryCellAndNoBackdrop() throws {
        let cells = [cell("chatvisual:s/a", x: 34, progress: "remote"), cell("chatvisual:s/b", x: 156), cell("chatvisual:s/c", x: 278, progress: "fetching")]
        let row = try realized([4: visual(cells: cells, pill: true, backdrop: false)], revision: 4)
        let all = descendants(row)
        XCTAssertEqual(Set(all.filter { $0.kind == .image }.map(\.style.image)), ["chatvisual:s/a", "chatvisual:s/b", "chatvisual:s/c"])
        XCTAssertEqual(all.filter { $0.kind == .radialProgress }.count, 2)
    }

    func testSpoilerAndMapPinCells() throws {
        let row = try realized([5: visual(cells: [cell("chatvisual:s/a/spoiler", x: 34, spoiler: true), cell("chatvisual:s/map", x: 156, pin: true)], pill: false)], revision: 5)
        let all = descendants(row)
        XCTAssertEqual(all.filter { $0.style.particles != .null }.count, 1)
        XCTAssertTrue(all.contains { $0.kind == .image && $0.style.image == "pin" })
        XCTAssertTrue(all.filter { $0.style.backdrop != .null }.isEmpty)
    }

    func testASpoilerCellCoversItsImageWithABlurredCopyThatFadesOutWithTheParticles() throws {
        guard case var .record(spoiler) = cell("chatvisual:s/a/spoiler", x: 34, spoiler: true) else { return XCTFail() }
        spoiler["k"] = .string("chatvisual:s/a")
        let row = try realized([6: visual(cells: [.record(spoiler)], pill: false)], revision: 6)
        let all = descendants(row)
        let blurred = all.filter { $0.kind == .image && $0.style.image == "chatvisual:s/a/spoiler" }
        XCTAssertEqual(blurred.count, 2)
        XCTAssertEqual(blurred.last?.style.transition, "fade/0.2|fade/0.2")
        XCTAssertEqual(blurred.last?.style.animation, 0)
        let particles = try XCTUnwrap(all.first { $0.style.particles != .null })
        XCTAssertEqual(particles.style.transition, "fade/0.2|fade/0.2")
        XCTAssertEqual(particles.style.animation, 0)
    }

    func testVideoCellPutsPillAccessoryAndProgressAfterThePlayer() throws {
        var video = cell("chatvisual:s/v", x: 34)
        if case var .record(record) = video {
            record["player"] = .record(["s": .string("chatvideo:s/v"), "x": .int(0), "y": .int(10), "w": .int(120), "h": .int(70)])
            record["acc"] = .record(["x": .int(8), "y": .int(8), "w": .int(60), "h": .int(36), "r": .int(8), "blur": .bool(false), "c": .string("#00000099"),
                                     "di": .null, "dx": .int(0), "dy": .int(0), "dw": .int(0), "dh": .int(0),
                                     "ring": .bool(true), "rx": .int(6), "ry": .int(6), "rp": .double(0.3), "cancel": .string(""),
                                     "bf": .bool(true), "bx": .int(43), "by": .int(13)])
            record["sens"] = .record(["x": .int(10), "y": .int(30), "w": .int(100), "h": .int(30), "n": .string("sensitive"),
                                      "ix": .int(10), "iy": .int(7), "iw": .int(16), "ih": .int(16)])
            video = .record(record)
        }
        let row = try realized([7: visual(cells: [video], pill: true)], revision: 7)
        let all = descendants(row)
        let player = try XCTUnwrap(all.firstIndex { $0.kind == .media && $0.style.image == "chatvideo:s/v" })
        let ring = try XCTUnwrap(all.firstIndex { $0.kind == .radialProgress })
        XCTAssertLessThan(player, ring)
        XCTAssertTrue(all.contains { $0.kind == .infiniteProgress })
        XCTAssertTrue(all.contains { $0.kind == .image && $0.style.image == "sensitive" })
        XCTAssertEqual(all.filter { $0.style.backdrop != .null }.count, 2)
    }

    func testPaidPlatesTimersAndLive() throws {
        var preview = cell("chatvisual:s/p", x: 34, spoiler: true)
        if case var .record(record) = preview {
            record["live"] = .record(["s": .string("chatlive:s/l"), "x": .int(0), "y": .int(0), "w": .int(120), "h": .int(90)])
            record["tm"] = .record(["x": .int(40), "y": .int(25), "w": .int(40), "bg": .string("#00000099"), "fg": .string("#ffffffff"),
                                    "bw": .int(0), "lw": .int(17), "pw": .int(17), "po": .double(11.5), "f": .double(0.5), "d": .int(1)])
            preview = .record(record)
        }
        guard case var .record(payload) = visual(cells: [preview], pill: false) else { return XCTFail() }
        payload["plates"] = .list([
            .record(["x": .int(60), "y": .int(40), "w": .int(90), "h": .int(30), "r": .int(15), "ultra": .bool(true), "c": .string("#00000000")]),
            .record(["x": .int(150), "y": .int(10), "w": .int(60), "h": .int(18), "r": .int(9), "ultra": .bool(false), "c": .string("#00000033")])
        ])
        payload["timers"] = .list([.record(["x": .int(200), "y": .int(100), "w": .int(25), "bg": .string("#00000000"), "fg": .string("#000000ff"),
                                            "bw": .int(2), "lw": .double(7.5), "pw": .double(7.5), "po": .double(8.75), "f": .double(0.3), "d": .int(1)])])
        let row = try realized([8: .record(payload)], revision: 8)
        let all = descendants(row)
        XCTAssertTrue(all.contains { $0.kind == .media && $0.style.image == "chatlive:s/l" })
        XCTAssertEqual(all.filter { !$0.style.pathData.isEmpty }.count, 2)
        XCTAssertEqual(all.filter { $0.style.backdrop != .null }.count, 2)
    }

    private func markupButton(_ id: String, index: Int, x: Int, y: Int, w: Int, color: String, corners: (Int, Int, Int, Int)) -> Value {
        let uneven = !(corners.0 == corners.1 && corners.0 == corners.2 && corners.0 == corners.3)
        return .record([
            "k": "markupButton", "i": .string(id), "x": .int(x), "y": .int(y), "w": .int(w), "h": 34, "c": .string(color), "t": .null,
            "a": 1, "bc": "#00000000", "bw": 0, "cv": .bool(false), "m": "stretch", "n": "", "v": 0,
            "u": .bool(uneven), "r": .int(uneven ? 0 : corners.0),
            "tl": .int(corners.0), "tr": .int(corners.1), "bl": .int(corners.2), "br": .int(corners.3),
            "textIndex": .int(index), "tx": 10, "ty": 9
        ])
    }

    func testMediaKeyboardButtonsRoundTheirOuterBottomCornersWithTheBubbleRadius() throws {
        _ = NSApplication.shared
        guard case var .record(fields) = visual(cells: [], pill: false, backdrop: false) else { return XCTFail("visual payload is not a record") }
        fields["mk"] = .list([
            markupButton("mk0_0", index: 0, x: 20, y: 10, w: 200, color: "#ff0000ff", corners: (6, 6, 6, 6)),
            markupButton("mk1_0", index: 1, x: 20, y: 48, w: 98, color: "#00ff00ff", corners: (6, 6, 12, 6)),
            markupButton("mk1_1", index: 2, x: 122, y: 48, w: 98, color: "#0000ffff", corners: (6, 6, 6, 12))
        ])
        fields["mkt"] = .list([span("a"), span("b"), span("c")])
        let payload: Value = .record(fields)
        let libraries = LoomLibraries([LoomTelegramLibraries.chatHistoryDrawn])
        libraries.implement("chatHistoryDrawn.presentation") { arguments in
            arguments.first == .int(3) ? payload : .null
        }
        var context = LoomUIContext(theme: .dark, localize: { $0 })
        context.libraries = libraries
        let frame = CGRect(x: 0, y: 0, width: 260, height: 104)
        let view = LoomView(document: try document(), context: context, initialState: ["rows": .list([row(3, revision: 1)])],
                            frame: frame, trust: .app)
        let window = NSWindow(contentRect: frame.offsetBy(dx: -14000, dy: 0), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderFront(nil)
        defer { window.close() }
        view.updateNow()
        window.displayIfNeeded()
        CATransaction.flush()

        let uniform = try XCTUnwrap(view.element(id: "mk0_0"))
        XCTAssertEqual(uniform.style.cornerRadius, 6)
        XCTAssertEqual(uniform.style.corners, .null)
        let leading = try XCTUnwrap(view.element(id: "mk1_0"))
        XCTAssertEqual(leading.style.corners, .record(["topLeading": .int(6), "topTrailing": .int(6), "bottomLeading": .int(12), "bottomTrailing": .int(6)]))
        let trailing = try XCTUnwrap(view.element(id: "mk1_1"))
        XCTAssertEqual(trailing.style.corners, .record(["topLeading": .int(6), "topTrailing": .int(6), "bottomLeading": .int(6), "bottomTrailing": .int(12)]))

        let origin = view.rect(of: try XCTUnwrap(view.element(id: "m3"))).origin
        let root = try XCTUnwrap(view.layer)
        let bitmap = try XCTUnwrap(CGContext(data: nil, width: Int(frame.width), height: Int(frame.height), bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        root.render(in: bitmap)
        let data = try XCTUnwrap(bitmap.data?.assumingMemoryBound(to: UInt8.self))
        func pixel(_ x: Int, _ y: Int) -> [Int] {
            let px = Int(origin.x) + x, py = Int(origin.y) + y
            let at = (bitmap.height - 1 - py) * bitmap.bytesPerRow + px * 4
            return (0 ..< 4).map { Int(data[at + $0]) }
        }
        func assertInk(_ x: Int, _ y: Int, channel: Int, _ label: String) {
            let p = pixel(x, y)
            XCTAssertGreaterThan(p[channel], 200, "\(label) at \(x), \(y): \(p)")
            XCTAssertGreaterThan(p[3], 200, "\(label) at \(x), \(y): \(p)")
        }
        func assertClear(_ x: Int, _ y: Int, channel: Int, _ label: String) {
            let p = pixel(x, y)
            XCTAssertLessThan(p[channel], 128, "\(label) at \(x), \(y): \(p)")
        }
        assertInk(120, 27, channel: 0, "uniform button middle")
        assertClear(20, 10, channel: 0, "uniform button top-leading corner")
        assertClear(219, 43, channel: 0, "uniform button bottom-trailing corner")
        assertInk(69, 65, channel: 1, "leading button middle")
        assertClear(20, 48, channel: 1, "leading button top-leading corner")
        assertClear(22, 79, channel: 1, "leading button outer bottom-leading corner")
        assertInk(115, 79, channel: 1, "leading button inner bottom-trailing corner")
        assertInk(171, 65, channel: 2, "trailing button middle")
        assertClear(217, 79, channel: 2, "trailing button outer bottom-trailing corner")
        assertInk(124, 79, channel: 2, "trailing button inner bottom-leading corner")
    }

    func testTextPayloadWithoutTheVisualFlagStillUsesTheTextBubble() throws {
        let text: Value = .record([
            "fill": .string("fill"), "mask": .string("mask"), "direct": .bool(false), "slice": .string("slice 16 21 15 16"),
            "assetScale": .double(2), "x": .int(31), "y": .int(3), "w": .int(109), "h": .int(41),
            "text": span("t"), "tx": .int(42), "ty": .int(9), "time": span("d"), "dx": .int(84), "dy": .int(28),
            "edit": .null, "ex": .int(0), "ey": .int(0), "state": .null, "sx": .int(0), "sy": .int(0), "sw": .int(0), "sh": .int(0),
            "read": .null, "rx": .int(0), "ry": .int(0), "rw": .int(0), "rh": .int(0), "fm": .string("stretch"),
            "boxes": .list([]), "parts": .list([]), "marks": .list([]), "media": .list([])
        ])
        let row = try realized([6: text], revision: 6)
        let all = descendants(row)
        XCTAssertTrue(all.filter { $0.kind == .radialProgress }.isEmpty)
        XCTAssertEqual(all.filter { $0.kind == .text }.count, 2)
    }
}
