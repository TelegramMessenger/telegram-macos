import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class InviteLinkQrFlowTests: XCTestCase {
    private final class Calls {
        var menu: [LoomMenuItem] = []
        var menuEvent = ""
        var effects: [String] = []
        var shareReadyEvent = ""
        var imageCopiedEvent = ""
        var results: [Value] = []
    }

    private func make(_ calls: Calls, isChannel: Bool = false) throws -> LoomRuntime {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("inviteQr.copyLink") { _, _ in calls.effects.append("copy link") }
        libraries.implementAction("inviteQr.copyImage") { args, _ in
            calls.effects.append("copy image")
            calls.imageCopiedEvent = args[0].text
        }
        libraries.implementAction("inviteQr.saveImage") { _, _ in calls.effects.append("save image") }
        libraries.implementAction("inviteQr.prepareShare") { args, _ in
            calls.effects.append("prepare share")
            calls.shareReadyEvent = args[0].text
        }
        libraries.implementAction("ui.menu") { args, _ in
            calls.menuEvent = args[0].text
            calls.menu = LoomMenuItem.parse(args[1])
        }
        libraries.implementAction("ui.toast") { args, _ in calls.effects.append(args[0].text) }
        libraries.implementAction("ui.done") { args, _ in calls.results.append(args[0]) }

        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("InviteLinksUI/Sources/InviteLinksUI/Loom/invite.qr.loom"), encoding: .utf8)
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.title, "InviteLink.QrCode.Title")
        XCTAssertEqual(document.meta["button"], .string("InviteLink.QrCode.Share"))
        XCTAssertEqual(document.meta["rightButton"], .string("more"))

        let runtime = LoomRuntime(document: document, initialState: ["isChannel": .bool(isChannel)], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func qrRow(in root: Element) -> Element? {
        if root.style.id == "qr" { return root }
        return root.children.lazy.compactMap { self.qrRow(in: $0) }.first
    }

    private func openRowMenu(_ runtime: LoomRuntime) throws {
        let row = try XCTUnwrap(qrRow(in: runtime.root))
        XCTAssertNil(row.style.onTap)
        runtime.perform(action: try XCTUnwrap(row.style.onMenu), on: row)
    }

    private func texts(in root: Element) -> [String] {
        (root.kind == .text ? [root.style.text] : []) + root.children.flatMap { texts(in: $0) }
    }

    func testGroupAndChannelPreviewAndMenus() throws {
        for isChannel in [false, true] {
            let calls = Calls()
            let runtime = try make(calls, isChannel: isChannel)
            XCTAssertTrue(texts(in: runtime.root).contains(isChannel ? "InviteLink.QrCode.InfoChannel" : "InviteLink.QrCode.InfoGroup"))
            try openRowMenu(runtime)
            let rowMenu = calls.menu
            XCTAssertEqual(rowMenu.map(\.reply.text), ["share", "copyLink", "saveImage", "copyImage"])
            XCTAssertEqual(rowMenu.compactMap(\.icon), ["menu_share", "menu_copy_link", "menu_save_as", "menu_copy_media"])
            XCTAssertEqual(calls.menuEvent, "picked")
            calls.menu = []
            XCTAssertTrue(runtime.handle("rightButton"))
            XCTAssertEqual(calls.menu, rowMenu)
            XCTAssertEqual(runtime.value(of: "isChannel"), .bool(isChannel))
            XCTAssertTrue(calls.results.isEmpty)
        }
    }

    func testCopyAndSaveKeepTheModalOpen() throws {
        let calls = Calls()
        let runtime = try make(calls)
        try openRowMenu(runtime)
        for id in ["copyLink", "saveImage", "copyImage", "unknown"] {
            XCTAssertTrue(runtime.handle(calls.menuEvent, [.string(id)]))
        }
        XCTAssertEqual(calls.effects, ["copy link", "Share.Link.Copied", "save image", "copy image"])
        XCTAssertEqual(calls.imageCopiedEvent, "imageCopied")
        XCTAssertTrue(runtime.handle(calls.imageCopiedEvent))
        XCTAssertEqual(calls.effects.last, "Context.Alert.Copied")
        XCTAssertTrue(calls.results.isEmpty)
        XCTAssertEqual(runtime.value(of: "isChannel"), .bool(false))
    }

    func testShareWaitsForSuccessfulExportFromBothEntryPoints() throws {
        for fromMenu in [false, true] {
            let calls = Calls()
            let runtime = try make(calls, isChannel: true)
            if fromMenu {
                try openRowMenu(runtime)
                XCTAssertTrue(runtime.handle(calls.menuEvent, [.string("share")]))
            } else {
                XCTAssertTrue(runtime.handle("primary"))
            }
            XCTAssertEqual(calls.effects, ["prepare share"])
            XCTAssertTrue(calls.results.isEmpty)
            XCTAssertEqual(calls.shareReadyEvent, "shareReady")
            XCTAssertTrue(runtime.handle(calls.shareReadyEvent))
            XCTAssertEqual(calls.results, [.string("share")])
            XCTAssertEqual(runtime.value(of: "isChannel"), .bool(true))
        }
    }
}
