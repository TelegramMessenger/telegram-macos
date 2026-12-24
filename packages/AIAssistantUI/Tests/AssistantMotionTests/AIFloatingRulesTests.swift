import Foundation
import XCTest
@testable import AssistantMotion

final class AIFloatingRulesTests: XCTestCase {
    private let space = CGRect(x: 0, y: 0, width: 1440, height: 875)

    private func viewport(_ center: CGPoint, soap: Bool = false, panel: CGRect? = nil, animating: Bool = false, space: CGRect? = nil) -> CGRect {
        AIFloatingViewport.rect(.init(space: space ?? self.space, bubbleCenter: center, soap: soap, panel: panel, animating: animating))
    }

    func testTheViewportHoldsTheBubbleAndThePanelOnWholePoints() {
        let center = CGPoint(x: 700.5, y: 400.25), panel = CGRect(x: 300, y: 200, width: 380, height: 500)
        XCTAssertEqual(viewport(center), CGRect(x: 622, y: 322, width: 157, height: 157))
        XCTAssertEqual(viewport(center, soap: true), CGRect(x: 584, y: 284, width: 233, height: 233))
        XCTAssertEqual(viewport(center, panel: panel), CGRect(x: 260, y: 160, width: 519, height: 580))
        XCTAssertEqual(viewport(center, panel: CGRect(x: 300, y: 200, width: 0, height: 500)), viewport(center))
        XCTAssertEqual(viewport(CGPoint(x: 1396, y: 44)), CGRect(x: 1318, y: 0, width: 122, height: 122))
    }

    func testTheViewportIsTheWholeSpaceWhenNothingIsInsideIt() {
        XCTAssertEqual(viewport(CGPoint(x: 700, y: 400), animating: true), space)
        XCTAssertEqual(viewport(CGPoint(x: -500, y: 400)), space)
        for center in [CGPoint(x: -78, y: 400), CGPoint(x: 1518, y: 400), CGPoint(x: 700, y: -78), CGPoint(x: 700, y: 953)] {
            XCTAssertEqual(viewport(center), space, "\(center)")
            XCTAssertEqual(viewport(CGPoint(x: center.x + 0.5, y: center.y + 0.5), space: space.offsetBy(dx: 0.5, dy: 0.5)), space.offsetBy(dx: 0.5, dy: 0.5), "\(center)")
        }
        XCTAssertEqual(viewport(.zero, space: CGRect(x: 5, y: 5, width: 0, height: 10)), CGRect(x: 5, y: 5, width: 0, height: 10))
    }

    func testAClickKeepsClosesOrPassesByWhereItLands() {
        typealias Policy = AIFloatingClickPolicy
        let panel = CGRect(x: 100, y: 100, width: 200, height: 300), shield = CGRect(x: 400, y: 100, width: 50, height: 50), popup = CGRect(x: 600, y: 100, width: 80, height: 80)
        func decide(_ source: Policy.Source, _ x: CGFloat, _ y: CGFloat, popups: [CGRect] = [], hitsPanel: Bool = false, opening: Bool = false, modal: Bool = false) -> Policy.Decision {
            Policy.decide(.init(source: source, point: CGPoint(x: x, y: y), panel: panel, shields: [shield], popups: popups, hitsPanel: hitsPanel, opening: opening, modal: modal))
        }
        XCTAssertEqual(Policy.decide(.init(source: .overlay, point: CGPoint(x: 1, y: 1))), .pass)
        for (x, y, inside) in [(98, 98, true), (97.9, 200, false), (301.9, 401.9, true), (302, 200, false), (200, 402, false), (398, 98, true), (452, 120, false)] as [(CGFloat, CGFloat, Bool)] {
            XCTAssertEqual(decide(.mainWindow, x, y), inside ? .keep(redispatch: true) : .close(swallow: true), "\(x) \(y)")
            XCTAssertEqual(decide(.otherApp, x, y), inside ? .keep(redispatch: true) : .close(swallow: false), "\(x) \(y)")
            XCTAssertEqual(decide(.overlay, x, y), inside ? .pass : .close(swallow: true), "\(x) \(y)")
        }
        XCTAssertEqual(decide(.mainWindow, 610, 110, popups: [popup]), .keep(redispatch: false))
        XCTAssertEqual(decide(.mainWindow, 680, 110, popups: [popup]), .dismissPopups)
        XCTAssertEqual(decide(.overlay, 680, 110, popups: [popup]), .pass)
        XCTAssertEqual(decide(.overlay, 900, 900, hitsPanel: true), .pass)
        for source in [Policy.Source.mainWindow, .otherApp, .overlay] {
            XCTAssertEqual(decide(source, 900, 900, opening: true), .pass)
            XCTAssertEqual(decide(source, 900, 900, modal: true), .pass)
        }
    }

    func testAScrollPassesThroughAndTheHoldIsExtendedOnlyWhileItLasts() {
        typealias Policy = AIFloatingScrollPolicy
        XCTAssertEqual(Policy.route(overPanel: true, pressing: false, ownWindowBelow: true), .keep)
        XCTAssertEqual(Policy.route(overPanel: false, pressing: true, ownWindowBelow: false), .keep)
        XCTAssertEqual(Policy.route(overPanel: false, pressing: false, ownWindowBelow: true), .forward)
        XCTAssertEqual(Policy.route(overPanel: false, pressing: false, ownWindowBelow: false), .passThrough)
        XCTAssertFalse(Policy.holding(until: nil, now: 1))
        XCTAssertTrue(Policy.holding(until: 2, now: 1.9))
        XCTAssertFalse(Policy.holding(until: 2, now: 2))
        XCTAssertEqual(Policy.extended(until: 2, now: 1.9), 1.9 + Policy.hold)
        XCTAssertEqual(Policy.extended(until: 2, now: 2), 2)
        XCTAssertNil(Policy.extended(until: nil, now: 2))
    }

    func testAMorphThatIsTurnedBackKeepsItsPlaceAndSpeed() throws {
        let bubble = AIFloatingMorphState(rect: CGRect(x: 1368, y: 16, width: 56, height: 56), cornerRadius: 28, openness: 0)
        let panel = AIFloatingMorphState(rect: CGRect(x: 1044, y: 16, width: 380, height: 660), cornerRadius: 20, openness: 1)
        let opening = AIFloatingMorphPlan(from: bubble, to: panel, expanding: true), cut = opening.duration * 0.2
        let closing = AIFloatingMorphPlan(from: opening.state(at: cut), to: bubble, velocity: opening.velocity(at: cut), expanding: false)
        for (a, b) in zip(closing.state(at: 0).values + closing.velocity(at: 0), opening.state(at: cut).values + opening.velocity(at: cut)) {
            XCTAssertEqual(a, b, accuracy: 1e-6)
        }
        XCTAssertGreaterThan(try XCTUnwrap(closing.state(at: 0.01)).rect.width, bubble.rect.width)
        for plan in [opening, closing] {
            XCTAssertEqual(plan.state(at: plan.duration), plan.to)
            XCTAssertEqual(plan.times.first, 0)
            XCTAssertEqual(plan.times.last, plan.duration)
            XCTAssertLessThan(plan.duration, AIFloatingMorphPlan.maximumDuration)
            let last = plan.state(at: plan.duration - AIFloatingMorphPlan.step / 4)
            XCTAssertEqual(last.rect.width, plan.to.rect.width, accuracy: 0.5)
            XCTAssertEqual(last.rect.midX, plan.to.rect.midX, accuracy: 0.5)
        }
        XCTAssertEqual(AIFloatingMorphPlan(from: panel, to: panel, expanding: true).times, [0])
    }

    func testTheDuckLeavesItsClipBeforeItStartsAnother() {
        let chat = AIDuckPose.chat.key(.blue), laptop = AIDuckPose.laptop.key(.blue), layout = AIDuckClipLayout.of(laptop)
        let first = AIDuckPlanner.program(from: nil, style: .blue, pose: .laptop)
        XCTAssertEqual(first.runs.map(\.range), [0 ..< 1, layout.introForward])
        XCTAssertEqual(first.loop.map(\.range), [layout.loopForward, layout.loopBackward])
        let change = AIDuckPlanner.program(from: AIDuckPosition(clip: chat, index: AIDuckClipLayout.of(chat).outro.lowerBound), style: .blue, pose: .laptop)
        XCTAssertEqual(change.runs.map(\.clip), [chat, laptop])
        XCTAssertEqual(change.runs.map(\.rate), [AIDuckPlanner.exitRate, 1])
        let rest = AIDuckPlanner.program(from: AIDuckPosition(clip: laptop, index: 10), style: .blue, pose: .rest)
        XCTAssertEqual(rest.runs.map(\.clip), [laptop, chat])
        XCTAssertTrue(rest.loop.isEmpty)
        for index in 1 ..< layout.count {
            for run in AIDuckPlanner.exit(AIDuckPosition(clip: laptop, index: index)) { XCTAssertTrue((1 ..< layout.count).contains(run.range.lowerBound) && run.range.upperBound <= layout.count, "\(index)") }
        }
    }

    func testAnotherAppIsNamedAndABrowserIsExplained() {
        let window = AIFloatingExternalWindow(number: 7, pid: 1, appName: "The \"Best\" App", bundleId: "org.mozilla.firefox", title: "News", frame: .zero)
        XCTAssertEqual(window.key, "mac-app-org.mozilla.firefox")
        XCTAssertEqual(window.displayTitle, "The \"Best\" App · News")
        XCTAssertTrue(window.context.contains(#"snapshot --app "The \"Best\" App" -i --compact"#))
        XCTAssertTrue(window.context.contains("It is a web browser"))
        let plain = AIFloatingExternalWindow(number: 7, pid: 1, appName: "Notes", bundleId: nil, title: nil, frame: .zero)
        XCTAssertEqual(plain.key, "mac-app-Notes")
        XCTAssertEqual(plain.displayTitle, "Notes")
        XCTAssertFalse(plain.context.contains("web browser") || plain.context.contains("Its window"))
    }
}
