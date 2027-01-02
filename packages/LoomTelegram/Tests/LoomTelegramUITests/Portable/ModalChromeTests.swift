import Foundation
import XCTest
@testable import LoomCore
@testable import LoomUI

final class ModalChromeTests: WindowTestCase {
    private func absolute(_ e: Element) -> CGRect { e.layoutFrameInRoot }

    private func texts(_ view: any LoomPageView) -> [String: Element] {
        Dictionary(view.elements(where: { $0.kind == .text }).map { ($0.style.text, $0) }, uniquingKeysWith: { _, last in last })
    }

    func testPageLaysOutHeaderButtonsAndMask() throws {
        let view = try makeButtonTestView("state active = false\nModalPage(height: 276, title: \"Title\", subtitle: \"Sub\", accept: \"OK\", fadeHeader: active) { Text(\"Body\") }.frame(width: 360, height: 276)", size: CGSize(width: 360, height: 276))
        let t = texts(view)
        let title = try XCTUnwrap(t["Title"]), sub = try XCTUnwrap(t["Sub"]), ok = try XCTUnwrap(t["OK"])
        XCTAssertEqual(absolute(title).maxY, 27, accuracy: 0.01)
        XCTAssertEqual(absolute(sub).minY, 29, accuracy: 0.01)
        let button = absolute(ok)
        XCTAssertGreaterThanOrEqual(button.minY, 216)
        XCTAssertLessThanOrEqual(button.maxY, 256)
        func maskStops() throws -> [Double] {
            let gradients = view.elements(where: { $0.style.gradient != .null })
            let values = try XCTUnwrap(gradients.compactMap { e -> [Value]? in
                guard case let .record(g) = e.style.gradient else { return nil }
                return g["stops"]?.asList
            }.last)
            let stops = try values.map { try XCTUnwrap($0.asDouble) }
            XCTAssertEqual(stops.count, 4)
            return stops
        }
        let stops = try maskStops()
        XCTAssertEqual(try XCTUnwrap(stops.dropFirst().first), 0, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(stops.dropFirst(2).first), 1 - 60.0 / 276, accuracy: 1e-6)
        view.setAndUpdate("active", .bool(true))
        XCTAssertEqual(try XCTUnwrap(maskStops().dropFirst().first), 56.0 / 276, accuracy: 1e-6)
    }

    func testButtonLayouts() throws {
        let glass = try makeButtonTestView("ModalButtons(accept: \"Save\", cancel: \"Cancel\", layout: \"glass\", glass: false).frame(width: 360)", size: CGSize(width: 360, height: 60))
        let g = texts(glass)
        let cancel = absolute(try XCTUnwrap(g["Cancel"])), save = absolute(try XCTUnwrap(g["Save"]))
        XCTAssertLessThan(cancel.maxX, 175)
        XCTAssertGreaterThan(save.minX, 185)
        let plain = try makeButtonTestView("ModalButtons(accept: \"Save\", cancel: \"Cancel\", layout: \"plain\").frame(width: 360)", size: CGSize(width: 360, height: 60))
        let p = texts(plain)
        let pc = absolute(try XCTUnwrap(p["Cancel"])), ps = absolute(try XCTUnwrap(p["Save"]))
        XCTAssertEqual(360 - ps.maxX, 30, accuracy: 1)
        XCTAssertEqual(ps.minX - pc.maxX, 30, accuracy: 1)
        let disabled = try makeButtonTestView("ModalButtons(accept: \"Go\", enabled: false, footer: \"Terms\", glass: false, height: 100).frame(width: 360)", size: CGSize(width: 360, height: 100))
        let d = texts(disabled)
        XCTAssertEqual(try XCTUnwrap(d["Go"]).style.opacity, 0.5, accuracy: 1e-9)
        let terms = absolute(try XCTUnwrap(d["Terms"]))
        XCTAssertEqual(terms.maxY, 85, accuracy: 0.5)
    }

    private func ink(_ title: String, _ source: String) throws -> ColorRef {
        try XCTUnwrap(XCTUnwrap(texts(makeButtonTestView(source, size: CGSize(width: 360, height: 60)))[title]).style.foreground)
    }

    func testTheAccentButtonOfASheetWritesInTheInkOfTheAccent() throws {
        for enabled in [true, false] {
            XCTAssertEqual(try ink("Share", "VStack { ActionButton(title: \"Share\", enabled: \(enabled), variant: .sheetPrimary) }"), .token("accentText"))
            XCTAssertEqual(try ink("Share", "VStack { ActionButton(title: \"Share\", enabled: \(enabled), variant: .sheet) }"), .token("white"))
        }
    }

    func testARedButtonOfAPlainBarWritesInTheInkOfRed() throws {
        let red = ColorRef.token("redText"), accent = ColorRef.token("accent")
        for cancel in ["", "Cancel"] {
            for destructive in [true, false] {
                let bar = "accept: \"Delete\", cancel: \"\(cancel)\", layout: \"plain\", destructive: \(destructive)"
                XCTAssertEqual(try ink("Delete", "ModalButtons(\(bar)).frame(width: 360)"), destructive ? red : accent, bar)
            }
        }
        for destructive in [true, false] {
            let footer = "[\"accept\": \"Delete\", \"subtitle\": \"\", \"label\": \"Delete\", \"busyLabel\": \"\", \"enabled\": true, \"hidden\": false, \"loading\": false, \"image\": \"\", \"cancel\": \"\", \"layout\": \"plain\", \"height\": 60, \"destructive\": \(destructive)]"
            XCTAssertEqual(try ink("Delete", "ModalChromeFooter(f: \(footer), width: 360).frame(width: 360)"), destructive ? red : accent)
        }
    }

    private func page(_ args: String, height: Int = 276) -> String {
        "state active = false\nModalPage(height: \(height), title: \"Title\", \(args)) { VStack(spacing: 0) { Rect().frame(height: \(height)).fillWidth().onTap { emit(\"content\") }.id(\"content\") } }.frame(width: 360, height: \(height))"
    }

    private func hitEvent(_ view: any LoomPageView, at p: CGPoint) -> String? {
        var emitted: [String] = []
        view.onEmit = { name, _ in emitted.append(name) }
        guard view.interactiveRegion(at: p) != nil else { return nil }
        sendClick(view, p)
        return emitted.last ?? ""
    }

    func testButtonsEmitTheirEvents() throws {
        let view = try makeButtonTestView(page("accept: \"OK\", cancel: \"Cancel\", buttons: \"glass\", rightText: \"Edit\", glass: false"), size: CGSize(width: 360, height: 276))
        XCTAssertEqual(hitEvent(view, at: CGPoint(x: 28, y: 28)), "close")
        XCTAssertEqual(hitEvent(view, at: CGPoint(x: 330, y: 28)), "right")
        XCTAssertEqual(hitEvent(view, at: CGPoint(x: 60, y: 246)), "cancel")
        XCTAssertEqual(hitEvent(view, at: CGPoint(x: 300, y: 246)), "done")
        XCTAssertEqual(hitEvent(view, at: CGPoint(x: 180, y: 140)), "content")
        let extra = try makeButtonTestView(page("accept: \"OK\", extraImage: \"x\", glass: false"), size: CGSize(width: 360, height: 276))
        XCTAssertEqual(hitEvent(extra, at: CGPoint(x: 320, y: 236)), "extra")
        XCTAssertEqual(hitEvent(extra, at: CGPoint(x: 100, y: 236)), "done")
    }

    func testBarsSwallowClicksUnlessEventless() throws {
        let view = try makeButtonTestView(page("accept: \"OK\", glass: false"), size: CGSize(width: 360, height: 276))
        XCTAssertEqual(hitEvent(view, at: CGPoint(x: 180, y: 50)), "")
        XCTAssertEqual(hitEvent(view, at: CGPoint(x: 180, y: 270)), "")
        let eventless = try makeButtonTestView(page("accept: \"OK\", glass: false, eventless: true"), size: CGSize(width: 360, height: 276))
        XCTAssertEqual(hitEvent(eventless, at: CGPoint(x: 180, y: 50)), "content")
        XCTAssertEqual(hitEvent(eventless, at: CGPoint(x: 180, y: 270)), "content")
    }

    func testAcceptStates() throws {
        let loading = try makeButtonTestView(page("accept: \"OK\", glass: false, loading: true"), size: CGSize(width: 360, height: 276))
        let spinners = loading.elements(where: { $0.kind == .infiniteProgress }).count
        XCTAssertEqual(spinners, 1)
        XCTAssertEqual(hitEvent(loading, at: CGPoint(x: 180, y: 236)), "")
        let hidden = try makeButtonTestView(page("accept: \"OK\", glass: false, acceptHidden: true"), size: CGSize(width: 360, height: 276))
        XCTAssertNil(texts(hidden)["OK"])
        let left = try makeButtonTestView(page("accept: \"OK\", cancel: \"No\", buttons: \"plain\", cancelLeft: true, glass: false"), size: CGSize(width: 360, height: 276))
        XCTAssertEqual(absolute(try XCTUnwrap(texts(left)["No"])).minX, 20, accuracy: 0.5)
    }

    func testNoFadeDrawsEdgesInsteadOfAMask() throws {
        let view = try makeButtonTestView(page("accept: \"OK\", glass: false, fade: false"), size: CGSize(width: 360, height: 276))
        var masks = 0, gradients = 0
        for e in view.elements(where: { _ in true }, limit: .max) {
            if e.style.mask != .null { masks += 1 }
            if case .record = e.style.gradient { gradients += 1 }
        }
        XCTAssertEqual(masks, 0)
        XCTAssertEqual(gradients, 2)
    }

    func testHiddenTitleFollowsTheHeaderState() throws {
        let view = try makeButtonTestView(page("fadeHeader: active, hideTitle: !active"), size: CGSize(width: 360, height: 276))
        XCTAssertEqual(try XCTUnwrap(texts(view)["Title"]).style.opacity, 0)
        view.setAndUpdate("active", .bool(true))
        XCTAssertEqual(try XCTUnwrap(texts(view)["Title"]).style.opacity, 1)
    }
}
