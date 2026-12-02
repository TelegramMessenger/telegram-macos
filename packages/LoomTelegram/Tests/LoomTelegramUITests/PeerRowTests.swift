import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools
import LoomTelegram

final class PeerRowTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func makeView(_ source: String, images: LoomImageSource? = FakeImageSource()) throws -> LoomView {
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 400, height: 600), images: images)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 600), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func all(_ view: LoomView, _ match: (Element) -> Bool) -> [Element] {
        var found: [Element] = []
        view.runtime.root.forEachDescendant { if match($0) { found.append($0) } }
        return found
    }

    private func rows(_ view: LoomView) -> [Element] {
        all(view) { $0.style.id.hasPrefix("p") }
    }

    private func text(_ view: LoomView, _ value: String) -> NSRect? {
        all(view) { $0.kind == .text && $0.style.text == value }.first.map { view.rect(of: $0) }
    }

    private func mouse(_ type: NSEvent.EventType, at r: NSRect, in view: LoomView) -> NSEvent {
        let p = view.convert(NSPoint(x: r.midX, y: r.midY), to: nil)
        return NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: view.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    func testGeometryFollowsShortPeerRowItem() throws {
        let view = try makeView("""
        Screen {
            SectionGap()
            Card {
                PeerRow(id: "p1", avatar: "peer:1", title: "Alice", status: "online", statusColor: "accent")
                RowSeparator(inset: 46)
                PeerRow(id: "p2", avatar: "peer:2", title: "Bob")
                RowSeparator(inset: 42)
                PeerRow(id: "p3", avatar: "peer:3", title: "Carol", status: "last seen recently", height: 46, photo: 32)
            }
        }
        """)
        let r = rows(view).map { view.rect(of: $0) }
        XCTAssertEqual(r.count, 3)
        XCTAssertEqual(r[0].height, 49)
        XCTAssertEqual(r[1].minY - r[0].minY, 50, "50 pt pitch: the separator is the row's last point")
        XCTAssertEqual(r[2].minY - r[1].minY, 50)
        XCTAssertEqual(r[2].height, 45)
        XCTAssertEqual(r[0].minX, 20)

        let avatars = all(view) { $0.kind == .image && $0.style.image.hasPrefix("peer:") }.map { view.rect(of: $0) }
        XCTAssertEqual(avatars.count, 3)
        for (i, (photo, height)) in [(36, 50), (36, 50), (32, 46)].enumerated() {
            XCTAssertEqual(avatars[i].size, NSMakeSize(CGFloat(photo), CGFloat(photo)))
            XCTAssertEqual(avatars[i].minX - r[i].minX, 14)
            XCTAssertEqual(avatars[i].minY - r[i].minY, ((CGFloat(height) - CGFloat(photo)) / 2).rounded())
        }

        let alice = try XCTUnwrap(text(view, "Alice"))
        let online = try XCTUnwrap(text(view, "online"))
        XCTAssertEqual(alice.minX - r[0].minX, 14 + 36 + 10)
        XCTAssertEqual(online.minX, alice.minX)
        XCTAssertEqual(alice.minY - r[0].minY, (50 - 34) / 2, "title and status: (H - 34) / 2")
        XCTAssertEqual(online.minY - alice.minY, 17 + 1, "status 1 pt under the 17 pt title line")

        let bob = try XCTUnwrap(text(view, "Bob"))
        XCTAssertEqual(bob.minY - r[1].minY, ((50 - 17) / 2 as CGFloat).rounded(), "a lone title: round((H - 17) / 2)")

        let carol = try XCTUnwrap(text(view, "Carol"))
        XCTAssertEqual(carol.minX - r[2].minX, 14 + 32 + 10)
        XCTAssertEqual(carol.minY - r[2].minY, (46 - 34) / 2)

        let dividers = all(view) { $0.kind == .divider }.map { view.rect(of: $0) }
        XCTAssertEqual(dividers.count, 2)
        XCTAssertEqual(dividers[0].minX - r[0].minX, 14 + 36 + 10)
        XCTAssertEqual(dividers[0].maxX, r[0].maxX - 14)
        XCTAssertEqual(dividers[0].minY, r[0].maxY)
        XCTAssertEqual(dividers[1].minX - r[1].minX, 14 + 32 + 10)
    }

    func testTrailingValueBadgeAndCheck() throws {
        let view = try makeView("""
        Screen {
            Card {
                PeerRow(id: "p1", avatar: "peer:1", title: "Saved", value: "12.5 MB", height: 42, photo: 30)
                RowSeparator(inset: 40)
                PeerRow(id: "p2", avatar: "peer:2", title: "Picked", badge: "next", selectable: true, checked: true)
                RowSeparator(inset: 46)
                PeerRow(id: "p3", avatar: "peer:3", title: "Other", selectable: true)
            }
        }
        """)
        let r = rows(view).map { view.rect(of: $0) }
        let value = try XCTUnwrap(text(view, "12.5 MB"))
        XCTAssertEqual(value.maxX, r[0].maxX - 14, accuracy: 0.5)
        XCTAssertEqual(value.minY + value.height / 2, r[0].minY + 21, accuracy: 1.5, "the value is centred in the 42 pt row")
        let saved = try XCTUnwrap(text(view, "Saved"))
        XCTAssertLessThanOrEqual(saved.maxX, value.minX - 10)

        let picked = try XCTUnwrap(text(view, "Picked"))
        let badgeImage = try XCTUnwrap(all(view) { $0.kind == .image && $0.style.image == "next" }.first)
        let badge = view.rect(of: try XCTUnwrap(badgeImage.layoutParent))
        XCTAssertEqual(badge.minX, picked.maxX + 2, accuracy: 0.5)
        XCTAssertEqual(badge.minY, picked.minY + 1)
        XCTAssertEqual(badge.height, 16, "the mark is centred in legacy's 16 pt control")
        XCTAssertEqual(view.rect(of: badgeImage).midY, badge.midY, accuracy: 0.5)

        let checks = all(view) { $0.kind == .image && $0.style.image == "icon.peerCheck" }
        XCTAssertEqual(checks.count, 1, "only the checked row shows the check")
    }

    func testBadgesMarksAndSelectedVariants() throws {
        let view = try makeView("""
        Screen {
            Card {
                PeerRow(id: "p1", avatar: "peer:1", title: "Verified", status: "bot", badge: "icon.peerVerified", trust: "Verified")
                RowSeparator(inset: 46)
                PeerRow(id: "p2", avatar: "peer:2", title: "Status", badge: "icon.peerPremium", mark: "peerStatus:2", markWidth: 34, leftMark: "peerStatus:2:left")
                RowSeparator(inset: 46)
                PeerRow(id: "p3", avatar: "peer:3", title: "Picked", badge: "icon.peerScam", mark: "", leftMark: "peerStatus:3:left", selected: true)
                RowSeparator(inset: 46)
                PeerRow(id: "p4", avatar: "peer:4", title: "Plain", status: "online")
            }
        }
        """)
        let r = rows(view).map { view.rect(of: $0) }
        let verified = try XCTUnwrap(text(view, "Verified"))
        let verifiedBadge = try XCTUnwrap(all(view) { $0.kind == .image && $0.style.image == "icon.peerVerified" }.first?.layoutParent.map { view.rect(of: $0) })
        XCTAssertEqual(verifiedBadge.minX, verified.maxX + 2, accuracy: 0.5)
        XCTAssertEqual(verifiedBadge.minY, verified.minY + 1)

        let media = all(view) { $0.kind == .media }
        XCTAssertEqual(media.map { $0.style.image }, ["peerStatus:2:left", "peerStatus:2", "peerStatus:3:left:selected"])
        XCTAssertTrue(all(view) { $0.style.image == "icon.peerPremium" }.isEmpty, "a mark replaces the static badge")
        let status = try XCTUnwrap(text(view, "Status"))
        let left = view.rect(of: media[0]), right = view.rect(of: media[1])
        XCTAssertEqual(left.size, NSMakeSize(16, 16))
        XCTAssertEqual(left.minX - r[1].minX, 14 + 36 + 10, "legacy textInset(false) - width - 2 with the title after it")
        XCTAssertEqual(status.minX, left.maxX + 2, accuracy: 0.5)
        XCTAssertEqual(left.minY, status.minY + 1)
        XCTAssertEqual(right.size, NSMakeSize(34, 16))
        XCTAssertEqual(right.minX, status.maxX + 2, accuracy: 0.5)
        XCTAssertEqual(right.minY, status.minY + 1)

        XCTAssertEqual(all(view) { $0.kind == .image && $0.style.image == "icon.peerScamActive" }.count, 1, "a selected row shows the active mark")
        let bot = try XCTUnwrap(text(view, "bot"))
        XCTAssertEqual(bot.minX, verified.minX, "the status is not moved by marks")

        let plain = try XCTUnwrap(text(view, "Plain"))
        XCTAssertEqual(plain.minX - r[3].minX, 14 + 36 + 10)

        let labels = (view.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }.map { "\($0.accessibilityLabel() ?? "")|\(String(describing: $0.accessibilityValue() ?? ""))" }
        XCTAssertEqual(labels.first, "Verified, Verified|bot", "legacy appends the trust label")
        XCTAssertEqual(labels.last, "Plain|online")
    }

    func testTapsMenusAndDisabledRows() throws {
        let view = try makeView("""
        Screen {
            Card {
                PeerRow(id: "p1", avatar: "peer:1", title: "Alice")
                RowSeparator(inset: 46)
                PeerRow(id: "p2", avatar: "peer:2", title: "Bob", enabled: false)
            }
        }
        """)
        var events: [String] = []
        view.onEmit = { name, args in events.append(name + ":" + (args.first?.text ?? "")) }
        let r = rows(view).map { view.rect(of: $0) }
        view.mouseDown(with: mouse(.leftMouseDown, at: r[0], in: view))
        XCTAssertEqual(events, [], "rows open on mouse up, as alwaysOpenRowsOnMouseUp")
        view.mouseUp(with: mouse(.leftMouseUp, at: r[0], in: view))
        view.mouseDown(with: mouse(.leftMouseDown, at: r[1], in: view))
        view.mouseUp(with: mouse(.leftMouseUp, at: r[1], in: view))
        view.rightMouseDown(with: mouse(.rightMouseDown, at: r[0], in: view))
        XCTAssertEqual(events, ["open:p1", "disabled:p2", "menu:p1"])

        let row = try XCTUnwrap(rows(view).first)
        XCTAssertEqual(row.style.pressColor.flatMap { view.theme.color($0, default: "text").alpha } ?? 0, 0, "a pressed peer row shows no highlight")
        let bobAvatar = try XCTUnwrap(all(view) { $0.style.image == "peer:2" }.first)
        XCTAssertEqual(bobAvatar.style.opacity, 0.8, accuracy: 0.001)
    }

    func testVoiceOverReadsTheLegacyRow() throws {
        let view = try makeView("""
        Screen {
            Card {
                PeerRow(id: "p1", avatar: "peer:1", title: "Alice", status: "online", value: "Admin")
                RowSeparator(inset: 46)
                PeerRow(id: "p2", avatar: "peer:2", title: "Bob", selectable: true, checked: true)
                RowSeparator(inset: 46)
                PeerRow(id: "p3", avatar: "peer:3", title: "Carol", enabled: false)
            }
        }
        """)
        let summary = (view.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }.map {
            "\($0.accessibilityRole()!.rawValue)|\($0.accessibilityLabel() ?? "")|\(String(describing: $0.accessibilityValue() ?? ""))|\($0.isAccessibilityEnabled())"
        }
        XCTAssertEqual(summary, [
            "AXButton|Alice|online, Admin|true",
            "AXRadioButton|Bob|1|true",
            "AXButton|Carol||false",
        ])
    }

    func testAvatarsComeFromTheImageSource() throws {
        let source = FakeImageSource()
        let view = try makeView("""
        state peers = [["id": "1", "title": "Alice", "avatar": "peer:1"], ["id": "2", "title": "Bob", "avatar": "peer:2"]]
        Screen { Card { for p, i in peers { if i > 0 { RowSeparator(inset: 46) }; PeerRow(id: p.id, avatar: p.avatar, title: p.title) } } }
        """, images: source)
        XCTAssertEqual(source.loads.map { $0.name }, ["peer:1", "peer:2"])
        XCTAssertEqual(source.loads.map { $0.size }, [CGSize(width: 36, height: 36), CGSize(width: 36, height: 36)])
        _ = view
    }
}
