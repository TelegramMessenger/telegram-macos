import XCTest
@testable import HarnessCore

final class WebWidgetEngineTests: XCTestCase {
    func testTheEngineIsSandboxUnlessWebIsAsked() {
        XCTAssertEqual(GuestWidgets.engine(nil), .sandbox)
        XCTAssertEqual(GuestWidgets.engine(" "), .sandbox)
        XCTAssertEqual(GuestWidgets.engine("web"), .web)
        XCTAssertEqual(GuestWidgets.engine("WEB"), .web)
        XCTAssertNil(GuestWidgets.engine("webgl"))
    }

    func testWebWidgetsMayUseTheCDNsWithPinnedVersionsAndTheKeyboard() {
        let pages = [
            "<script src=\"https://cdnjs.cloudflare.com/ajax/libs/three.js/0.160.0/three.min.js\"></script><script>addEventListener('keydown', e => go(e.key))</script>",
            "<script type=\"importmap\">{\"imports\": {\"three\": \"https://cdn.jsdelivr.net/npm/three@0.160.0/build/three.module.js\", \"three/addons/\": \"https://cdn.jsdelivr.net/npm/three@0.160.0/examples/jsm/\"}}</script><script type=module>import * as THREE from 'three'</script>",
            "<script type=module>import { Canvas } from 'https://unpkg.com/@react-three/fiber@8.15.0/dist/index.js'</script>",
            "<link rel=stylesheet href=\"https://cdn.jsdelivr.net/npm/katex@0.16.9/dist/katex.min.css\"><canvas onpointerdown=\"x()\"></canvas>",
            "<img src=\"data:image/png;base64,AAAA\"><p>See https://threejs.org for docs</p>"
        ]
        for page in pages {
            XCTAssertNil(GuestWidgets.webProblem(html: page), page)
        }
    }

    func testWebWidgetsRefuseOtherHostsUnpinnedPackagesAndTheNetwork() {
        let refused: [(String, String)] = [
            ("<script src=\"https://evil.example/x.js\"></script>", "not evil.example"),
            ("<script src=\"http://cdnjs.cloudflare.com/ajax/libs/three.js/0.160.0/three.min.js\"></script>", "over https"),
            ("<script src=\"https://cdn.jsdelivr.net/gh/mrdoob/three.js@r160/build/three.module.js\"></script>", "only /npm/"),
            ("<script type=module>import * as THREE from 'https://unpkg.com/three/build/three.module.js'</script>", "pin an exact version"),
            ("<script src=\"https://cdnjs.cloudflare.com/ajax/libs/three.js/latest/three.min.js\"></script>", "pin an exact version"),
            ("<script type=\"importmap\">{\"imports\": {\"three\": \"https://esm.sh/three\"}}</script>", "not esm.sh"),
            ("<script>fetch('https://api.example/data')</script>", "no network"),
            ("<script>new WebSocket('wss://x')</script>", "no network"),
            ("<iframe src=\"about:blank\"></iframe>", "no network"),
            ("<div style=\"background:url(https://evil.example/a.png)\"></div>", "not evil.example"),
            ("<script>TelegramWidget.request('x')</script>", "TelegramWidget API"),
            (" ", "empty")
        ]
        for (page, reason) in refused {
            XCTAssertTrue(GuestWidgets.webProblem(html: page)?.contains(reason) == true, "\(page) → \(GuestWidgets.webProblem(html: page) ?? "nil")")
        }
        XCTAssertTrue(GuestWidgets.webProblem(html: String(repeating: "a", count: GuestWidgets.maxWebBytes + 1))?.contains("bytes of HTML") == true)
        XCTAssertNil(GuestWidgets.webProblem(html: String(repeating: "a", count: 300_000)), "big pages are fine up to 2 MB")
    }

    func testTheGuideExplainsTheWebEngine() {
        XCTAssertTrue(GuestWidgets.guide.contains("engine: \"web\""))
        XCTAssertTrue(GuestWidgets.guide.contains("can't be forwarded"))
    }

    func testWebWidgetsKeepProgressInLocalStorage() {
        XCTAssertTrue(GuestWidgets.guide.contains("`localStorage` works and is saved on this Mac for this widget"))
        XCTAssertTrue(GuestWidgets.guide.contains("Never show \"saving unavailable\""))
        XCTAssertTrue(GuestWidgets.guide.contains("TelegramWebWidget.storage"))
        let page = "<script>const best = Number(localStorage.getItem('best') || 0); localStorage.setItem('best', String(best + 1)); TelegramWebWidget.storage.get('level');</script>"
        XCTAssertNil(GuestWidgets.webProblem(html: page), "saving through localStorage is allowed")
    }
}
