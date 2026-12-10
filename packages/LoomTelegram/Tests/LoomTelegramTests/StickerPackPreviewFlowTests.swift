import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class StickerPackPreviewFlowTests: XCTestCase {
    private final class Harness {
        private(set) var runtime: LoomRuntime!
        var calls: [String: [[Value]]] = [:]
        var update: ((Value) -> Void)?

        init(emoji: Bool = false, mode: String = "install", premium: Bool = false, environment: LoomEnvironment? = nil) throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("EntertainmentUI/Sources/EntertainmentUI/Loom/stickers.set.loom"), encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            XCTAssertEqual(document.meta["width"], .int(350))
            XCTAssertEqual(document.meta["titleState"], .string("header"))
            XCTAssertEqual(document.meta["analytics"], .string("stickers.set"))
            XCTAssertEqual(document.meta["rightButton"], .string("more"))
            XCTAssertEqual(document.meta["buttonState"], .string("button"))

            libraries.implementSource("stickerPreview.packs") { [weak self] args, _, update in
                self?.calls["packs", default: []].append(args)
                self?.update = update
                return {}
            }
            libraries.implementSource("stickerPreview.chat") { _, _, update in
                update(.record(["canSend": .bool(true), "canSchedule": .bool(true)]))
                return {}
            }
            libraries.implementSource("account.isPremium") { _, _, update in
                update(.bool(premium))
                return {}
            }
            let actions = LoomTelegramLibraries.stickerPreview.functions.filter { $0.kind == .action }.map(\.name)
            for action in actions + ["ui.done", "ui.alert", "ui.info", "ui.menu", "ui.confirm"] {
                libraries.implementAction(action) { [weak self] args, _ in
                    self?.calls[action, default: []].append(args)
                }
            }

            runtime = LoomRuntime(document: document, environment: environment, initialState: ["emoji": .bool(emoji), "mode": .string(mode), "linkPrefix": .string("https://t.me/")], lazy: false, libraries: libraries, trust: .app)
            XCTAssertTrue(runtime.handle("appear"))
            runtime.activateSources()
            _ = runtime.flush()
        }

        func load(_ packs: [Value]) {
            update?(.record(["status": .string(packs.isEmpty ? "missing" : "loaded"), "packs": .list(packs)]))
            _ = runtime.flush()
        }

        func element(_ id: String) -> Element? {
            _ = runtime.flush()
            func find(_ element: Element) -> Element? {
                if element.style.id == id { return element }
                return element.children.lazy.compactMap(find).first
            }
            return find(runtime.root)
        }

        var buttonHidden: Bool {
            _ = runtime.flush()
            guard case let .record(r)? = runtime.value(of: "button") else { return false }
            return r["hidden"]?.isTruthy ?? false
        }

        var buttonTitle: String? {
            guard case let .record(button)? = runtime.value(of: "button") else { return nil }
            return button["title"]?.asString
        }

        func handle(_ name: String) {
            XCTAssertTrue(runtime.handle(name))
            _ = runtime.flush()
        }

        func tap(_ id: String, menu: Bool = false) throws {
            let element = try XCTUnwrap(element(id), id)
            let action = try XCTUnwrap(menu ? element.style.onMenu : element.style.onTap, id)
            runtime.perform(action: action, on: element)
            _ = runtime.flush()
        }
    }

    private func file(_ id: String, premium: Bool = false, mask: Bool = false) -> Value {
        .record([
            "id": .string(id), "media": .string("packFile:" + id), "preview": .string("packPremium:" + id),
            "effect": .string("packEffect:" + id), "width": .int(60), "height": .int(60), "label": .string("🦊"),
            "previewWidth": .int(100), "previewHeight": .int(100), "effectWidth": .int(150), "effectHeight": .int(150),
            "premium": .bool(premium), "mask": .bool(mask),
        ])
    }

    private func pack(_ id: String, installed: Bool = false, own: Bool = false, files: [Value]? = nil) -> Value {
        .record([
            "id": .string(id), "title": .string("Pack " + id), "name": .string("pack" + id),
            "installed": .bool(installed), "own": .bool(own), "files": .list(files ?? [file("7")]),
        ])
    }

    func testLoadingMissingAndSinglePackInstall() throws {
        let missing = try Harness()
        XCTAssertTrue(missing.buttonHidden)
        missing.load([])
        XCTAssertEqual(missing.calls["ui.info"], [[.string("StickerSet.DontExist")]])
        XCTAssertEqual(missing.calls["ui.done"], [[]])

        let preview = try Harness()
        preview.load([pack("1")])
        XCTAssertEqual(preview.runtime.value(of: "header"), .string("Pack 1"))
        XCTAssertFalse(preview.buttonHidden)
        preview.handle("primary")
        XCTAssertEqual(preview.calls["stickerPreview.install"], [[.list([.string("1")])]])
        XCTAssertEqual(preview.calls["ui.done"], [[.bool(true)]])
        XCTAssertEqual(preview.calls["ui.alert"]?.first?.first, .string("StickerPack.Added.Info"))
    }

    func testSingleEmojiPackButtonCountsEmoji() throws {
        let preview = try Harness(emoji: true, environment: EnglishFlowEnvironment())
        let files = (1...68).map { file(String($0)) }
        preview.load([pack("1", files: files)])
        XCTAssertFalse(preview.buttonHidden)
        XCTAssertEqual(preview.buttonTitle, "ADD 68 EMOJI")
    }

    func testMultipleEmojiPacksInstallOnlyTheRemainingSets() throws {
        let preview = try Harness(emoji: true, environment: EnglishFlowEnvironment())
        preview.load([pack("1", installed: true), pack("2"), pack("3")])
        XCTAssertEqual(preview.runtime.value(of: "header"), .string("StickerPack.Emoji"))
        XCTAssertEqual(preview.buttonTitle, "ADD 2 EMOJI PACKS")
        XCTAssertNil(preview.element("install.1"))
        try preview.tap("install.2")
        XCTAssertNil(preview.element("install.2"))
        XCTAssertEqual(preview.runtime.value(of: "installedLocally"), .list([.string("2")]))
        XCTAssertFalse(preview.buttonHidden)
        XCTAssertEqual(preview.buttonTitle, "ADD 1 EMOJI PACK")
        preview.handle("primary")
        XCTAssertEqual(preview.calls["stickerPreview.install"], [[.list([.string("2")])], [.list([.string("3")])]])
        XCTAssertEqual(preview.calls["ui.done"], [[.bool(true)]])
    }

    func testGroupSelectionReturnsWithoutMutatingAccountPacks() throws {
        let set = try Harness(emoji: true, mode: "groupSet")
        set.load([pack("1")])
        try set.tap("install.1")
        XCTAssertEqual(set.calls["ui.done"], [[.bool(true)]])
        XCTAssertNil(set.calls["stickerPreview.install"])

        let removal = try Harness(emoji: true, mode: "groupRemove")
        removal.load([pack("1", installed: true)])
        XCTAssertFalse(removal.buttonHidden)
        removal.handle("primary")
        XCTAssertEqual(removal.calls["ui.done"], [[.bool(true)]])
        XCTAssertNil(removal.calls["stickerPreview.archive"])
    }

    func testSharingKeepsPackOrderAndArchiveReportsTheResult() throws {
        let share = try Harness()
        share.load([pack("1"), pack("2")])
        share.handle("rightButton")
        XCTAssertEqual(share.calls["ui.menu"]?.first?.first, .string("packAction"))
        XCTAssertTrue(share.runtime.handle("packAction", [.string("share")]))
        XCTAssertEqual(share.calls["stickerPreview.share"], [[.string("https://t.me/addstickers/pack1\nhttps://t.me/addstickers/pack2")]])
        XCTAssertEqual(share.calls["ui.done"], [[]])

        let installed = try Harness()
        installed.load([pack("1", installed: true)])
        XCTAssertTrue(installed.buttonHidden)
        installed.handle("rightButton")
        XCTAssertTrue(installed.runtime.handle("packAction", [.string("remove")]))
        XCTAssertEqual(installed.calls["stickerPreview.archive"], [[.string("1")]])
        XCTAssertEqual(installed.calls["ui.done"], [[.bool(true)]])
    }

    func testSendMenuAndPremiumPreview() throws {
        let preview = try Harness()
        let paid = file("8", premium: true)
        preview.load([pack("1", files: [file("7"), paid, file("9", mask: true)])])
        try preview.tap("sticker.1.9")
        XCTAssertNil(preview.calls["stickerPreview.send"])
        let tile = try XCTUnwrap(preview.element("sticker.1.7"))
        preview.runtime.perform(action: try XCTUnwrap(tile.style.onLongPress), on: tile)
        XCTAssertEqual(preview.calls["stickerPreview.peek"], [[]])
        try preview.tap("sticker.1.7", menu: true)
        XCTAssertTrue(preview.runtime.handle("stickerAction", [.string("schedule")]))
        try preview.tap("sticker.1.7")
        XCTAssertEqual(preview.calls["stickerPreview.send"], [[.string("sent"), .string("1"), .string("7"), .bool(false), .bool(true)]])
        XCTAssertTrue(preview.runtime.handle("sent", [.bool(false)]))
        XCTAssertNil(preview.calls["ui.done"])

        try preview.tap("sticker.1.8")
        XCTAssertEqual(preview.runtime.value(of: "premium"), paid)
        XCTAssertTrue(preview.buttonHidden)
        try preview.tap("dismissPremium")
        XCTAssertEqual(preview.runtime.value(of: "premium"), .null)
        try preview.tap("sticker.1.8")
        try preview.tap("unlockPremium")
        XCTAssertEqual(preview.calls["stickerPreview.premium"], [[.string("stickers")]])
        XCTAssertEqual(preview.runtime.value(of: "premium"), .null)
        XCTAssertTrue(preview.runtime.handle("sent", [.bool(true)]))
        XCTAssertEqual(preview.calls["ui.done"], [[]])
    }

    func testEmojiInsertionAndUpgrade() throws {
        let unlocked = try Harness(emoji: true, premium: true)
        unlocked.load([pack("1")])
        try unlocked.tap("emoji.1.7")
        XCTAssertEqual(unlocked.calls["stickerPreview.insertEmoji"], [[.string("sent"), .string("1"), .string("7")]])
        XCTAssertTrue(unlocked.runtime.handle("sent", [.bool(true)]))
        XCTAssertEqual(unlocked.calls["ui.done"], [[]])

        let locked = try Harness(emoji: true)
        locked.load([pack("1")])
        try locked.tap("emoji.1.7")
        XCTAssertEqual(locked.calls["ui.alert"], [[.string("EmojiPack.PremiumAlert"), .string(""), .string("unlockEmoji")]])
        XCTAssertTrue(locked.runtime.handle("unlockEmoji"))
        XCTAssertEqual(locked.calls["stickerPreview.premium"], [[.string("emoji")]])
        XCTAssertNil(locked.calls["ui.done"])
    }

    func testOwnedPackRenameReorderAndDelete() throws {
        let preview = try Harness()
        let a = file("7")
        let b = file("8")
        preview.load([pack("1", installed: true, own: true, files: [a, b])])
        XCTAssertFalse(preview.buttonHidden)
        preview.handle("primary")
        XCTAssertEqual(preview.runtime.value(of: "editing"), .bool(true))
        XCTAssertTrue(preview.runtime.handle("dragSticker", [pack("1"), a, .int(70), .int(0), .bool(false)]))
        XCTAssertEqual(preview.runtime.value(of: "dragging"), .string("7"))
        XCTAssertTrue(preview.runtime.handle("dragSticker", [pack("1"), a, .int(70), .int(0), .bool(true)]))
        XCTAssertEqual(preview.calls["stickerPreview.reorder"], [[.string("1"), .string("7"), .int(1)]])
        XCTAssertEqual(preview.runtime.value(of: "packs"), .list([pack("1", installed: true, own: true, files: [b, a])]))
        XCTAssertFalse(preview.buttonHidden)
        preview.handle("primary")
        XCTAssertEqual(preview.runtime.value(of: "editing"), .bool(false))

        preview.handle("rightButton")
        XCTAssertTrue(preview.runtime.handle("packAction", [.string("rename")]))
        XCTAssertEqual(preview.calls["stickerPreview.rename"], [[.string("renamedPack"), .string("1"), .string("Pack 1")]])
        XCTAssertTrue(preview.runtime.handle("renamedPack", [.string("Renamed")]))
        XCTAssertEqual(preview.runtime.value(of: "header"), .string("Renamed"))

        try preview.tap("sticker.1.7", menu: true)
        XCTAssertTrue(preview.runtime.handle("stickerAction", [.string("delete")]))
        XCTAssertEqual(preview.calls["stickerPreview.deleteFile"], [[.string("deletedFile"), .string("1"), .string("7")]])
        XCTAssertTrue(preview.runtime.handle("deletedFile", [.bool(true)]))
        XCTAssertNil(preview.element("sticker.1.7"))
        preview.handle("rightButton")
        XCTAssertTrue(preview.runtime.handle("packAction", [.string("delete")]))
        XCTAssertEqual(preview.calls["ui.confirm"]?.first?.first, .string("deletePackConfirmed"))
        XCTAssertNil(preview.calls["stickerPreview.deletePack"])
        XCTAssertTrue(preview.runtime.handle("deletePackConfirmed"))
        XCTAssertEqual(preview.calls["stickerPreview.deletePack"], [[.string("1")]])
        XCTAssertEqual(preview.calls["ui.done"], [[]])
    }

    func testCreateExistingAndReplaceReloadOnlyOnSuccess() throws {
        let preview = try Harness()
        preview.load([pack("1", own: true)])
        try preview.tap("addSticker")
        XCTAssertEqual(preview.calls["ui.menu"]?.last?.first, .string("addSticker"))
        XCTAssertTrue(preview.runtime.handle("addSticker", [.string("create")]))
        XCTAssertTrue(preview.runtime.handle("addSticker", [.string("existing")]))
        try preview.tap("sticker.1.7", menu: true)
        XCTAssertTrue(preview.runtime.handle("stickerAction", [.string("replace")]))
        XCTAssertEqual(preview.calls["stickerPreview.editFile"], [
            [.string("editedFile"), .string("1"), .string("create"), .string("")],
            [.string("editedFile"), .string("1"), .string("existing"), .string("")],
            [.string("editedFile"), .string("1"), .string("replace"), .string("7")],
        ])
        XCTAssertTrue(preview.runtime.handle("editedFile", [.string("create"), .bool(false)]))
        XCTAssertEqual(preview.runtime.value(of: "revision"), .int(0))
        XCTAssertEqual(preview.calls["ui.alert"]?.last, [.string("UnknownError")])
        XCTAssertTrue(preview.runtime.handle("editedFile", [.string("replace"), .bool(true)]))
        _ = preview.runtime.flush()
        XCTAssertEqual(preview.runtime.value(of: "revision"), .int(1))
        XCTAssertEqual(preview.calls["packs"], [[.int(0)], [.int(1)]])
        XCTAssertEqual(preview.calls["ui.alert"]?.last, [.string("StickerPack.PreviewModalController.StickerUpdated")])
    }
}
