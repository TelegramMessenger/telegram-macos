import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import XCTest

final class ChatHeaderPanelContentFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "VerticalParticleListControl: a 2 x 30 clip at (22, 5) with the unselected list image (text colour at 0.2) and the selected particle, both moved by the legacy spring (mass 3, stiffness 1000, damping 500, 0.5 s played in 0.4 s) only when the pinned message changes animated",
        "Pinned thumbnail: a 30 x 30 Loom image at (8, 4) of the preview container with 2 pt corners, 15 pt for round videos",
        "Copy protection keeps the preview drawn and hides it from captures (CaptureProtectedMask on the legacy accessory view)",
        "Promo (ChatSponsoredModel, modern ChatAccessoryView): a 38 pt box centred in the 36 pt content at x 20 (y -1), accent at 0.1 with 5 pt corners, the 3 pt bar on its leading edge, header at (8, 2), message under it",
        "Bot ad text: the message text at (20, 10 + ad header + 4 + author + 4), wrapping at the measured width, not interactive",
        "Bot ad photo: a 40 x 40 Loom image with 5 pt drawn corners clipped to 4 pt at (width - 60, centred), with the radial progress (black at 0.6, white) while remote or fetching; a click fetches or cancels like ChatInteractiveContentView",
        "Hosted content (a record with drawn false): the hosted Media elements stay in place",
        "Bot task chats keep the neural activity player as a Loom Media element 7 pt from the trailing edge",
    ]

    private final class Calls {
        var taps: [String] = []
    }

    private func run(_ body: String, panel: Value, width: CGFloat = 380, height: CGFloat = 40) throws -> (LoomRuntime, Calls) {
        let calls = Calls()
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = """
        import chatHeader
        import "./chat.header.part.panelcontent.loom"

        meta background = "clear"
        meta widthState = "width"

        state width = 380
        state panel = ["drawn": false] from chatHeader.panel()

        ZStack(alignment: .topLeading) {
            \(body)
        }.frame(width: width, height: \(Int(height)))
        """
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("chatHeader.panel") { _, _, push in
            push(panel)
            return {}
        }
        observeChatHeaderActions(in: libraries) { action, arguments in calls.taps.append(chatHeaderActionDescription(action, arguments)) }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: LoomModules.fileResolver(root: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom")))
        let runtime = LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
        runtime.activateSources()
        runtime.set("width", .double(Double(width)))
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.layout(runtime.root, in: CGSize(width: width, height: height))
        return (runtime, calls)
    }

    private func images(_ root: Element) -> [Element] {
        var found: [Element] = []
        root.forEachDescendant { if $0.kind == .image { found.append($0) } }
        return found
    }

    private func media(_ name: String, in root: Element) -> Element? {
        var found: Element?
        root.forEachDescendant { if found == nil, $0.kind == .media, $0.style.image == name { found = $0 } }
        return found
    }

    private func element(_ id: String, in root: Element) -> Element? {
        var found: Element?
        root.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
        return found
    }

    private func texts(_ root: Element) -> [Element] {
        var found: [Element] = []
        root.forEachDescendant { if $0.kind == .text { found.append($0) } }
        return found
    }

    private func pinned(drawn: Bool, protect: Bool = false, tasks: Bool = false, items: [Value] = [], selected: Int = 5) -> Value {
        let particles: Value = .record(["list": .string("list"), "listH": .double(138), "dot": .string("dot"), "dotH": .double(12),
                                        "count": .int(10), "index": .int(selected), "animated": .bool(true)])
        return .record([
            "totalCount": .int(10), "scale": .double(2), "protect": .bool(protect), "tasks": .bool(tasks), "items": .list(items),
            "previewWidth": .double(310), "particles": drawn ? particles : .null,
        ])
    }

    private func item(round: Bool = false) -> Value {
        .record(LoomRecord([
            "key": .string("1"), "height": .double(38), "leaving": .null, "entering": .bool(false),
            "header": .list([.record(["text": .string("Pinned Message"), "size": .double(13), "weight": .string("medium")])]),
            "headerHeight": .double(16),
            "message": .list([.record(["text": .string("Photo"), "size": .double(13)])]),
            "messageHeight": .double(16), "mediaInset": .double(36), "hasMedia": .bool(true),
            "thumbImage": .string("media:pinned.1"), "thumbRound": .bool(round),
            "poll": .string(""), "hasPoll": .bool(false), "pollW": .double(0), "pollH": .double(0),
        ]))
    }

    func testDrawnParticlesReplaceTheHostedList() throws {
        let positions: [(Int, CGFloat, CGFloat)] = [(0, -108, 18), (5, -47, 9), (9, 0, 0)]
        for (index, listY, dotY) in positions {
            let (runtime, _) = try run("PinnedContent(p: panel, width: width, ns: \"\")", panel: pinned(drawn: true, selected: index))
            XCTAssertNil(media("pinned:particles", in: runtime.root), legacyBehaviors[0])
            let list = try XCTUnwrap(images(runtime.root).first { $0.style.image == "list" })
            let dot = try XCTUnwrap(images(runtime.root).first { $0.style.image == "dot" })
            XCTAssertEqual(list.frame.size, CGSize(width: 2, height: 138), legacyBehaviors[0])
            XCTAssertEqual(list.style.offsetY, listY, legacyBehaviors[0])
            XCTAssertEqual(dot.frame.size, CGSize(width: 2, height: 12), legacyBehaviors[0])
            XCTAssertEqual(dot.style.offsetY, dotY, legacyBehaviors[0])
            let clip = try XCTUnwrap(list.parent)
            XCTAssertEqual(clip.frame, CGRect(x: 22, y: 5, width: 2, height: 30), legacyBehaviors[0])
        }
    }

    func testDrawnThumbnailIsALoomImage() throws {
        let (runtime, _) = try run("PinnedContent(p: panel, width: width, ns: \"\")", panel: pinned(drawn: true, items: [item()]))
        let thumb = try XCTUnwrap(images(runtime.root).first { $0.style.image == "media:pinned.1" })
        XCTAssertEqual(thumb.frame, CGRect(x: 8, y: 4, width: 30, height: 30), legacyBehaviors[1])
        XCTAssertEqual(thumb.style.cornerRadius, 2, legacyBehaviors[1])
        XCTAssertNil(media("pinned:content", in: runtime.root), legacyBehaviors[1])
        let (round, _) = try run("PinnedContent(p: panel, width: width, ns: \"\")", panel: pinned(drawn: true, items: [item(round: true)]))
        let roundThumb = try XCTUnwrap(images(round.root).first { $0.style.image == "media:pinned.1" })
        XCTAssertEqual(roundThumb.style.cornerRadius, 15, legacyBehaviors[1])
    }

    func testCopyProtectionKeepsThePreviewDrawn() throws {
        let (runtime, _) = try run("PinnedContent(p: panel, width: width, ns: \"\")", panel: pinned(drawn: true, protect: true, items: [item()]))
        XCTAssertNil(media("pinned:content", in: runtime.root), legacyBehaviors[2])
        XCTAssertEqual(texts(runtime.root).count, 2, legacyBehaviors[2])
    }

    func testSwitchOffKeepsHostedMedia() throws {
        let (runtime, _) = try run("PinnedContent(p: panel, width: width, ns: \"\")", panel: pinned(drawn: false, tasks: true))
        XCTAssertEqual(try XCTUnwrap(media("pinned:particles", in: runtime.root)).frame, CGRect(x: 22, y: 5, width: 2, height: 30), legacyBehaviors[6])
        XCTAssertNotNil(media("pinned:content", in: runtime.root), legacyBehaviors[6])
        XCTAssertEqual(try XCTUnwrap(media("pinned:tasks", in: runtime.root)).frame.minX, 380 - 7 - 34, legacyBehaviors[7])
    }

    func testPromoBoxMatchesTheModernAccessory() throws {
        let panel: Value = .record(LoomRecord([
            "drawn": .bool(true), "boxW": .double(310), "boxH": .double(38), "boxY": .double(-1), "bg": .string("#2481CC1A"), "line": .string("line"),
            "header": .list([.record(["text": .string("Proxy Sponsor"), "size": .double(13), "weight": .string("medium")])]), "headerX": .double(8), "headerY": .double(2), "headerW": .double(296),
            "message": .list([.record(["text": .string("This channel is shown by your proxy server."), "size": .double(13)])]), "messageX": .double(8), "messageY": .double(18), "messageW": .double(296),
        ]))
        let (runtime, _) = try run("PromoContent(p: panel, width: width, ns: \"\")", panel: panel, height: 36)
        XCTAssertNil(media("promo:content", in: runtime.root), legacyBehaviors[3])
        let line = try XCTUnwrap(images(runtime.root).first { $0.style.image == "line" })
        XCTAssertEqual(line.frame.size, CGSize(width: 3, height: 38), legacyBehaviors[3])
        let box = try XCTUnwrap(line.parent)
        XCTAssertEqual(box.frame.size, CGSize(width: 310, height: 38), legacyBehaviors[3])
        XCTAssertEqual(box.style.offsetY, -1, legacyBehaviors[3])
        let lines = texts(runtime.root)
        XCTAssertEqual(lines.map { $0.frame.minX }, [8, 8], legacyBehaviors[3])
        XCTAssertEqual(lines.map { $0.frame.minY }, [2, 18], legacyBehaviors[3])
        let host = try XCTUnwrap(box.parent)
        XCTAssertEqual(host.frame, CGRect(x: 20, y: 0, width: 310, height: 36), legacyBehaviors[3])
        let (off, _) = try run("PromoContent(p: panel, width: width, ns: \"\")", panel: .record(["drawn": .bool(false)]), height: 36)
        XCTAssertEqual(try XCTUnwrap(media("promo:content", in: off.root)).frame, CGRect(x: 20, y: 0, width: 310, height: 36), legacyBehaviors[6])
    }

    private func botAd(drawn: Bool, photo: String = "", status: String = "none") -> Value {
        .record(LoomRecord([
            "drawn": .bool(drawn), "adHeight": .double(16), "headerHeight": .double(16), "textWidth": .double(300), "textHeight": .double(16), "textConstrainedWidth": .double(340),
            "text": .list([.record(["text": .string("Try the new bot"), "size": .double(13)])]),
            "photo": .string(photo), "photoStatus": .record(["kind": .string(status), "fraction": .double(0.5)]), "photoStatusIsUpdate": .bool(false),
        ]))
    }

    func testBotAdTextAndPhotoAreDrawn() throws {
        let body = "BotAdText(p: panel, ns: \"\")\n    BotAdMedia(p: panel, width: width, ns: \"\")"
        let (runtime, calls) = try run(body, panel: botAd(drawn: true, photo: "media:botad.1", status: "fetching"), height: 76)
        XCTAssertNil(media("ad:text", in: runtime.root), legacyBehaviors[4])
        let text = try XCTUnwrap(texts(runtime.root).first)
        XCTAssertEqual(text.frame.minX, 20, legacyBehaviors[4])
        XCTAssertEqual(text.frame.minY, 50, legacyBehaviors[4])
        XCTAssertNil(media("ad:media", in: runtime.root), legacyBehaviors[5])
        let photo = try XCTUnwrap(images(runtime.root).first { $0.style.image == "media:botad.1" })
        XCTAssertEqual(photo.frame.size, CGSize(width: 40, height: 40), legacyBehaviors[5])
        let control = try XCTUnwrap(element("media", in: runtime.root))
        XCTAssertEqual(control.frame, CGRect(x: 380 - 60, y: 18, width: 40, height: 40), legacyBehaviors[5])
        var progress: Element?
        runtime.root.forEachDescendant { if progress == nil, $0.kind == .radialProgress { progress = $0 } }
        XCTAssertEqual(progress?.style.text, "fetching", legacyBehaviors[5])
        XCTAssertEqual(progress?.style.progress, 0.5, legacyBehaviors[5])
        runtime.perform(action: try XCTUnwrap(control.style.onTap), on: control)
        _ = runtime.flush()
        XCTAssertEqual(calls.taps, ["openBotAdMedia"], legacyBehaviors[5])
    }

    func testBotAdSwitchOffAndVideoStayHosted() throws {
        let body = "BotAdText(p: panel, ns: \"\")\n    BotAdMedia(p: panel, width: width, ns: \"\")"
        let (off, _) = try run(body, panel: botAd(drawn: false), height: 76)
        XCTAssertEqual(try XCTUnwrap(media("ad:text", in: off.root)).frame, CGRect(x: 20, y: 50, width: 300, height: 16), legacyBehaviors[6])
        XCTAssertEqual(try XCTUnwrap(media("ad:media", in: off.root)).frame, CGRect(x: 320, y: 18, width: 40, height: 40), legacyBehaviors[6])
        let (video, _) = try run(body, panel: botAd(drawn: true), height: 76)
        XCTAssertNotNil(media("ad:media", in: video.root), legacyBehaviors[5])
        XCTAssertNil(media("ad:text", in: video.root), legacyBehaviors[4])
    }
}
