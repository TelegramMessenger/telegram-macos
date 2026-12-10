import XCTest
import LoomCore
import TGUIKit
@testable import ChatUI

final class ChatHeaderDocumentLayoutTests: XCTestCase {
    func testPillAccessibilityKeepsTheFullActivityWhenTheConnectionStatusChanges() {
        typealias Accessibility = ChatHeaderDocumentBar.PillAccessibility
        for activity in ["Alice is typing", "Alice is recording audio"] {
            XCTAssertEqual(Accessibility.statusValue(activity: activity, status: "connecting"), activity)
            XCTAssertEqual(Accessibility.statusValue(activity: activity, status: "waiting for network"), activity)
        }
        XCTAssertEqual(Accessibility.statusValue(activity: nil, status: "waiting for network"), "waiting for network")
        XCTAssertEqual(Accessibility.statusValue(activity: nil, status: nil), "")
    }

    private let legacy = [
        "ChatHeaderController.updateLayout stacks monoforum at 0 and then group call, primary, translate and bot ad / bot manager at the running sum of their heights",
        "updateState fades added and removed panels over 0.2 s only when animated; performSubviewRemoval fades the container the same way",
        "Without stacked panels the container and its glass are gone (glass.isHidden when the height is 0)",
        "The inline pinned bubble is its own glass at inlinePinnedMessageFrame",
        "setAvatarBadge places the badge 4 pt left of and 5 pt above the avatar, max(16, text + 8) wide and 16 high",
        "The stacked panel heights add up to ChatHeaderState.height, the height ChatControllerView reserves under the bar",
        "Every tap id carries the key of the part that owns it, so the host can route it to that part",
    ]

    private func field(_ value: Value, _ key: String) -> Value? {
        guard case let .record(fields) = value else { return nil }
        return fields[key]
    }

    private func list(_ value: Value?) -> [Value] {
        guard case let .list(items)? = value else { return [] }
        return items
    }

    func testSlotsStackAtTheRunningSum() {
        let slots = [
            ChatHeaderDocumentSlot(key: "p1", kind: "monoforum", height: 40),
            ChatHeaderDocumentSlot(key: "p2", kind: "groupcall", height: 40),
            ChatHeaderDocumentSlot(key: "p3", kind: "pinned", height: 40),
            ChatHeaderDocumentSlot(key: "p4", kind: "translate", height: 36),
            ChatHeaderDocumentSlot(key: "p5", kind: "botmanager", height: 40),
        ]
        let placed = ChatHeaderDocumentLayout.positions(slots, top: 40)
        XCTAssertEqual(placed.map { $0.y }, [0, 40, 80, 120, 156], legacy[0])
        let withoutMonoforum = ChatHeaderDocumentLayout.positions(Array(slots.dropFirst()), top: 0)
        XCTAssertEqual(withoutMonoforum.map { $0.y }, [0, 40, 80, 116], legacy[0])
    }

    func testStackRecordCarriesFadesOnlyWhenAnimated() {
        let slots = [ChatHeaderDocumentSlot(key: "p3", kind: "actions", height: 36)]
        let frame = NSMakeRect(12, 62, 576, 36)
        let animated = ChatHeaderDocumentStack(slots, frame: frame, motion: ChatHeaderLoomMotion(duration: 0.2, curve: "easeOut"), animated: true).record
        XCTAssertEqual(field(animated, "shown"), .bool(true), legacy[1])
        XCTAssertEqual(field(animated, "exit"), .string("|fade/0.2"), legacy[1])
        XCTAssertEqual(field(list(field(animated, "slots"))[0], "fade"), .string("fade/0.2|fade/0.2"), legacy[1])
        XCTAssertEqual(field(animated, "x")?.asDouble, 12, legacy[1])
        XCTAssertEqual(field(animated, "duration")?.asDouble, 0.2, legacy[1])
        var immediate = ChatHeaderDocumentStack(slots, frame: frame, animated: false)
        XCTAssertEqual(field(immediate.record, "exit"), .string(""), legacy[1])
        XCTAssertEqual(field(list(field(immediate.record, "slots"))[0], "fade"), .string(""), legacy[1])
        immediate.animated = true
        let refaded = immediate.record
        XCTAssertEqual(field(refaded, "exit"), .string("|fade/0.2"), legacy[1])
        XCTAssertEqual(field(list(field(refaded, "slots"))[0], "fade"), .string("fade/0.2|fade/0.2"), legacy[1])
    }

    func testEmptyOrFlatStackIsHidden() {
        let slots = [ChatHeaderDocumentSlot(key: "p3", kind: "pinned", height: 40)]
        XCTAssertEqual(field(ChatHeaderDocumentStack([], frame: NSMakeRect(12, 62, 576, 40), animated: false).record, "shown"), .bool(false), legacy[2])
        XCTAssertEqual(field(ChatHeaderDocumentStack(slots, frame: NSMakeRect(12, 62, 576, 0), animated: false).record, "shown"), .bool(false), legacy[2])
        XCTAssertEqual(field(ChatHeaderDocumentStack(slots, animated: false).record, "shown"), .bool(false), legacy[2])
    }

    func testInlinePinnedRecord() {
        let slot = ChatHeaderDocumentSlot(key: "p6", kind: "pinned", height: 40)
        let record = ChatHeaderDocumentLayout.inline(slot, frame: NSMakeRect(300, 12, 158, 40), motion: .none, animated: true)
        XCTAssertEqual(field(record, "shown"), .bool(true), legacy[3])
        XCTAssertEqual(field(record, "w")?.asDouble, 158, legacy[3])
        XCTAssertEqual(field(field(record, "slot") ?? .null, "key"), .string("p6"), legacy[3])
        XCTAssertEqual(field(field(record, "slot") ?? .null, "kind"), .string("pinned"), legacy[3])
        XCTAssertEqual(field(ChatHeaderDocumentLayout.inline(nil, frame: nil, motion: .none, animated: false), "shown"), .bool(false), legacy[3])
    }

    func testANewInlinePinnedFadesItsContentInButNotWhenItMovesOverFromTheStack() {
        let slot = ChatHeaderDocumentSlot(key: "p6", kind: "pinned", height: 40)
        let frame = NSMakeRect(300, 12, 158, 40)
        XCTAssertEqual(field(ChatHeaderDocumentLayout.inline(slot, frame: frame, motion: .none, animated: true, entering: true), "fade"), .string("fade/0.2|"))
        XCTAssertEqual(field(ChatHeaderDocumentLayout.inline(slot, frame: frame, motion: .none, animated: true), "fade"), .string(""))
        XCTAssertEqual(field(ChatHeaderDocumentLayout.inline(slot, frame: frame, motion: .none, animated: false, entering: true), "fade"), .string(""))
        XCTAssertEqual(field(ChatHeaderDocumentLayout.inline(nil, frame: nil, motion: .none, animated: true), "fade"), .string(""))
        let entering = ChatHeaderDocumentLayout.inline(slot, frame: frame, motion: .none, animated: true, entering: true)
        let relaid = ChatHeaderDocumentLayout.inline(slot, frame: frame.offsetBy(dx: 4, dy: 0), motion: .none, animated: true)
        XCTAssertEqual(field(ChatHeaderDocumentLayout.keepingAppearFade(relaid, pending: entering), "fade"), .string("fade/0.2|"))
        XCTAssertEqual(field(ChatHeaderDocumentLayout.keepingAppearFade(relaid, pending: entering), "x")?.asDouble, 304)
        let other = ChatHeaderDocumentLayout.inline(ChatHeaderDocumentSlot(key: "t1", kind: "translate", height: 40), frame: frame, motion: .none, animated: true)
        XCTAssertEqual(field(ChatHeaderDocumentLayout.keepingAppearFade(other, pending: entering), "fade"), .string(""))
        XCTAssertEqual(field(ChatHeaderDocumentLayout.keepingAppearFade(relaid, pending: relaid), "fade"), .string(""))
    }

    func testBadgeFrame() {
        let pill = NSMakeRect(62, 12, 300, 40)
        let avatar = NSMakeRect(4, 4, 32, 32)
        XCTAssertEqual(ChatHeaderDocumentLayout.badgeFrame(pill: pill, avatar: avatar, textWidth: 6), NSMakeRect(62, 11, 16, 16), legacy[4])
        XCTAssertEqual(ChatHeaderDocumentLayout.badgeFrame(pill: pill, avatar: avatar, textWidth: 20), NSMakeRect(62, 11, 28, 16), legacy[4])
    }

    func testBarRecordShowsOnlyPresentBubbles() {
        var bar = ChatHeaderDocumentBar()
        bar.edge = NSMakeRect(0, 12, 12, 40)
        bar.pill = NSMakeRect(12, 12, 400, 40)
        let record = bar.record(tint: .list([]), appearance: "", motion: .none)
        XCTAssertEqual(field(record, "on"), .bool(true), legacy[0])
        XCTAssertEqual(field(field(record, "back") ?? .null, "shown"), .bool(false), legacy[0])
        XCTAssertEqual(field(field(record, "edge") ?? .null, "shown"), .bool(true), legacy[0])
        XCTAssertEqual(field(field(record, "pill") ?? .null, "w")?.asDouble, 400, legacy[0])
        XCTAssertEqual(field(field(record, "cluster") ?? .null, "shown"), .bool(false), legacy[0])
        XCTAssertEqual(Set(bar.hitRegions.keys), ["edge", "pill"], legacy[0])
    }

    func testPluginButtonGetsItsOwnGlassBubbleAndHitRegion() {
        var bar = ChatHeaderDocumentBar()
        bar.plugin = NSMakeRect(900, 12, 120, 40)
        let record = bar.record(tint: .list([]), appearance: "", motion: .none)
        let plugin = field(record, "plugin") ?? .null
        XCTAssertEqual(field(plugin, "shown"), .bool(true))
        XCTAssertEqual(field(plugin, "x")?.asDouble, 900)
        XCTAssertEqual(field(plugin, "w")?.asDouble, 120)
        XCTAssertEqual(bar.hitRegions["plugin"], NSMakeRect(900, 12, 120, 40))
        XCTAssertEqual(field(field(ChatHeaderDocumentBar().record(tint: .list([]), appearance: "", motion: .none), "plugin") ?? .null, "shown"), .bool(false))
    }

    func testStackedHeightsMatchTheReservedHeight() {
        let states: [ChatHeaderState] = [
            ChatHeaderState(main: .addContact(block: true, autoArchived: false)),
            ChatHeaderState(main: .restartTopic),
            ChatHeaderState(main: .requestChat("text", "alert")),
            ChatHeaderState(main: .shareInfo, monoforumHorizontal: .init(items: [], selected: nil)),
            ChatHeaderState(main: .report(autoArchived: false, status: nil), monoforumHorizontal: .init(items: [], selected: nil)),
            ChatHeaderState(main: .none, monoforumHorizontal: .init(items: [], selected: nil)),
        ]
        for state in states {
            var slots: [ChatHeaderDocumentSlot] = []
            if state.monoforumHorizontal != nil {
                slots.append(ChatHeaderDocumentSlot(key: "m", kind: "monoforum", height: state.monoforumHeight))
            }
            if state.secondaryHeight > 0 {
                slots.append(ChatHeaderDocumentSlot(key: "s", kind: "groupcall", height: state.secondaryHeight))
            }
            if state.primaryHeight > 0 {
                slots.append(ChatHeaderDocumentSlot(key: "p", kind: "actions", height: state.primaryHeight))
            }
            let placed = ChatHeaderDocumentLayout.positions(slots, top: state.monoforumHeight)
            let bottom = placed.last.map { $0.y + $0.slot.height } ?? 0
            XCTAssertEqual(bottom, state.height, "\(state.main.stableId): \(legacy[5])")
        }
    }

    func testTapIdsCarryThePartKey() {
        XCTAssertEqual(ChatHeaderDocumentLayout.route("p12|select.3")?.key, "p12", legacy[6])
        XCTAssertEqual(ChatHeaderDocumentLayout.route("p12|select.3")?.id, "select.3", legacy[6])
        XCTAssertEqual(ChatHeaderDocumentLayout.route("bar|avatar")?.key, "bar", legacy[6])
        XCTAssertEqual(ChatHeaderDocumentLayout.route("cluster|menu")?.id, "menu", legacy[6])
        XCTAssertNil(ChatHeaderDocumentLayout.route("dismiss"), legacy[6])
    }

    func testMotionOnlyLayoutKeepsThePushedRecords() {
        let slots = [ChatHeaderDocumentSlot(key: "p1", kind: "pinned", height: 40), ChatHeaderDocumentSlot(key: "p2", kind: "translate", height: 36)]
        let frame = NSRect(x: 12, y: 62, width: 576, height: 76)
        let animated = ChatHeaderDocumentStack(slots, frame: frame, motion: ChatHeaderLoomMotion(duration: 0.2, curve: "easeOut"), animated: true)
        let settled = ChatHeaderDocumentStack(slots, frame: frame, animated: false)
        XCTAssertEqual(settled.keepingMotion(from: animated), animated, "The immediate layout after an animated header update changes only motion and fades, so the running animation's record stays")
        let resized = ChatHeaderDocumentStack(slots, frame: NSRect(x: 12, y: 62, width: 536, height: 76), animated: false)
        XCTAssertEqual(resized.keepingMotion(from: animated), resized, "A new frame is pushed with its own motion")
        XCTAssertTrue(resized.hasSameRecord(as: settled))
        XCTAssertFalse(resized.hasSameRecord(as: animated))
        let fewer = ChatHeaderDocumentStack(Array(slots.prefix(1)), frame: frame, animated: false)
        XCTAssertEqual(fewer.keepingMotion(from: animated), fewer, "A slot change is pushed with its own fades")
        XCTAssertEqual(settled.keepingMotion(from: nil), settled)
        let inline = ChatHeaderDocumentLayout.inline(slots[0], frame: NSRect(x: 300, y: 12, width: 158, height: 40), motion: ChatHeaderLoomMotion(duration: 0.2, curve: "easeOut"), animated: true)
        let inlineSettled = ChatHeaderDocumentLayout.inline(slots[0], frame: NSRect(x: 300, y: 12, width: 158, height: 40), motion: .none, animated: false)
        XCTAssertEqual(ChatHeaderDocumentLayout.keeping(inlineSettled, previous: inline), inline)
        let inlineEntering = ChatHeaderDocumentLayout.inline(slots[0], frame: NSRect(x: 300, y: 12, width: 158, height: 40), motion: ChatHeaderLoomMotion(duration: 0.2, curve: "easeOut"), animated: true, entering: true)
        XCTAssertEqual(ChatHeaderDocumentLayout.keeping(inlineSettled, previous: inlineEntering), inlineEntering, "A settled layout right after a new inline pinned bar keeps its appear fade")
    }

    func testAPanelLeavingTheInlineBubbleEntersTheStackWithoutAFade() {
        let slots = [ChatHeaderDocumentSlot(key: "p1", kind: "groupcall", height: 40), ChatHeaderDocumentSlot(key: "p2", kind: "pinned", height: 40)]
        let moved = ChatHeaderDocumentStack(slots, frame: NSRect(x: 12, y: 62, width: 576, height: 80), animated: true, immediateSlot: "p2").record
        let fades = list(field(moved, "slots")).map { field($0, "fade")?.text }
        XCTAssertEqual(fades, [ChatHeaderDocumentLayout.slotFade, ""], "The inline copy is cut, so its stack copy appears at once, as legacy reparents the pinned view out of the inline container")
    }

    func testTranslateKeepsItsResizeMotionWhileTheSizeStays() {
        let size = NSSize(width: 576, height: 36)
        let animated = ChatHeaderLoomMotion(duration: 0.2, curve: "easeOut")
        XCTAssertEqual(ChatTranslateLoomView.resizeMotion(previous: (size, animated), size: size, layout: .none), animated, "A same-size immediate layout leaves the translate record unchanged")
        XCTAssertEqual(ChatTranslateLoomView.resizeMotion(previous: (size, animated), size: NSSize(width: 500, height: 36), layout: .none), ChatHeaderLoomMotion.none, "A new size takes the layout's motion")
        XCTAssertEqual(ChatTranslateLoomView.resizeMotion(previous: nil, size: size, layout: animated), animated)
    }

    func testEveryPanelStateHasALoomView() {
        XCTAssertTrue(ChatHeaderLoomPanels.loomClass(.restartTopic) == ChatRestartTopicLoomView.self)
        XCTAssertNil(ChatHeaderLoomPanels.loomClass(.none))
    }

    func testEachPartHasItsOwnMenuAnchorSlot() {
        XCTAssertEqual(ChatHeaderDocumentView.menuSlot("p3"), "menu.p3", "A panel's menu anchor is keyed by its part, so retiring the part can drop it")
        XCTAssertNotEqual(ChatHeaderDocumentView.menuSlot("p3"), ChatHeaderDocumentView.menuSlot("p4"))
    }

    func testBarModelKeepsTheLegacyClusterOrder() {
        let model = ChatHeaderBarModel()
        XCTAssertEqual(model.visible, [.call, .forum, .panel, .search, .menu], "RightActionsCluster lays out call, forum, the add-on side panel button next to search, search, menu")
        model.update(.call) { $0.hidden = true }
        model.update(.forum) { $0.hidden = true }
        model.update(.panel) { $0.hidden = true }
        XCTAssertEqual(model.visible, [.search, .menu], "Hidden buttons leave the cluster")
        model.update(.search) { $0.label = "Search" }
        XCTAssertEqual(model.state(.search).label, "Search")
        XCTAssertEqual(ChatHeaderBarModel.Button.menu.rawValue, "menu", "Cluster tap ids match the Loom button ids")
    }
}
