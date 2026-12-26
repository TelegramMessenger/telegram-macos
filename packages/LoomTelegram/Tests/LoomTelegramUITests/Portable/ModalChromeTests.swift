import Foundation
import XCTest
@testable import LoomCore
@testable import LoomUI

final class ModalChromeTests: WindowTestCase {
    private func makeView(_ source: String, size: CGSize) throws -> LoomView {
        try makeButtonTestView(source, windows: &windows, size: size)
    }

    private func absolute(_ e: Element) -> CGRect {
        var r = e.frame
        var p = e.parent
        while let x = p {
            r = r.offsetBy(dx: x.frame.minX, dy: x.frame.minY)
            p = x.parent
        }
        return r
    }

    private func texts(_ view: LoomView) -> [String: Element] {
        var out: [String: Element] = [:]
        view.runtime.root.forEachDescendant { if $0.kind == .text { out[$0.style.text] = $0 } }
        return out
    }

    func testPageLaysOutHeaderButtonsAndMask() throws {
        let view = try makeView("state active = false\nModalPage(height: 276, title: \"Title\", subtitle: \"Sub\", accept: \"OK\", fadeHeader: active) { Text(\"Body\") }.frame(width: 360, height: 276)", size: CGSize(width: 360, height: 276))
        let t = texts(view)
        let title = try XCTUnwrap(t["Title"]), sub = try XCTUnwrap(t["Sub"]), ok = try XCTUnwrap(t["OK"])
        XCTAssertEqual(absolute(title).maxY, 27, accuracy: 0.01)
        XCTAssertEqual(absolute(sub).minY, 29, accuracy: 0.01)
        let button = absolute(ok)
        XCTAssertGreaterThanOrEqual(button.minY, 216)
        XCTAssertLessThanOrEqual(button.maxY, 256)
        var stops: [Double] = []
        view.runtime.root.forEachDescendant { e in
            if case let .record(g) = e.style.gradient, case let .list(s)? = g["stops"] { stops = s.compactMap { $0.asDouble } }
        }
        XCTAssertEqual(stops.count, 4)
        XCTAssertEqual(stops[1], 0, accuracy: 1e-9)
        XCTAssertEqual(stops[2], 1 - 60.0 / 276, accuracy: 1e-6)
        view.runtime.set("active", .bool(true))
        view.updateNow()
        view.runtime.root.forEachDescendant { e in
            if case let .record(g) = e.style.gradient, case let .list(s)? = g["stops"] { stops = s.compactMap { $0.asDouble } }
        }
        XCTAssertEqual(stops[1], 56.0 / 276, accuracy: 1e-6)
    }

    func testButtonLayouts() throws {
        let glass = try makeView("ModalButtons(accept: \"Save\", cancel: \"Cancel\", layout: \"glass\", glass: false).frame(width: 360)", size: CGSize(width: 360, height: 60))
        let g = texts(glass)
        let cancel = absolute(try XCTUnwrap(g["Cancel"])), save = absolute(try XCTUnwrap(g["Save"]))
        XCTAssertLessThan(cancel.maxX, 175)
        XCTAssertGreaterThan(save.minX, 185)
        let plain = try makeView("ModalButtons(accept: \"Save\", cancel: \"Cancel\", layout: \"plain\").frame(width: 360)", size: CGSize(width: 360, height: 60))
        let p = texts(plain)
        let pc = absolute(try XCTUnwrap(p["Cancel"])), ps = absolute(try XCTUnwrap(p["Save"]))
        XCTAssertEqual(360 - ps.maxX, 30, accuracy: 1)
        XCTAssertEqual(ps.minX - pc.maxX, 30, accuracy: 1)
        let disabled = try makeView("ModalButtons(accept: \"Go\", enabled: false, footer: \"Terms\", glass: false, height: 100).frame(width: 360)", size: CGSize(width: 360, height: 100))
        let d = texts(disabled)
        XCTAssertEqual(try XCTUnwrap(d["Go"]).style.opacity, 0.5, accuracy: 1e-9)
        let terms = absolute(try XCTUnwrap(d["Terms"]))
        XCTAssertEqual(terms.maxY, 85, accuracy: 0.5)
    }

    private func ink(_ title: String, _ source: String) throws -> ColorRef {
        try XCTUnwrap(XCTUnwrap(texts(makeView(source, size: CGSize(width: 360, height: 60)))[title]).style.foreground)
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

    private func hitEvent(_ view: LoomView, at p: CGPoint) -> String? {
        var emitted: [String] = []
        view.onEmit = { name, _ in emitted.append(name) }
        guard view.interactiveElement(at: p) != nil else { return nil }
        sendClick(view, p)
        return emitted.last ?? ""
    }

    func testButtonsEmitTheirEvents() throws {
        let view = try makeView(page("accept: \"OK\", cancel: \"Cancel\", buttons: \"glass\", rightText: \"Edit\", glass: false"), size: CGSize(width: 360, height: 276))
        XCTAssertEqual(hitEvent(view, at: CGPoint(x: 28, y: 28)), "close")
        XCTAssertEqual(hitEvent(view, at: CGPoint(x: 330, y: 28)), "right")
        XCTAssertEqual(hitEvent(view, at: CGPoint(x: 60, y: 246)), "cancel")
        XCTAssertEqual(hitEvent(view, at: CGPoint(x: 300, y: 246)), "done")
        XCTAssertEqual(hitEvent(view, at: CGPoint(x: 180, y: 140)), "content")
        let extra = try makeView(page("accept: \"OK\", extraImage: \"x\", glass: false"), size: CGSize(width: 360, height: 276))
        XCTAssertEqual(hitEvent(extra, at: CGPoint(x: 320, y: 236)), "extra")
        XCTAssertEqual(hitEvent(extra, at: CGPoint(x: 100, y: 236)), "done")
    }

    func testBarsSwallowClicksUnlessEventless() throws {
        let view = try makeView(page("accept: \"OK\", glass: false"), size: CGSize(width: 360, height: 276))
        XCTAssertEqual(hitEvent(view, at: CGPoint(x: 180, y: 50)), "")
        XCTAssertEqual(hitEvent(view, at: CGPoint(x: 180, y: 270)), "")
        let eventless = try makeView(page("accept: \"OK\", glass: false, eventless: true"), size: CGSize(width: 360, height: 276))
        XCTAssertEqual(hitEvent(eventless, at: CGPoint(x: 180, y: 50)), "content")
        XCTAssertEqual(hitEvent(eventless, at: CGPoint(x: 180, y: 270)), "content")
    }

    func testAcceptStates() throws {
        let loading = try makeView(page("accept: \"OK\", glass: false, loading: true"), size: CGSize(width: 360, height: 276))
        var spinners = 0
        loading.runtime.root.forEachDescendant { if $0.kind == .infiniteProgress { spinners += 1 } }
        XCTAssertEqual(spinners, 1)
        XCTAssertEqual(hitEvent(loading, at: CGPoint(x: 180, y: 236)), "")
        let hidden = try makeView(page("accept: \"OK\", glass: false, acceptHidden: true"), size: CGSize(width: 360, height: 276))
        XCTAssertNil(texts(hidden)["OK"])
        let left = try makeView(page("accept: \"OK\", cancel: \"No\", buttons: \"plain\", cancelLeft: true, glass: false"), size: CGSize(width: 360, height: 276))
        XCTAssertEqual(absolute(try XCTUnwrap(texts(left)["No"])).minX, 20, accuracy: 0.5)
    }

    func testNoFadeDrawsEdgesInsteadOfAMask() throws {
        let view = try makeView(page("accept: \"OK\", glass: false, fade: false"), size: CGSize(width: 360, height: 276))
        var masks = 0, gradients = 0
        view.runtime.root.forEachDescendant { e in
            if e.style.mask != .null { masks += 1 }
            if case .record = e.style.gradient { gradients += 1 }
        }
        XCTAssertEqual(masks, 0)
        XCTAssertEqual(gradients, 2)
    }

    func testHiddenTitleFollowsTheHeaderState() throws {
        let view = try makeView(page("fadeHeader: active, hideTitle: !active"), size: CGSize(width: 360, height: 276))
        XCTAssertEqual(try XCTUnwrap(texts(view)["Title"]).style.opacity, 0)
        view.runtime.set("active", .bool(true))
        view.updateNow()
        XCTAssertEqual(try XCTUnwrap(texts(view)["Title"]).style.opacity, 1)
    }
}
