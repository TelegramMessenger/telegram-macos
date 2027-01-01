#if !APP_STORE
import Foundation
import ColorPalette
import InputDataUI
import LoomCompilerServer
import LoomCompilerXPC
import LoomDeveloperBridge
import LoomTelegram
import LoomUI
import PlatformServices
import XCTest
@testable import SettingsUI

final class SkinToolFlowTests: XCTestCase {
    static let squareBubble = """
    component BubbleFrame(b, m, flip = true, torn = false, fly = nil, selected = false) {
        ZStack(alignment: .topLeading) {
            if startsWith(b.fm, "#") { BubbleFill(c: b.fm, w: b.w, h: b.h).animation(m) }
            else { Image(b.fill).contentMode(b.fm).frame(width: b.w, height: b.h).animation(m) }
        }.frame(width: b.w, height: b.h).cornerRadius(4).clip()
            .offset(x: torn ? 0 : b.x, y: torn ? 0 : b.y).flipsForRightToLeft(flip).animation(torn ? nil : m)
    }
    """

    private var root: URL!, skins: TelegramSkins!, drafts: DeveloperDirectory!
    private let profile = "skin-tool-tests-" + UUID().uuidString.prefix(8).lowercased()
    private func setProfile(_ value: String?) {
        #if os(Windows)
        _putenv_s("TG_ISOLATED_PROFILE", value ?? "")
        #else
        if let value { setenv("TG_ISOLATED_PROFILE", value, 1) } else { unsetenv("TG_ISOLATED_PROFILE") }
        #endif
    }
    private let savedBundle = TelegramSkins.officialBundle, savedSnapshot = TelegramSkins.snapshotContext

    override func setUpWithError() throws {
        setProfile(profile)
        root = FileManager.default.temporaryDirectory.appendingPathComponent(profile, isDirectory: true)
        let official = root.appendingPathComponent("Official/OfficialSkins", isDirectory: true)
        try FileManager.default.createDirectory(at: official, withIntermediateDirectories: true)
        var repo = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { repo.deleteLastPathComponent() }
        for id in ["desktop-base", "tdesktop"] {
            let files = try LoomSkinFolder.read(repo.appendingPathComponent("skins/\(id)"), limit: LoomSkinFolder.maximumFolderBytes)
            try LoomSkinFolder.data(LoomSkinFolder.package(files)).write(to: official.appendingPathComponent("\(id).tgskin"))
        }
        TelegramSkins.officialBundle = try XCTUnwrap(Bundle(url: root.appendingPathComponent("Official")))
        TelegramSkins.snapshotContext = { (LoomUIContext(theme: .light, localize: { $0 }), [(name: "Day", theme: .light), (name: "Night", theme: .dark)]) }
        skins = TelegramSkins()
        let service = HeadlessIsolatedHelpers.service(.loomCompile) { request, _ in LoomCompileService.answer(request) }
        skins.compiler = LoomCompilerClient { service }
        skins.install(LoomScreenResolver(directory: root.appendingPathComponent("Loom", isDirectory: true), prelude: LoomPrelude.telegram))
        drafts = try DeveloperDirectory.privateFolder(root.appendingPathComponent("Drafts", isDirectory: true))
    }

    override func tearDownWithError() throws {
        LoomScreenResolver.activeSkin = nil
        TelegramSkins.officialBundle = savedBundle
        TelegramSkins.snapshotContext = savedSnapshot
        for key in ["selected", "installed"] { UserDefaults.standard.removeObject(forKey: "Telegram.Skins." + profile + "." + key) }
        setProfile(nil)
        try? FileManager.default.removeItem(at: root)
    }

    private func call(_ method: DeveloperMethod, _ params: [String: String] = [:], file: StaticString = #filePath, line: UInt = #line) throws -> [String: Any] {
        try method.validate(params)
        let done = expectation(description: method.rawValue)
        var outcome: Result<Any, Error>?
        try skins.perform(method, params: params, drafts: drafts) { result in
            outcome = Result { try result() }
            DispatchQueue.main.async { done.fulfill() }
        }
        wait(for: [done], timeout: 180)
        let value = try XCTUnwrap(outcome, file: file, line: line).get()
        return try XCTUnwrap(value as? [String: Any], file: file, line: line)
    }

    func testAnAgentMakesASkinLiveFixesItsErrorsAndReturnsToTheUserChoice() throws {
        var reply = try call(.skin_create, ["skin": "square", "template": "desktop-base", "title": "Square"])
        XCTAssertEqual(reply["valid"] as? Bool, true, "\(reply["failures"] ?? "") \(reply["transaction"] ?? "")")
        XCTAssertEqual(reply["extends"] as? String, "desktop-base")
        reply = try call(.skin_list)
        XCTAssertEqual(reply["drafts"] as? [String], ["square"])
        XCTAssertEqual(reply["selected"] as? String, "builtin")
        XCTAssertTrue(reply["previewing"] is NSNull)
        XCTAssertEqual(reply["official"] as? [String], ["desktop-base", "tdesktop"])

        reply = try call(.skin_contracts, ["query": "bubble background", "skin": "square"])
        let contract = try XCTUnwrap((reply["contracts"] as? [[String: Any]])?.first { $0["name"] as? String == "BubbleFrame" })
        XCTAssertEqual(contract["signature"] as? String, "BubbleFrame(b, m, flip = true, torn = false, fly = nil, selected = false)")
        XCTAssertEqual(contract["implementedBy"] as? String, "builtin")
        XCTAssertEqual(contract["protected"] as? Bool, false)

        let broken = Self.squareBubble.replacingOccurrences(of: ".cornerRadius(4)", with: ".cornerRadius(4")
        reply = try call(.skin_override, ["skin": "square", "component": "BubbleFrame", "source": broken])
        XCTAssertEqual(reply["valid"] as? Bool, false)
        let problem = try XCTUnwrap((reply["problems"] as? [[String: Any]])?.first)
        XCTAssertEqual(problem["key"] as? String, "component.BubbleFrame")
        XCTAssertEqual(problem["kind"] as? String, "component")
        XCTAssertTrue((2...10).contains(try XCTUnwrap(problem["line"] as? Int)), "\(problem)")
        XCTAssertNotNil(problem["excerpt"] as? String)
        XCTAssertEqual((reply["transaction"] as? [String: Any])?["passed"] as? Bool, false)
        XCTAssertEqual(try call(.skin_validate, ["skin": "square"])["valid"] as? Bool, true)

        reply = try call(.skin_override, ["skin": "square", "component": "BubbleFrame", "source": Self.squareBubble])
        XCTAssertEqual(reply["valid"] as? Bool, true, "\(reply["failures"] ?? "")")
        XCTAssertEqual(reply["live"] as? Bool, false)
        reply = try call(.skin_set_tokens, ["skin": "square", "style": ##"{"palette":{"day":{"accent":"#7347BE"},"night":{"accent":"#C3A4FF"}}}"##,
                                            "theme": ##"{"icons":{"chat_header_translate":"accentIcon"}}"##])
        XCTAssertEqual(reply["valid"] as? Bool, true, "\(reply["failures"] ?? "")")
        reply = try call(.skin_override, ["skin": "square", "component": "ModalChromeFooter", "source": "component ModalChromeFooter(f, width, cancel = \"\") { Spacer() }"])
        XCTAssertEqual(reply["valid"] as? Bool, false)
        XCTAssertTrue(((reply["failures"] as? [String: String])?["component.ModalChromeFooter"] ?? "").contains("only official skins"))
        XCTAssertEqual(try call(.skin_override, ["skin": "square", "component": "ModalChromeFooter", "source": ""])["valid"] as? Bool, true)

        reply = try call(.skin_preview, ["skin": "square"])
        XCTAssertEqual(reply["preview"] as? String, "square")
        XCTAssertEqual(reply["follows"] as? Bool, true)
        let applied = try XCTUnwrap(LoomScreenResolver.activeSkin?())
        XCTAssertTrue(applied.prelude?.contains("b.h).cornerRadius(4).clip()") == true)
        XCTAssertFalse(applied.protectedPrelude?.contains("b.h).cornerRadius(4).clip()") ?? false)
        let activated = skins.resolve(.defaultTheme).settings
        XCTAssertEqual(activated.palette.accent.hexString, "#7347BE")
        XCTAssertTrue(skins.resolve(activated).skinned)
        XCTAssertTrue(skins.resolve(activated.selectingLocalPalette(whitePalette)).settings.palette === whitePalette)
        reply = try call(.skin_list)
        XCTAssertEqual(reply["previewing"] as? String, "square")
        XCTAssertEqual(reply["selected"] as? String, "builtin")
        XCTAssertEqual(reply["active"] as? String, "square")

        reply = try call(.skin_set_tokens, ["skin": "square", "style": ##"{"palette":{"day":{"accent":"#2E7D32"}}}"##])
        XCTAssertEqual(reply["live"] as? Bool, true)
        XCTAssertEqual(skins.resolve(.defaultTheme).settings.palette.accent.hexString, "#2E7D32")
        reply = try call(.skin_add_screen, ["skin": "square", "screen": "drawer", "slot": "chatList.leading",
                                            "source": "import skin\nButton { Text(\"Saved Messages\").font(.row).color(.text) }.onTap { skin.open(\"saved\") }.id(\"saved\").padding(h: pageInset, top: 20)"])
        XCTAssertEqual(reply["live"] as? Bool, true, "\(reply["failures"] ?? "") \(reply["transaction"] ?? "")")
        XCTAssertTrue(LoomSkinHost.slots.contains("chatList.leading"))

        #if os(macOS)
        reply = try call(.skin_screenshot, ["skin": "square", "screens": "drawer"])
        XCTAssertEqual(reply["order"] as? [String], ["drawer Day", "drawer Night"])
        let images = try XCTUnwrap(reply["images"] as? [[String: String]])
        XCTAssertEqual(images.count, 2)
        for image in images {
            let png = try XCTUnwrap(Data(base64Encoded: try XCTUnwrap(image["base64"])))
            XCTAssertEqual(Array(png.prefix(8)), [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        }
        #endif
        let export = try call(.skin_export, ["skin": "square"])
        XCTAssertEqual(export["folder"] as? String, "square")
        let files = try XCTUnwrap(export["files"] as? [String: String])
        XCTAssertNotNil(files["manifest.json"])
        XCTAssertNotNil(files["components/BubbleFrame.loom"])

        reply = try call(.skin_reset)
        XCTAssertEqual(reply["selected"] as? String, "builtin")
        XCTAssertNil(LoomScreenResolver.activeSkin?())
        XCTAssertFalse(LoomSkinHost.slots.contains("chatList.leading"))
        XCTAssertTrue(try call(.skin_list)["previewing"] is NSNull)
        reply = try call(.skin_set_tokens, ["skin": "square", "style": ##"{"tokens":{"cardCornerRadius":12}}"##])
        XCTAssertEqual(reply["live"] as? Bool, false)
        XCTAssertNil(LoomScreenResolver.activeSkin?())

        XCTAssertThrowsError(try call(.skin_delete, ["skin": "desktop-base"]))
        XCTAssertEqual(try call(.skin_delete, ["skin": "square"])["deleted"] as? String, "square")
        XCTAssertEqual(try call(.skin_list)["drafts"] as? [String], [])
        XCTAssertEqual(UserDefaults.standard.string(forKey: "Telegram.Skins." + profile + ".selected") ?? "builtin", "builtin")
    }

    func testDeletingThePreviewedDraftEndsThePreview() throws {
        XCTAssertEqual(try call(.skin_create, ["skin": "mint", "template": "empty", "brief": "airy mint"])["valid"] as? Bool, true)
        XCTAssertEqual(try call(.skin_preview, ["skin": "mint"])["preview"] as? String, "mint")
        XCTAssertNotNil(LoomScreenResolver.activeSkin?())
        XCTAssertEqual(try call(.skin_delete, ["skin": "mint"])["selected"] as? String, "builtin")
        XCTAssertNil(LoomScreenResolver.activeSkin?())
        XCTAssertTrue(try call(.skin_list)["previewing"] is NSNull)
    }

    private func loaded(_ id: String?, url: URL? = nil, action: String, name: String = "") -> String? {
        let done = expectation(description: action)
        var refusal: String?
        skins.load(id, url: url, action: action, name: name) { refusal = $0; done.fulfill() }
        wait(for: [done], timeout: 60)
        return refusal
    }

    func testARefusedImportKeepsTheCurrentSkin() throws {
        for (id, count) in [("kept", 1), ("crowded", LoomSkinPackage.maxComponents + 1)] {
            let file = root.appendingPathComponent(id + ".tgskin")
            let parts = (1...count).map { ("Part\($0)", "component Part\($0)() { Rect() }") }
            try JSONSerialization.data(withJSONObject: ["manifest": ["id": id, "name": id, "author": "Test", "version": 1, "minimumBuild": 0, "maximumBuild": 99999999, "minimumLoom": 1, "maximumLoom": 99],
                                                        "components": Dictionary(uniqueKeysWithValues: parts)]).write(to: file)
            XCTAssertEqual(loaded(nil, url: file, action: "import")?.contains("at most \(LoomSkinPackage.maxComponents) components"), id == "kept" ? nil : true)
            XCTAssertEqual(skins.selected?.manifest.id, "kept")
        }
        XCTAssertEqual(LoomScreenResolver.activeSkin?()?.source.lastPathComponent, "kept.tgskin")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: XCTUnwrap(skins.folder).path).filter { $0.hasSuffix(".tgskin") }, ["kept.tgskin"])
    }

    func testOfficialSkinsAreListedWhileTheCompilerIsBusy() throws {
        let preview = try skins.compileLayers(Data(contentsOf: root.appendingPathComponent("Official/OfficialSkins/tdesktop.tgskin")), official: true, folder: root).package.preview
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let refuse = { () -> Result<Data, IsolatedFailureCode> in gate.wait(); gate.signal(); return .failure(.cancelled) }
        let service = HeadlessIsolatedHelpers.service(.loomCompile) { _, _ in refuse() }
        for choosing in [false, true] {
            let skins = TelegramSkins(), listed = expectation(description: "choosing: \(choosing)")
            listed.assertForOverFulfill = false
            skins.compiler = LoomCompilerClient { service }
            skins.install(LoomScreenResolver(directory: root.appendingPathComponent("Loom", isDirectory: true), prelude: LoomPrelude.telegram))
            if choosing { skins.load("tdesktop") }
            let stop = skins.observeCatalog { catalog in
                guard case let .record(state) = catalog, state["busy"] == .bool(choosing), case let .record(item)? = state["items"]?.asList?.first else { return }
                XCTAssertEqual([item["id"], item["preview"]], [.string("tdesktop"), preview])
                listed.fulfill()
            }
            defer { stop() }
            wait(for: [listed], timeout: 10)
        }
    }

    func testTheFirstStartAfterAnUpdateShowsTheSkinOfTheLastOne() throws {
        let savedStamp = TelegramSkins.launchStamp
        defer { TelegramSkins.launchStamp = savedStamp }
        let signer = LoomOverrideSigner { Data(repeating: 7, count: LoomOverrideSigner.keyLength) }
        func started(build: Int, _ compiler: LoomCompilerClient) -> TelegramSkins {
            TelegramSkins.launchStamp = { "build \(build)" }
            let skins = TelegramSkins()
            (skins.build, skins.compiler) = (build, compiler)
            skins.install(LoomScreenResolver(directory: root.appendingPathComponent(profile, isDirectory: true), prelude: LoomPrelude.telegram, signer: signer))
            return skins
        }
        let before = started(build: 1, skins.compiler), chosen = expectation(description: "chosen")
        defer { before.launchFolder.map { try? FileManager.default.removeItem(at: $0) } }
        before.load("tdesktop") { XCTAssertNil($0); chosen.fulfill() }
        wait(for: [chosen], timeout: 60)
        before.queue.sync {}
        LoomScreenResolver.activeSkin = nil

        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let refuse = { () -> Result<Data, IsolatedFailureCode> in gate.wait(); gate.signal(); return .failure(.cancelled) }
        let busy = HeadlessIsolatedHelpers.service(.loomCompile) { _, _ in refuse() }
        let after = started(build: 2, LoomCompilerClient { busy })
        XCTAssertTrue(after.launch())
        XCTAssertEqual(after.selected?.manifest.id, "tdesktop")
    }

    func testLocalProjectAcceptsLiveEditsAndFallsBackToBuiltInOnDelete() throws {
        XCTAssertNil(loaded("builtin", action: "create", name: "Paper"))
        let skin = try XCTUnwrap(skins.selected), folder = try XCTUnwrap(skins.folder)
        let files = try LoomSkinFolder.read(folder.appendingPathComponent(skin.manifest.id + ".source"))
        let project = try SkinProject(skin, files: files, folder: folder)
        skins.project = project
        XCTAssertEqual(try call(.skin_set_tokens, ["skin": project.id, "style": #"{"tokens":{"cardCornerRadius":12}}"#])["live"] as? Bool, true)
        skins.manage("delete", id: project.id, name: "", context: nil, window: nil)
        XCTAssertNil(skins.selected)
    }
}
#endif
