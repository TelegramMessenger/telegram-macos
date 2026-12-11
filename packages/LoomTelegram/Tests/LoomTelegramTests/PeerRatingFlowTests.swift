import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class PeerRatingFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the level bar (LevelRowItem): Level N and Level N+1 (or Negative Rating) on the bar, coloured where the fill passes; the badge with a tail over the fill edge, crown or alert icon, stars and \" / next\" (accent, red for no stars); VoiceOver reads the level and the stars",
        "the pending line Peer.RatingPreview.Info.Pending_other with the pending points, only for a non-negative rating with pending points above the current stars",
        "the header: Peer.RatingPreview.Info.Header.You for the account, Peer.RatingPreview.Info.Header with the compact title for others; a negative rating shows Peer.Rating.Negative.Self with the Stars to spend or Peer.Rating.Negative.Other with the title, in red",
        "three options (gifts from Telegram, from users, refunds) with ADDED/DEDUCTED badges",
        "Understood, Return and the close button close the modal",
        "analytics screen peer_info.rating",
    ]

    private final class Stubs {
        var calls: [String] = []
    }

    private func runtime(_ stubs: Stubs, negative: Bool = false, own: Bool = true, pending: Int = 0) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let path = root.appendingPathComponent("PeerInfoUI/Sources/PeerInfoUI/Loom/peerinfo.rating.loom")
        let source = try String(contentsOf: path, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("ui.done") { args, _ in stubs.calls.append(args.isEmpty ? "done" : "unexpected result") }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["analytics"], .string("peer_info.rating"))
        XCTAssertEqual(document.meta["button"], .string("Peer.RatingPreview.Accept"))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        XCTAssertEqual(document.title, "Peer.RatingPreview.Title")
        let spans: Value = .list([.record(["text": .string("450 / 800"), "host": .string("rating"), "gen": .int(1)])])
        let badge: Value = .record([
            "progress": .double(negative ? 0.5 : 0.3),
            "caption": .record(["spans": spans, "width": .double(60), "height": .double(22)]),
            "crownWidth": .double(24),
            "x": .double(40),
            "width": .double(115.5),
        ])
        let stars = negative ? -1_250 : 450
        let rating: Value = .record([
            "own": .bool(own), "peer": .record(["user": true, "firstName": "Alice", "lastName": "Smith"]),
            "level": .int(negative ? -1 : 3), "stars": .int(stars),
            "nextLevelStars": negative ? .null : .int(800),
            "pendingStars": .int(stars + pending),
            "formattedStars": negative ? "-1250" : "450",
            "formattedNextLevelStars": negative ? .null : "800",
            "badge": badge,
        ])
        let runtime = LoomRuntime(document: document, initialState: ["rating": rating], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        _ = runtime.flush()
        var found: Element?
        runtime.root.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
        return found
    }

    func testOwnRatingWithPending() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, pending: 450)
        let level = try XCTUnwrap(element(runtime, "level"))
        XCTAssertEqual(level.style.accessibilityLabel, "Peer.RatingPreview.Level")
        XCTAssertEqual(level.style.accessibilityValue, "450 / 800")
        var texts: [String] = []
        var images: [String] = []
        var caption: Element?
        var badge: Element?
        level.forEachDescendant {
            if !$0.style.text.isEmpty { texts.append($0.style.text) }
            if !$0.style.image.isEmpty { images.append($0.style.image) }
            if $0.kind == .text, !$0.style.spans.isNull { caption = $0 }
            if $0.kind == .media, $0.style.image == "peerRating:badge" { badge = $0 }
        }
        XCTAssertEqual(texts.filter { $0 == "Peer.RatingPreview.Level" }.count, 2)
        XCTAssertEqual(texts.filter { $0 == "Peer.RatingPreview.NextLevel" }.count, 2)
        XCTAssertEqual(images, ["peerRating:badge"])
        XCTAssertEqual(try XCTUnwrap(badge).style.width, 116)
        XCTAssertEqual(badge?.style.height, 50)
        XCTAssertEqual(badge?.style.accessibilityRole, "none")
        XCTAssertEqual(try XCTUnwrap(caption).style.accessibilityRole, "none")
        XCTAssertEqual(caption?.style.spans, .list([.record(["text": .string("450 / 800"), "host": .string("rating"), "gen": .int(1)])]))
        XCTAssertEqual(element(runtime, "pending")?.style.text, "Peer.RatingPreview.Info.Pending_other")
        XCTAssertEqual(element(runtime, "header")?.style.text, "Peer.RatingPreview.Info.Header.You")
        for id in ["telegram", "users", "refunds"] { XCTAssertNotNil(element(runtime, id), id) }
    }

    func testOtherPeerWithoutPending() throws {
        let runtime = try runtime(Stubs(), own: false)
        XCTAssertNil(element(runtime, "pending"))
        XCTAssertEqual(element(runtime, "header")?.style.text, "Peer.RatingPreview.Info.Header")
    }

    func testNegativeRatingHidesPendingAndUsesNegativeHeader() throws {
        XCTAssertEqual(element(try runtime(Stubs(), negative: true, own: true, pending: 10), "header")?.style.text, "Peer.Rating.Negative.Self")
        let other = try runtime(Stubs(), negative: true, own: false, pending: 10)
        XCTAssertNil(element(other, "pending"))
        let level = try XCTUnwrap(element(other, "level"))
        XCTAssertEqual(level.style.accessibilityLabel, "PeerRating.Preview.Negative")
        var texts: [String] = []
        var images: [String] = []
        level.forEachDescendant {
            if !$0.style.text.isEmpty { texts.append($0.style.text) }
            if !$0.style.image.isEmpty { images.append($0.style.image) }
        }
        XCTAssertFalse(texts.contains("Peer.RatingPreview.Level"))
        XCTAssertEqual(texts.filter { $0 == "PeerRating.Preview.Negative" }.count, 2)
        XCTAssertEqual(images, ["peerRating:badge"])
        XCTAssertEqual(element(other, "header")?.style.text, "Peer.Rating.Negative.Other")
    }

    func testButtonReturnAndCloseFinish() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("closeButton"))
        _ = runtime.flush()
        XCTAssertEqual(stubs.calls, ["done", "done"])
    }
}
