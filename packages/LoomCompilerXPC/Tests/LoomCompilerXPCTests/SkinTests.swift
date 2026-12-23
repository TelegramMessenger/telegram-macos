import Foundation
import LoomCompiler
import LoomCompilerServer
@testable import LoomCompilerXPC
import LoomCore
import LoomTelegram
import LoomTools
import LoomUI
import XCTest

extension LoomCompilerXPCTests {
    func skinData(_ fields: [String: Any] = [:]) throws -> Data {
        var data: [String: Any] = ["manifest": ["id": "sample", "name": "Sample", "author": "Test", "version": 1,
                                               "minimumBuild": 10, "maximumBuild": 20, "minimumLoom": 1, "maximumLoom": 10]]
        data.merge(fields) { _, new in new }
        return try JSONSerialization.data(withJSONObject: data)
    }

    func testSkinPreviewCarriesOnlyTheTokensItsCardDraws() throws {
        let style: [String: Any] = [
            "tokens": ["bubbleRadius": 12, "cardCornerRadius": 8],
            "day": ["card": "#FFFFFF", "accent": "#168ACD", "text": "#000000"],
            "night": ["card": "#17212B"],
            "palette": ["day": ["bubbleBackground_incoming": "#FFFFFF", "bubbleBackground_outgoing": "#EFFDDECC", "grayText": "#999999"]],
            "wallpaper": ["day": ["colors": ["#DBDDBB", "#6BA587", "#D5D88D", "#88B884"], "rotation": 45], "night": ["colors": ["#0E1621"]]],
        ]
        let package = try client.compileSkin(skinData(["style": style]), build: 15)
        XCTAssertEqual(package.preview, [
            "day": ["colors": ["card": "#FFFFFF", "accent": "#168ACD"],
                    "palette": ["bubbleBackground_incoming": "#FFFFFF", "bubbleBackground_outgoing": "#EFFDDECC"],
                    "wallpaper": ["#DBDDBB", "#6BA587", "#D5D88D", "#88B884"], "rotation": 45],
            "night": ["colors": ["card": "#17212B"], "palette": .record(LoomRecord()), "wallpaper": ["#0E1621"], "rotation": 0],
            "bubbleRadius": 12,
        ])
        let empty: Value = ["colors": .record(LoomRecord()), "palette": .record(LoomRecord()), "wallpaper": .list([]), "rotation": 0]
        XCTAssertEqual(try client.compileSkin(skinData(), build: 15).preview, ["day": empty, "night": empty, "bubbleRadius": .null])
    }

    func testSkinXPCRejectsIncompatibleBinaryAndOversizeInput() throws {
        XCTAssertThrowsError(try client.compileSkin(skinData(), build: 21))
        XCTAssertThrowsError(try client.compileSkin(Data(repeating: 0, count: LoomSkinPackage.maxInput + 1), build: 12))
        for attack in [["code.loomb": "abc"], ["a": "a\u{0}b"], ["../abc": "Text(1)"]] {
            XCTAssertThrowsError(try client.compileSkin(skinData(["screens": attack]), build: 15))
        }
        XCTAssertThrowsError(try client.compileSkin(skinData(["bytecode": "abcd"]), build: 15))
        XCTAssertThrowsError(try client.compileSkin(skinData(["assets": ["logo": ["width": 257, "height": 1, "rgba": "AQIDBA=="]]]), build: 15))
        XCTAssertThrowsError(try client.compileSkin(skinData(["style": ["settingsOrder": ["privacy", "privacy"]]]), build: 15))
        XCTAssertThrowsError(try client.compileSkin(skinData(["style": ["tokens": ["rowInset": -1]]]), build: 15))
    }

    func testSkinCheckRunsTheServiceCompileAndTheClientValidation() throws {
        let refused = try LoomSkinPackage.chain([(try skinData(["style": ["tokens": ["unknownToken": 1]]]), true)])
        XCTAssertThrowsError(try LoomCompileService.compiledSkin(refused, build: 15)) { error in
            XCTAssertTrue(String(describing: error).contains("Remove unknown token unknownToken"))
        }
        let screens = try LoomSkinPackage.chain([(try skinData(["style": ["presentations": ["chat.history": "sheet"]]]), true)])
        XCTAssertThrowsError(try LoomCompileService.compiledSkin(screens, build: 15))
        let reply = try LoomCompileService.compiledSkin(try LoomSkinPackage.chain([(try skinData(), true)]), build: 15)
        XCTAssertEqual(try LoomSkinPackage.compiled(reply, build: 15).manifest.id, "sample")
        XCTAssertThrowsError(try LoomSkinPackage.compiled(reply, build: 21))
        XCTAssertThrowsError(try LoomSkinPackage.compiled(Data(repeating: 0, count: LoomSkinPackage.maxReply + 1), build: 15))
    }

    func testSkinIsolatesFailuresAndDeniesHostEffects() throws {
        let screens = ["navigation": "import skin\nButton { Text(\"go\") }.onTap { skin.open(\"saved\") }",
                       "broken": "Text(", "bypass": "Text(\"x\").onTap { emit(\"send\") }",
                       "app": "import ui\nText(\"x\").onTap { ui.done() }", "media": "Media(\"avatar:123\")"]
        let package = try client.compileSkin(skinData(["screens": screens, "slots": ["chatList.leading": "navigation"],
                                                     "assets": ["dot": ["width": 1, "height": 1, "rgba": "AQIDBA=="]]]), build: 10)
        XCTAssertEqual(package.document("navigation")?.functions, ["skin.open"], "\(package.failures)")
        XCTAssertEqual(Set(package.failures.keys), ["bypass", "app", "broken", "media"])
        XCTAssertEqual(package.assets["dot"]?.rgba, Data([1, 2, 3, 4]))
    }

    func testSkinProtectedContractsCannotBeClaimedBySource() throws {
        let ids = ["auth.code", "passcode.coldstart", "proxy.edit", "recovery.window", "payments.web",
                   "wallet.password", "settings.privacy.messages", "stars.gift.transfer", "stars.purchase",
                   "monetization.withdraw", "ton.add_funds", "settings.skins", "settings.appearance", "ai.access"]
        let additional = ["stories.privacy", "hiddenchats.phrase", "sessions.session", "peerinfo.agentprovider.key",
                          "settings.cancelreset", "settings.autoremove", "settings.blocked", "settings.lockdown",
                          "chat.export.encrypted", "chat.dice.stake", "media.paidprice", "stories.live.starmessage",
                          "webapp.transferdata", "premium.status", "webapp.emojistatus_permission"]
        let consent = ["webapp.terms_header", "peer.permission_rights", "channel.admin", "community.admins.rights",
                       "chat.delete_group_messages", "boost.reassign", "calls.joinvoicechat", "settings.developer",
                       "report.reason", "report.detail", "main.update", "settings.aitools"]
        for protected in [ids, additional, consent] {
            let files = Dictionary(uniqueKeysWithValues: (protected + ["example"]).map { ($0, "Text(1)") })
            let package = try client.compileSkin(skinData(["replacements": files]), build: 15)
            XCTAssertEqual(Set(package.failures.keys), Set(protected))
            XCTAssertEqual(Array(package.replacements.keys), ["example"])
        }
    }

    func testSkinLayoutAndTokenComposition() throws {
        let package = try client.compileSkin(skinData(["style": ["tokens": ["rowInset": 22]],
            "components": ["SectionGap": "component SectionGap() { Spacer().frame(height: 22) }",
                           "Card": "component Card() { content }",
                           "RowTitle": "component RowTitle(text) { Text(text).onTap { emit(\"event\") } }"],
            "screens": ["main": "SectionGap()"]]), build: 20)
        XCTAssertEqual(Set(package.failures.keys), ["component.Card", "component.RowTitle"])
        XCTAssertTrue(package.prelude?.contains("let rowInset = 22") == true)
        let doc = try XCTUnwrap(package.document("main"))
        XCTAssertTrue(doc.nodes.contains { $0.prop(.height) == .constant(.int(22)) })
        XCTAssertThrowsError(try LoomComponentLayout.replacement("component SectionGap() { Text(\"x\").onTap { emit(\"x\") } }", for: "component SectionGap() { Spacer() }"))
    }

    func testSkinInfoBlocksKeepTheirMarginWhenPagesRunEdgeToEdge() throws {
        let screen = "InfoColumn(blocks: [[\"kind\": \"message\", \"id\": \"info\", \"text\": \"Hello\"]])"
        func inset(_ tokens: [String: Any]) throws -> Int? {
            let prelude = try XCTUnwrap(client.compileSkin(skinData(["style": ["tokens": tokens]]), build: 20).prelude)
            let line = prelude.split(separator: "\n").first { $0.hasPrefix("let infoInset = ") }
            XCTAssertNoThrow(try LoomCompiler.compile(screen, prelude: prelude))
            return line.flatMap { Int($0.dropFirst("let infoInset = ".count)) }
        }
        XCTAssertTrue(LoomPrelude.telegram.contains("let pageInset = 20\nlet infoInset = pageInset\n"))
        XCTAssertNil(try inset(["pageInset": 0]), "infoInset follows pageInset unless a skin sets it")
        XCTAssertEqual(try inset(["pageInset": 0, "infoInset": 24]), 24)
        for invalid in [-1, 49] {
            XCTAssertThrowsError(try client.compileSkin(skinData(["style": ["tokens": ["infoInset": invalid]]]), build: 20), "\(invalid)")
        }
    }

    func testSkinWrapsKitsWithoutReauthoringTheirActions() throws {
        let kits = ["Row", "InfoSheet", "InfoColumn", "ListPage", "ListSection", "LazySection", "SettingsPage", "FormPage", "FillPage"]
        var components = [String: String]()
        for name in kits {
            let definition = try XCTUnwrap(LoomPreludeComponents.named(name)?.definition)
            let header = definition.prefix { $0 != "{" }
            components[name] = header + "{ VStack(spacing: 0) { BuiltIn() }.padding(h: 3) }"
        }
        let package = try client.compileSkin(skinData(["components": components]), build: 15)
        XCTAssertEqual(package.failures, [:])
        let prelude = try XCTUnwrap(package.prelude)
        XCTAssertFalse(prelude.contains("BuiltIn()"))
        let screen = "Row(id: \"foo\") { Text(\"Hello\") }"
        let base = try LoomCompiler.compile(screen, prelude: LoomPrelude.telegram)
        let wrapped = try LoomCompiler.compile(screen, prelude: prelude)
        XCTAssertEqual(LoomScreenContract(base), LoomScreenContract(wrapped))
        XCTAssertNotEqual(base, wrapped)
        for invalid in ["BuiltIn(); BuiltIn()", "VStack { BuiltIn() }.onTap { emit(\"save\") }", "if true { BuiltIn() }", "Text(\"BuiltIn()\")"] {
            XCTAssertThrowsError(try LoomComponentLayout.replacement("component A() { \(invalid) }", for: "component A() { content }"))
        }
    }

    func testSkinContractAndLockPrecedeReplacement() throws {
        let input = try LoomCompiler.compile("state name = \"\"\nTextField($name)")
        XCTAssertFalse(LoomSkinPackage.permits(input, replacing: false))
        let baseline = try LoomCompiler.compile("state text = \"\"\non select(id) {}\nText(text).id(\"label\")")
        let resolver = LoomScreenResolver(directory: nil, prelude: nil)
        defer { LoomScreenResolver.activeSkin = nil }
        for (source, accepted) in [
            ("state text = \"\"\non select(id) {}\nText(text).id(\"label\")", true),
            ("state text = 1\non select(id) {}\nText(text).id(\"label\")", false),
            ("state text = \"\"\non select() {}\nText(text).id(\"label\")", false),
            ("state text = \"\"\non select(id) {}\nText(text).id(\"wrong\")", false),
            ("meta contractVersion = 2\nstate text = \"\"\non select(id) {}\nText(text).id(\"label\")", false)
        ] {
            let candidate = try LoomCompiler.compile(source)
            LoomScreenResolver.activeSkin = {
                LoomScreenResolver.Skin(prelude: nil, source: URL(fileURLWithPath: "/sample"), isLocked: { $0 == "auth.login" }, replacement: { _ in candidate }, failed: { _ in false })
            }
            XCTAssertEqual(resolver.resolve(id: "normal", bundled: baseline).1, accepted ? .skin : .bundled)
            XCTAssertEqual(resolver.resolve(id: "auth.login", bundled: baseline).1, .bundled)
            var sensitive = baseline
            sensitive.meta["sensitive"] = true
            XCTAssertEqual(resolver.resolve(id: "normal", bundled: sensitive).1, .bundled)
        }
    }
}

extension LoomCompilerXPCTests {
    private var root: URL { (0..<5).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() } }
    private var packages: URL { root.appendingPathComponent("packages") }

    func officialSkin(_ id: String) throws -> Data {
        return try LoomSkinFolder.data(LoomSkinFolder.package(LoomSkinFolder.read(root.appendingPathComponent("skins/\(id)"), limit: LoomSkinFolder.maximumFolderBytes)))
    }

    func testSkinFoldersPackLikeThePackerAndExportAsFolders() throws {
        for id in ["desktop-base", "tdesktop"] {
            let folder = root.appendingPathComponent("skins/\(id)")
            let package = try LoomSkinFolder.package(LoomSkinFolder.read(folder, limit: LoomSkinFolder.maximumFolderBytes))
            let process = Process()
            let output = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            process.arguments = ["-B", root.appendingPathComponent("skins/pack.py").path, folder.path, "--output", "-"]
            process.standardOutput = output
            try process.run()
            let packed = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let expected = try XCTUnwrap(JSONSerialization.jsonObject(with: packed) as? [String: Any])
            XCTAssertTrue(NSDictionary(dictionary: package).isEqual(to: expected), id)
            let files = try LoomSkinFolder.files(package)
            XCTAssertNil(files["skin.json"], id)
            XCTAssertNotNil(files["manifest.json"], id)
            XCTAssertTrue(NSDictionary(dictionary: try LoomSkinFolder.package(files)).isEqual(to: package), id)
        }
        let legacy = try LoomSkinFolder.files(["manifest": ["id": "legacy"], "assets": ["a": "b"], "components": ["Row": "component Row() {}"]])
        XCTAssertEqual(Set(legacy.keys), ["skin.json", "components/Row.loom"])
    }

    private func owners(_ base: [String: String], _ own: [String: String]) -> [String: String] {
        let layers = base.mapValues { _ in "desktop-base" }.merging(own.mapValues { _ in "tdesktop" }) { $1 }
        return LoomSkinContracts.all.compactMapValues { contract in LoomSkinContracts.path(contract.name).compactMap { layers[$0] }.first }
    }

    func testSkinButtonOverrideReachesEditorUnlessEditorOverridesIt() throws {
        let editor = try XCTUnwrap(LoomSkinContracts.named("RichEditorButton"))
        func override(_ name: String, _ marker: String) throws -> String {
            let contract = try XCTUnwrap(LoomSkinContracts.named(name))
            return "component \(name)(\(contract.parameters.joined(separator: ", "))) { ZStack { Text(\"\").id(\"editor.button.label\").accessibility(role: \"none\") }.id(\"\(marker)\") }"
        }
        for custom in [false, true] {
            var components = ["Button": try override("Button", "shared")]
            if custom { components[editor.name] = try override(editor.name, "specific") }
            let skin = try layer(manifest("demo", ["contracts": components.mapValues { _ in 1 }]), components: components)
            let package = try client.compileSkin(skin, build: 12)
            XCTAssertEqual(package.failures, [:])
            let document = try LoomCompiler.compile("RichEditorButton(\(editor.sample))", prelude: XCTUnwrap(package.prelude))
            XCTAssertTrue(LoomScreenContract(document).ids.contains(custom ? "specific" : "shared"))
        }
        let broken = try override("Button", "shared").replacingOccurrences(of: "editor.button.label", with: "missing")
        let layerData = try layer(manifest("demo", ["contracts": ["Button": 1]]), components: ["Button": broken])
        let fallback = try client.compileSkin(layerData, build: 12)
        XCTAssertTrue(fallback.failures["component.Button"]?.contains("editor.button.label") == true)
        XCTAssertNil(fallback.implementations?[editor.name])
    }

    func testSkinDesktopPackageCompilesWithTheRestrictedProfile() throws {
        let data = try officialSkin("tdesktop")
        XCTAssertThrowsError(try client.compileSkin(data, build: 1)) { error in
            XCTAssertEqual(LoomSkinPackage.missingParent(error), "desktop-base")
        }
        let package = try client.compileSkin(LoomSkinPackage.chain([(try officialSkin("desktop-base"), true), (data, true)]), build: 1)
        XCTAssertEqual(package.chain, ["desktop-base", "tdesktop"])
        XCTAssertEqual(package.manifest.release, "7.1.0")
        let inherited = ["AlertActions", "AlertMessage", "AlertOptions", "ModalChromeFooter", "ModalChromeHeader",
                         "Label", "Icon", "Surface", "Separator"] + listContracts + rowContracts + controlContracts + feedbackContracts
        let base = try officialComponents("desktop-base")
        XCTAssertTrue(Set(inherited).isSubset(of: base.keys))
        let own = try officialComponents("tdesktop")
        XCTAssertEqual(Set(own.keys), Set(package.manifest.contracts.keys))
        XCTAssertEqual(package.implementations, owners(base, own))
        let parent = try officialSkin("desktop-base")
        XCTAssertThrowsError(try client.compileSkin(LoomSkinPackage.chain([(parent, true), (data, false)]), build: 1))
        let subset = own.filter { $0.key == "ChatListText" || LoomSkinContracts.all[$0.key]?.protected == true }
        let draft = try layer(manifest("tdesktop", ["extends": "desktop-base", "contracts": subset.mapValues { _ in 1 }]), components: subset)
        let copy = try client.compileSkin(LoomSkinPackage.chain([(parent, true), (draft, false)]), build: 12)
        let refused = Set(own.keys.filter { LoomSkinContracts.all[$0]?.protected == true }.map { "component." + $0 })
        XCTAssertFalse(refused.isEmpty)
        XCTAssertEqual(Set(copy.failures.keys), refused, "an imported copy of tdesktop keeps every component but the protected ones")
        XCTAssertEqual(copy.implementations?["ChatListText"], "tdesktop")
        XCTAssertEqual(copy.implementations?["Toast"], "desktop-base")
        XCTAssertEqual(package.failures, [:])
        XCTAssertEqual(package.style?.tokens?["chatListBarHeight"], 54)
        let protectedPrelude = try XCTUnwrap(package.protectedPrelude)
        XCTAssertEqual(package.implementations?["Toast"], "tdesktop")
        XCTAssertTrue(protectedPrelude.contains(try XCTUnwrap(own["Toast"])), "locked toasts compile with the tdesktop Toast")
        XCTAssertEqual(protectedPrelude, package.prelude, "an official chain styles protected screens with its whole prelude")
        XCTAssertFalse(try XCTUnwrap(copy.protectedPrelude).contains(try XCTUnwrap(own["ChatListText"])), "an imported copy keeps unprotected components out of protected screens")
        XCTAssertEqual(package.theme?.icons["chat_header_translate"], "accent")
        XCTAssertEqual(package.theme?.icons["chat_input_attach"], "grayIcon")
        XCTAssertEqual(package.theme?.icons["chatSendMessage"], "badge")
        XCTAssertEqual(package.theme?.icons["chat_header_call"], "grayIcon")
        XCTAssertEqual(package.theme?.icons["chat_header_back"], "grayIcon")
        XCTAssertEqual(package.failures, [:])
        XCTAssertEqual(package.slots["chatList.leading"], "drawer")
        XCTAssertNotNil(package.document("drawer"))
        XCTAssertEqual(package.style?.tokens?["chatRowHeight"], 62)
        XCTAssertEqual(package.style?.tokens?["chatNameFontSize"], 13)
        XCTAssertEqual(package.style?.sidebarWidth, 328)
        XCTAssertEqual(package.style?.foldersWidth, 72)
        XCTAssertNil(package.style?.chatListButtons)
        XCTAssertEqual(package.style?.tokens?["chatListBarHeight"], 54)
        XCTAssertEqual(package.style?.tokens?["chatListSearchHeight"], 35)
        XCTAssertEqual(package.style?.tokens?["chatHeaderSearchFirst"], 1)
        XCTAssertEqual(package.style?.palette?.day?["bubbleBackground_outgoing"], "#EFFDDE")
        XCTAssertEqual(package.style?.palette?.night?["bubbleBackground_incoming"], "#182533")
        XCTAssertEqual(package.style?.glass, "classic")
        XCTAssertEqual(package.style?.chatHeader?.layout, "bar")
        XCTAssertEqual(package.style?.composer?.layout, "bar")
        XCTAssertEqual(package.style?.composer?.panels, "bar")
        XCTAssertEqual(package.style?.menu?.radius, 9)
        XCTAssertEqual(package.style?.scrollbar?.width, 4)
        XCTAssertEqual(package.style?.wallpaper?.night?.colors, ["#0E1621"])
        XCTAssertEqual(package.style?.toast, LoomSkinStyle.Toast(fadeIn: 200, fadeOut: 1000, duration: 1500))
        let motion = try XCTUnwrap(package.style?.motion)
        XCTAssertEqual([motion.duration, motion.layer, motion.section, motion.sectionShift, motion.menuShow, motion.menuHide], [200, 200, 240, 100, 200, 150])
        XCTAssertEqual(motion.curve, "easeOutCirc")
    }

    func testSkinMotionKeysAreBounded() throws {
        let motion: [String: Any] = ["curve": "easeOutCirc", "duration": 200, "layer": 200, "section": 240, "sectionShift": 100, "header": 150, "menuShow": 200, "menuHide": 150]
        let package = try client.compileSkin(skinData(["style": ["motion": motion]]), build: 12)
        XCTAssertEqual(package.style?.motion?.layer, 200)
        XCTAssertEqual(package.style?.motion?.header, 150)
        XCTAssertEqual(package.style?.motion?.menuHide, 150)
        XCTAssertNil(try client.compileSkin(skinData(["style": ["motion": ["duration": 120]]]), build: 12).style?.motion?.section)
        for invalid: [String: Any] in [
            ["curve": "easeOutBack"], ["duration": 351], ["layer": 601], ["layer": -1], ["section": 601], ["sectionShift": 401], ["header": 601], ["header": -1],
            ["menuShow": 601], ["menuHide": -1], ["menuHide": "150"], ["ripple": 650]
        ] {
            XCTAssertThrowsError(try client.compileSkin(skinData(["style": ["motion": invalid]]), build: 12), "\(invalid)")
        }
    }

    func testSkinRuntimePackageDropsOnlyTheCompileInputs() throws {
        let package = try client.compileSkin(LoomSkinPackage.chain([(try officialSkin("desktop-base"), true), (try officialSkin("tdesktop"), true)]), build: 1)
        let runtime = package.withoutCompileInputs
        XCTAssertNotNil(package.prelude)
        XCTAssertNil(runtime.prelude)
        XCTAssertNil(runtime.protectedPrelude)
        XCTAssertNil(runtime.implementations)
        XCTAssertEqual(runtime.manifest, package.manifest)
        XCTAssertEqual(runtime.slots, package.slots)
        XCTAssertEqual(runtime.failures, package.failures)
        XCTAssertEqual(runtime.chain, package.chain)
        XCTAssertEqual(runtime.theme, package.theme)
        XCTAssertEqual(runtime.replacements, package.replacements)
        XCTAssertEqual(runtime.screens, package.screens)
        XCTAssertNotNil(runtime.document("drawer"))
        XCTAssertEqual(runtime.style?.tokens, package.style?.tokens)
        XCTAssertEqual(runtime.style?.palette?.day, package.style?.palette?.day)
        XCTAssertEqual(runtime.preview, package.preview)
    }

    func officialComponents(_ id: String) throws -> [String: String] {
        let object = try JSONSerialization.jsonObject(with: try officialSkin(id)) as? [String: Any]
        return object?["components"] as? [String: String] ?? [:]
    }

    func testSkinOfficialChainsComposeWithoutProbesAndImportedLayersStayBounded() throws {
        let base = try officialSkin("desktop-base")
        let inherited = try officialComponents("desktop-base")
        XCTAssertGreaterThan(inherited.count, LoomSkinPackage.maxComponents)
        let folder = root.appendingPathComponent("packages/SettingsUI/Sources/SettingsUI/Loom")
        let file = folder.appendingPathComponent("settings.root.loom").standardizedFileURL.resolvingSymlinksInPath()
        let screen = try String(contentsOf: file, encoding: .utf8)
        let modules = LoomModules.fileResolver(root: folder)
        for leaf in ["tdesktop"] {
            let package = try client.compileSkin(LoomSkinPackage.chain([(base, true), (try officialSkin(leaf), true)]), build: 1)
            XCTAssertEqual(package.probes, 0, "the packer probed every official component, so the service only composes them: \(leaf)")
            XCTAssertEqual(package.chain, ["desktop-base", leaf])
            XCTAssertEqual(package.failures, [:], leaf)
            let own = try officialComponents(leaf)
            XCTAssertEqual(package.implementations, owners(inherited, own), leaf)
            let prelude = try XCTUnwrap(package.prelude)
            let protectedPrelude = try XCTUnwrap(package.protectedPrelude)
            XCTAssertLessThanOrEqual(prelude.utf8.count, LoomCompilerXPCInterface.maximumPreludeBytes)
            XCTAssertLessThanOrEqual(prelude.utf8.count - LoomPrelude.telegram.utf8.count, 2 * LoomSkinPackage.maxOfficialOverlayBytes)
            for text in [prelude, protectedPrelude] {
                XCTAssertNoThrow(try client.compile(screen, prelude: text, trust: .app, modules: modules, sourceID: file.path), leaf)
            }
        }
        XCTAssertThrowsError(try client.compileSkin(LoomSkinPackage.chain([(base, false)]), build: 1)) { error in
            XCTAssertTrue(String(describing: error).contains("at most \(LoomSkinPackage.maxComponents) components"), "\(error)")
        }
        let crowded = Dictionary(uniqueKeysWithValues: inherited.keys.sorted().prefix(LoomSkinPackage.maxContracts + 1).map { ($0, 1) })
        XCTAssertThrowsError(try client.compileSkin(layer(manifest("sample", ["contracts": crowded])), build: 12))
    }

    func testSkinImportedLayerAtTheComponentLimitProbesEveryComponentOnce() throws {
        let base = try officialSkin("desktop-base")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: base) as? [String: Any])
        let components = try XCTUnwrap(object["components"] as? [String: String])
        let versions = try XCTUnwrap((object["manifest"] as? [String: Any])?["contracts"] as? [String: Int])
        let largest = components.filter { LoomSkinContracts.all[$0.key]?.protected == false && versions[$0.key] != nil }
            .sorted { ($0.value.utf8.count, $0.key) > ($1.value.utf8.count, $1.key) }
        XCTAssertGreaterThan(largest.count, LoomSkinPackage.maxComponents)
        func imported(_ count: Int) throws -> Data {
            let picked = Dictionary(uniqueKeysWithValues: largest.prefix(count).map { ($0.key, $0.value) })
            let child = try layer(manifest("copy", ["extends": "desktop-base", "platform": "macos", "minimumBuild": 0, "maximumBuild": 99999999,
                                                    "minimumLoom": Document.formatVersion, "maximumLoom": Document.formatVersion,
                                                    "contracts": versions.filter { picked[$0.key] != nil }]), components: picked)
            return try LoomSkinPackage.chain([(base, true), (child, false)])
        }
        let package = try client.compileSkin(try imported(LoomSkinPackage.maxComponents), build: 1)
        XCTAssertEqual(package.probes, LoomSkinPackage.maxComponents, "one probe compile per imported component and none for the official parent")
        XCTAssertEqual(package.failures, [:])
        XCTAssertEqual(package.implementations?.filter { $0.value == "copy" && components[$0.key] != nil }.count, LoomSkinPackage.maxComponents)
        XCTAssertThrowsError(try client.compileSkin(try imported(LoomSkinPackage.maxComponents + 1), build: 1)) { error in
            XCTAssertTrue(String(describing: error).contains("at most \(LoomSkinPackage.maxComponents) components"), "\(error)")
        }
    }
}

extension LoomCompilerXPCTests {
    func testSkinDraftRecipesAndCorrections() throws {
        for (brief, radius) in [("compact desktop", 8), ("airy rounded mint", 24), ("high contrast", 16)] {
            var bytes = try client.editSkin(Data(), fields: ["skin": "new-design", "brief": brief])
            let draft = try client.compileSkin(bytes, build: 1)
            XCTAssertEqual(draft.style?.tokens?["cardCornerRadius"], radius)
            XCTAssertTrue(draft.failures.isEmpty)
            bytes = try client.editSkin(bytes, fields: ["style": ##"{"tokens":{"pageInset":14},"day":{"text":"#142333"}}"##])
            bytes = try client.editSkin(bytes, fields: ["style": #"{"tokens":{"density":null},"motion":{"duration":220,"curve":"desktop"}}"#])
            bytes = try client.editSkin(bytes, fields: ["screen": "drawer", "slot": "chatList.leading", "source": "import skin\nButton { Text(\"Saved\") }.onTap { skin.open(\"saved\") }"])
            bytes = try client.editSkin(bytes, fields: ["component": "SectionGap", "source": "component SectionGap() { Spacer().frame(height: 28) }"])
            let result = try client.compileSkin(bytes, build: 1)
            XCTAssertEqual(result.failures, [:])
            XCTAssertEqual(result.style?.tokens?["pageInset"], 14)
            XCTAssertEqual(result.style?.tokens?["cardCornerRadius"], radius)
            XCTAssertNil(result.style?.tokens?["density"])
            XCTAssertEqual(result.style?.day?["text"], "#142333")
            XCTAssertEqual(result.style?.motion?.duration, 220)
            XCTAssertEqual(result.slots["chatList.leading"], "drawer")
            bytes = try client.editSkin(bytes, fields: ["screen": "drawer", "source": "import ui\nText(1).onTap { ui.done() }"])
            XCTAssertNotNil(try client.compileSkin(bytes, build: 1).failures["drawer"])
            bytes = try client.editSkin(bytes, fields: ["screen": "drawer", "source": ""])
            let fixed = try client.compileSkin(bytes, build: 1)
            XCTAssertTrue(fixed.slots.isEmpty && fixed.screens.isEmpty && fixed.failures.isEmpty)
            let folder = try client.skinFolder(bytes)
            XCTAssertEqual(folder["components/SectionGap.loom"], "component SectionGap() { Spacer().frame(height: 28) }")
            XCTAssertNil(folder["skin.json"])
            XCTAssertTrue(folder["palette.json"]?.contains(##""text": {"day": "#142333""##) == true)
            var expected = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
            expected["screens"] = nil
            let repacked = try client.packSkinFolder(folder)
            XCTAssertTrue(NSDictionary(dictionary: try XCTUnwrap(JSONSerialization.jsonObject(with: repacked) as? [String: Any])).isEqual(to: expected))
        }
        XCTAssertThrowsError(try client.packSkinFolder(["theme.json": "{}"]))
    }

    func testSkinStyleAndVersionBoundaries() throws {
        for style: [String: Any] in [
            ["motion": ["duration": 351]], ["motion": ["curve": "custom"]], ["motion": ["spring": 100]],
            ["titlebar": ["style": "filled", "text": "Enter your password"]], ["presentations": ["not a screen": "modal"]],
            ["presentations": ["contacts.list": ["kind": "modal", "height": 2000]]], ["presentations": ["contacts.list": ["kind": "modal", "verticalMargin": 200]]],
            ["presentations": Dictionary(uniqueKeysWithValues: (0...64).map { ("screen.page\($0)", "modal") })],
            ["tokens": ["badFont": 14]], ["day": ["text": "#BAD"]], ["unknown": 1],
            ["fontFamily": "Comic Sans"], ["fontFamily": 1], ["titlebar": ["style": "filled", "unread": "yes"]], ["titlebar": ["style": "filled", "count": true]]
        ] {
            XCTAssertThrowsError(try client.compileSkin(skinData(["style": style]), build: 12))
        }
        XCTAssertThrowsError(try client.compileSkin(skinData(["formatVersion": 3]), build: 12)) {
            XCTAssertTrue(String(describing: $0).contains("Incompatible skin"))
        }
        let package = try client.compileSkin(skinData(["screens": ["settings.aitools": "Text(1)", "developer.workspace": "Text(1)"]]), build: 12)
        XCTAssertEqual(package.failures.count, 2)
        let styled = try client.compileSkin(skinData(["style": ["fontFamily": "openSans", "titlebar": ["style": "filled", "text": "Telegram", "unread": true]]]), build: 12)
        XCTAssertEqual(styled.style?.fontFamily, "openSans")
        XCTAssertEqual(styled.style?.titlebar?.unread, true)
        XCTAssertNil(try client.compileSkin(skinData([:]), build: 12).style?.fontFamily)
        let presented = try client.compileSkin(skinData(["style": ["presentations": ["contacts.list": ["kind": "modal", "width": 400, "height": 600, "verticalMargin": 40], "media.gallery.any": "modal"]]]), build: 12)
        XCTAssertEqual(presented.style?.presentations?["contacts.list"]?.height, 600)
        XCTAssertEqual(presented.style?.presentations?["contacts.list"]?.record, ["kind": .string("modal"), "width": .int(400), "height": .int(600), "verticalMargin": .int(40)] as Value)
        XCTAssertEqual(presented.style?.presentations?["media.gallery.any"]?.kind, "modal")
    }
}

extension LoomCompilerXPCTests {
    func testSkinModalBarHeightsAreBoundedUnscaledAndReachTheChromeMeta() throws {
        let package = try client.compileSkin(skinData(["style": ["tokens": ["modalHeaderHeight": 48, "modalFooterHeight": 54, "density": 125]],
            "screens": ["main": "Rect().frame(height: modalHeaderHeight + modalFooterHeight)"]]), build: 20)
        let prelude = try XCTUnwrap(package.prelude)
        XCTAssertTrue(prelude.contains("let modalHeaderHeight = 48\n"))
        XCTAssertTrue(prelude.contains("let modalFooterHeight = 54\n"))
        XCTAssertTrue(try XCTUnwrap(package.document("main")).nodes.contains { $0.prop(.height) == .constant(.int(102)) })
        let chrome = try LoomCompiler.compile("meta headerHeight = modalHeaderHeight\nmeta footerHeight = modalFooterHeight\nText(\"x\")", prelude: prelude)
        XCTAssertEqual(chrome.meta["headerHeight"]?.asDouble, 48)
        XCTAssertEqual(chrome.meta["footerHeight"]?.asDouble, 54)
        let scaled = try XCTUnwrap(try client.compileSkin(skinData(["style": ["tokens": ["density": 125]]]), build: 20).prelude)
        XCTAssertTrue(scaled.contains("let modalHeaderHeight = 56\n"))
        XCTAssertTrue(scaled.contains("let modalFooterHeight = 60\n"))
        for (key, height) in [("modalHeaderHeight", 39), ("modalHeaderHeight", 73), ("modalFooterHeight", 43), ("modalFooterHeight", 73)] {
            XCTAssertThrowsError(try client.compileSkin(skinData(["style": ["tokens": [key: height]]]), build: 20), key)
        }
    }

    func testSkinAlertWidthsAreBoundedAndUnscaled() throws {
        let package = try client.compileSkin(skinData(["style": ["tokens": ["alertWidth": 320, "alertOptionsWidth": 320, "density": 125]]]), build: 20)
        let prelude = try XCTUnwrap(package.prelude)
        XCTAssertTrue(prelude.contains("let alertWidth = 320\n"))
        XCTAssertTrue(prelude.contains("let alertOptionsWidth = 320\n"))
        let scaled = try XCTUnwrap(try client.compileSkin(skinData(["style": ["tokens": ["density": 125]]]), build: 20).prelude)
        XCTAssertTrue(scaled.contains("let alertWidth = 280\n"))
        XCTAssertTrue(scaled.contains("let alertOptionsWidth = 350\n"))
        for (key, width) in [("alertWidth", 279), ("alertWidth", 481), ("alertOptionsWidth", 279), ("alertOptionsWidth", 561)] {
            XCTAssertThrowsError(try client.compileSkin(skinData(["style": ["tokens": [key: width]]]), build: 20), key)
        }
    }

    func testProfileValueTokensReachTheDocumentAndRespectBounds() throws {
        let values = ["profileValueSize": 13, "profileValueLeading": 79, "density": 125]
        let skin = try client.compileSkin(skinData(["style": ["tokens": values]]), build: 20)
        let prelude = try XCTUnwrap(skin.prelude)
        XCTAssertTrue(prelude.contains("let profileValueLeading = 79\n"))
        XCTAssertTrue(prelude.contains("let profileValueSize = 13\n"))
        for (key, value) in [("profileValueLeading", -1), ("profileValueLeading", 101), ("profileValueSize", 9), ("profileValueSize", 25)] {
            XCTAssertThrowsError(try client.compileSkin(skinData(["style": ["tokens": [key: value]]]), build: 20), key)
        }
    }

    func testSkinPaletteAcceptsTypedColoursOnly() throws {
        let palette: [String: Any] = ["day": ["bubbleBackground_outgoing": "#EFFDDE", "chatBackground": "#e6ebee", "grayTextBubble_outgoing": "#6DB566CC"],
                                      "night": ["bubbleBackground_incoming": "#182533"]]
        let package = try client.compileSkin(skinData(["style": ["palette": palette, "tokens": ["modalCornerRadius": 8]]]), build: 12)
        XCTAssertEqual(package.style?.palette?.day?["grayTextBubble_outgoing"], "#6DB566CC")
        XCTAssertEqual(package.style?.palette?.night?.count, 1)
        XCTAssertEqual(package.style?.tokens?["modalCornerRadius"], 8)
        for invalid: [String: Any] in [
            ["day": ["madeUp": "#FFFFFF"]], ["day": ["accent": "#FFF"]], ["day": ["accent": "#GGGGGG"]],
            ["day": ["accent": "#\u{FF10}\u{FF11}"]], ["day": ["accent": "#FFFFFF:0.5"]], ["day": ["accent": "#FFFFFFFFF"]],
            ["evening": ["accent": "#FFFFFF"]], ["day": ["accent": 255]]
        ] {
            XCTAssertThrowsError(try client.compileSkin(skinData(["style": ["palette": invalid]]), build: 12), "\(invalid)")
        }
        for radius in [-1, 25] {
            XCTAssertThrowsError(try client.compileSkin(skinData(["style": ["tokens": ["modalCornerRadius": radius]]]), build: 12))
        }
        XCTAssertThrowsError(try client.compileSkin(skinData(["style": ["day": ["accent": "#\u{FF10}\u{FF11}"]]]), build: 12))
    }

    func testSkinThemeRolesTakeAlphaOnlyWhereAllowedAndDefaultToTheirBaseKeys() throws {
        let day: [String: Any] = ["background": "#F1F1F1", "shadowLine": "#00000018", "toast": "#2C3033E5", "chatName": "#222222"]
        let tokens: [String: Any] = ["chatListBarHeight": 54, "chatRowAvatar": 46, "drawerWidth": 274]
        let package = try client.compileSkin(skinData(["style": ["day": day, "night": ["dangerHover": "#592A2A64"], "tokens": tokens]]), build: 12)
        XCTAssertEqual(package.style?.day?["shadowLine"], "#00000018")
        XCTAssertEqual(package.style?.night?["dangerHover"], "#592A2A64")
        XCTAssertEqual(package.style?.tokens?["chatRowAvatar"], 46)
        let crowded = Dictionary(uniqueKeysWithValues: (0...LoomSkinPackage.maxThemeKeys).map { ("key\($0)", "#FFFFFF") })
        for invalid: [String: Any] in [["day": ["text": "#00000018"]], ["night": ["accent": "#168ACD80"]], ["day": crowded], ["tokens": ["chatListBarHeight": 90]], ["tokens": ["drawerWidth": 400]]] {
            XCTAssertThrowsError(try client.compileSkin(skinData(["style": invalid]), build: 12), "\(invalid)")
        }
        var colors = [String: CGColor]()
        for (index, key) in ["text", "background", "card", "accent", "accentIcon", "highlight", "red", "surface", "separator", "grayIcon", "track",
                             "accentHighlight", "accentText", "clear"].enumerated() {
            colors[key] = LoomTheme.rgb(UInt32(index * 0x0A0B0C))
        }
        colors["secondary"] = LoomTheme.rgb(0x708499)
        LoomSkinThemeKeys.complete(&colors, dark: true)
        for (key, base) in LoomSkinThemeKeys.derived {
            XCTAssertEqual(colors[key], colors[base], key)
        }
        XCTAssertEqual(colors["storyRead"], LoomTheme.rgb(0x708499, 0.5))
        XCTAssertNotNil(colors["storyUnreadStart"])
    }

    func testSkinPaletteEditsMergePerTheme() throws {
        var bytes = try client.editSkin(Data(), fields: ["skin": "palette-design", "brief": "compact desktop"])
        bytes = try client.editSkin(bytes, fields: ["style": ##"{"palette":{"day":{"accent":"#168ACD","text":"#000000"},"night":{"accent":"#6AB3F3"}}}"##])
        bytes = try client.editSkin(bytes, fields: ["style": ##"{"palette":{"day":{"text":null,"chatBackground":"#E6EBEE"}}}"##])
        let package = try client.compileSkin(bytes, build: 1)
        XCTAssertEqual(package.style?.palette?.day, ["accent": "#168ACD", "chatBackground": "#E6EBEE"])
        XCTAssertEqual(package.style?.palette?.night, ["accent": "#6AB3F3"])
    }

    func testMessageMediaDimensionsAndInsetsAreBounded() throws {
        let limits: [String: ClosedRange<Int>] = [
            "replyThumbnailSize": 18...36, "replyThumbnailLeft": 4...20, "replyThumbnailGap": 2...12,
            "replyThumbnailTop": 0...8, "replyThumbnailRadius": 0...8,
            "visibilityIcon": 12...22, "visibilityInset": 0...12, "visibilityGap": 0...10, "visibilityHeight": 16...32,
            "visibilityBottom": 0...16, "visibilityFont": 11...16, "visibilityWeight": 500...600,
            "photoBubbleMinimum": 100...240, "photoMinimumHeight": 40...160, "videoMaxWidth": 240...480, "mediaAdaptiveWidth": 0...1,
            "mediaCornerInset": 0...3, "mediaDateGap": 4...24, "mediaCaptionGap": 4...16,
            "mediaReactionGap": 0...16, "mediaOverlayInset": 0...16, "albumMaxWidth": 240...480,
            "albumMaxHeight": 240...480, "albumGap": 0...8, "albumBareGap": 0...8
        ]
        for tokens in [limits.mapValues(\.lowerBound), limits.mapValues(\.upperBound)] {
            let package = try client.compileSkin(skinData(["style": ["tokens": tokens]]), build: 20)
            for (name, value) in tokens { XCTAssertEqual(package.style?.tokens?[name], value, name) }
        }
        for (name, range) in limits {
            for value in [range.lowerBound - 1, range.upperBound + 1] {
                XCTAssertThrowsError(try client.compileSkin(skinData(["style": ["tokens": [name: value]]]), build: 20), name)
            }
        }
    }

    func testProfilePatternScale() throws {
        for scale in [50, 100, 150] {
            let package = try client.compileSkin(skinData(["style": ["tokens": ["patternScale": scale]]]), build: 12)
            XCTAssertEqual(package.style?.tokens?["patternScale"], scale)
        }
        for scale in [49, 151] {
            XCTAssertThrowsError(try client.compileSkin(skinData(["style": ["tokens": ["patternScale": scale]]]), build: 12))
        }
    }

    func testHostedMotionTimings() throws {
        let limits = ["focusPulse": 1000, "patternSpawn": 1000, "patternFade": 600, "handoffFade": 600, "morphFade": 600, "qrFade": 600, "qrReveal": 1500]
        for tokens in [limits, limits.mapValues { _ in 1 }] {
            let package = try client.compileSkin(skinData(["style": ["tokens": tokens]]), build: 12)
            XCTAssertEqual(package.style?.tokens, tokens)
        }
        for (name, maximum) in limits {
            for value in [0, maximum + 1] {
                XCTAssertThrowsError(try client.compileSkin(skinData(["style": ["tokens": [name: value]]]), build: 12), name)
            }
        }
    }

    func testContainerAndHistoryStyleTokens() throws {
        let tokens = [
            "navigationCornerRadius": 0, "navigationDuration": 400, "navigationDepth": 3, "pagerDuration": 240,
            "navigationGlassShadow": 0, "navigationGlassBorder": 1, "navigationGlassTint": 18,
            "modalBorderOpacity": 20, "modalCancelOpacity": 14, "modalHighlightOpacity": 25,
            "modalSourceCoverage": 80, "modalFadeFrequency": 19, "modalFadeDamping": 90, "modalMorphCornerRadius": 8,
            "modalLiftDuration": 200, "modalStartOpacity": 10, "modalStartScale": 50,
            "modalShadowRadius": 20, "modalShadowOpacity": 26, "modalLift": 100, "modalButtonSize": 36,
            "windowControlsInset": 80, "panelControlsY": 8, "splitHandleWidth": 10, "splitContentMinimum": 350,
            "serviceBubbleInset": 84, "serviceActionInset": 35, "serviceListInset": 57, "serviceProfileInset": 66,
            "serviceTopicInset": 89, "serviceListWidth": 800, "serviceVerticalTopicOffset": 40, "serviceReactionWidth": 320,
            "serviceTextTop": 6, "serviceWalletOverlap": 4, "serviceWalletBottom": 9,
            "userInfoCardWidth": 260, "userInfoCardHeightInset": 10, "userInfoRowFooterSpace": 20, "userInfoSectionInset": 5,
            "userInfoAttributeSpacing": 6, "userInfoRadius": 12, "userInfoTitleFont": 15, "userInfoFont": 13,
            "historyHeaderFont": 13, "newThreadTitleFont": 14, "unreadHorizontalInset": 10, "unreadVerticalInset": 6,
            "unreadRadius": 10, "commentsTextWidthInset": 40, "repliesMaximumWidth": 600, "bubbleEmptySpacerHeight": 0
        ]
        let package = try client.compileSkin(skinData(["style": ["tokens": tokens]]), build: 12)
        XCTAssertEqual(package.style?.tokens, tokens)
        for (name, value) in ["navigationDepth": 0, "modalShadowOpacity": 81, "splitHandleWidth": -1,
                              "navigationGlassShadow": 2, "navigationGlassBorder": -1, "navigationGlassTint": 61,
                              "modalBorderOpacity": 61, "modalCancelOpacity": 41, "modalHighlightOpacity": 61,
                              "modalSourceCoverage": 49, "modalFadeFrequency": 14, "modalFadeDamping": 79, "modalMorphCornerRadius": 37,
                              "modalLiftDuration": 601, "modalStartOpacity": 101, "modalStartScale": 0,
                              "userInfoCardWidth": 0, "userInfoFont": 0, "userInfoCardHeightInset": 13,
                              "pagerDuration": 601, "unreadVerticalInset": 11, "historyHeaderFont": 0, "serviceTextTop": 21, "serviceListWidth": 0] {
            XCTAssertThrowsError(try client.compileSkin(skinData(["style": ["tokens": [name: value]]]), build: 12), name)
        }
    }

    func testSkinChromeTokensAreTypedAndBounded() throws {
        let style: [String: Any] = [
            "tokens": ["chatNameFontSize": 13, "chatHeaderHeight": 54],
            "chatHeader": ["layout": "bar", "avatar": false, "panels": "bar"],
            "composer": ["layout": "bar", "panels": "bar"],
            "menu": ["radius": 8, "padding": 8, "itemHeight": 30, "day": ["background": "#FFFFFF", "separator": "#F1F1F1"], "night": ["separator": "#232F3980"]],
            "scrollbar": ["width": 4, "radius": 2, "inset": 3, "top": 6, "bottom": 6, "hoverWidth": 4, "hold": 1000, "fade": 150, "day": "#00000053", "night": "#FFFFFF53"],
            "wallpaper": ["day": ["colors": ["#DBDDBB", "#6BA587", "#D5D88D", "#88B884"], "pattern": true, "intensity": 50, "rotation": 45], "night": ["colors": ["#0E1621"]]],
            "toast": ["fadeIn": 200, "fadeOut": 1000, "duration": 1500]
        ]
        let package = try client.compileSkin(skinData(["style": style]), build: 12)
        XCTAssertEqual(package.style?.tokens?["chatNameFontSize"], 13)
        XCTAssertEqual(package.style?.chatHeader?.layout, "bar")
        XCTAssertEqual(package.style?.chatHeader?.avatar, false)
        XCTAssertEqual(package.style?.chatHeader?.panels, "bar")
        XCTAssertEqual(package.style?.composer?.layout, "bar")
        XCTAssertEqual(package.style?.composer?.panels, "bar")
        XCTAssertEqual(package.style?.menu?.itemHeight, 30)
        XCTAssertEqual(package.style?.menu?.night, ["separator": "#232F3980"])
        XCTAssertEqual(package.style?.scrollbar?.width, 4)
        XCTAssertEqual(package.style?.scrollbar?.night, "#FFFFFF53")
        XCTAssertEqual(package.style?.scrollbar?.top, 6)
        XCTAssertEqual(package.style?.scrollbar?.bottom, 6)
        XCTAssertEqual(package.style?.scrollbar?.hoverWidth, 4)
        XCTAssertEqual(package.style?.scrollbar?.hold, 1000)
        XCTAssertEqual(package.style?.scrollbar?.fade, 150)
        XCTAssertEqual(package.style?.wallpaper?.day?.colors.count, 4)
        XCTAssertEqual(package.style?.wallpaper?.day?.rotation, 45)
        XCTAssertEqual(package.style?.wallpaper?.night?.pattern, nil)
        XCTAssertEqual(package.style?.toast, LoomSkinStyle.Toast(fadeIn: 200, fadeOut: 1000, duration: 1500))
        XCTAssertEqual(try client.compileSkin(skinData(["style": ["toast": ["duration": 2000]]]), build: 12).style?.toast, LoomSkinStyle.Toast(fadeIn: nil, fadeOut: nil, duration: 2000))
        let empty = try client.compileSkin(skinData(), build: 12)
        XCTAssertNil(empty.style?.toast)
        XCTAssertNil(empty.style?.chatHeader)
        XCTAssertNil(empty.style?.menu)
        XCTAssertNil(empty.style?.scrollbar)
        XCTAssertNil(empty.style?.wallpaper)
        for invalid: [String: Any] in [
            ["tokens": ["chatNameFontSize": 10]], ["tokens": ["chatNameFontSize": 19]],
            ["chatHeader": ["layout": "floating"]], ["chatHeader": ["avatar": 1]], ["chatHeader": ["title": "Bank"]],
            ["chatHeader": ["panels": "flat"]], ["chatHeader": ["panels": true]],
            ["composer": ["layout": "Bar"]], ["composer": ["layout": "bar", "send": "left"]],
            ["composer": ["panels": "flat"]], ["composer": ["panels": true]],
            ["menu": ["radius": 17]], ["menu": ["radius": -1]], ["menu": ["padding": 17]], ["menu": ["itemHeight": 21]], ["menu": ["itemHeight": 45]],
            ["menu": ["day": ["shadow": "#000000"]]], ["menu": ["day": ["text": "#000"]]], ["menu": ["day": ["background": "#FFF"]]], ["menu": ["evening": ["background": "#FFFFFF"]]], ["menu": ["shadow": 4]],
            ["scrollbar": ["width": 1]], ["scrollbar": ["width": 13]], ["scrollbar": ["radius": 7]], ["scrollbar": ["inset": 9]],
            ["scrollbar": ["top": 17]], ["scrollbar": ["bottom": -1]], ["scrollbar": ["hoverWidth": 13]], ["scrollbar": ["hold": 299]], ["scrollbar": ["fade": 1001]],
            ["scrollbar": ["day": "#00000053FF"]], ["scrollbar": ["day": ["color": "#000000"]]], ["scrollbar": ["hidden": true]],
            ["toast": ["fadeIn": -1]], ["toast": ["fadeIn": 1001]], ["toast": ["fadeOut": 2001]], ["toast": ["duration": 999]], ["toast": ["duration": 10001]],
            ["toast": ["position": "top"]], ["toast": ["duration": "1500"]], ["toast": 1500],
            ["wallpaper": ["day": ["colors": []]]], ["wallpaper": ["day": ["colors": ["#000000", "#111111", "#222222", "#333333", "#444444"]]]],
            ["wallpaper": ["day": ["colors": ["#00000080"]]]], ["wallpaper": ["day": ["colors": ["#GGGGGG"]]]],
            ["wallpaper": ["day": ["colors": ["#000000"], "rotation": 360]]], ["wallpaper": ["day": ["colors": ["#000000"], "intensity": 101]]],
            ["wallpaper": ["day": ["colors": ["#000000"], "intensity": -1]]], ["wallpaper": ["day": ["colors": ["#000000"], "pattern": "yes"]]],
            ["wallpaper": ["day": ["colors": ["#000000"], "slug": "fqv01SQemVIBAAAApND8LDRUhRU"]]], ["wallpaper": ["evening": ["colors": ["#000000"]]]],
            ["wallpaper": ["day": "#000000"]]
        ] {
            XCTAssertThrowsError(try client.compileSkin(skinData(["style": invalid]), build: 12), "\(invalid)")
        }
    }

    func testSkinMenuEditsMergePerTheme() throws {
        var bytes = try client.editSkin(Data(), fields: ["skin": "menu-design", "brief": "compact desktop"])
        bytes = try client.editSkin(bytes, fields: ["style": ##"{"menu":{"radius":8,"day":{"background":"#FFFFFF","separator":"#F1F1F1"}}}"##])
        bytes = try client.editSkin(bytes, fields: ["style": ##"{"menu":{"day":{"separator":null},"night":{"background":"#17212B"}}}"##])
        let package = try client.compileSkin(bytes, build: 1)
        XCTAssertEqual(package.style?.menu?.radius, 8)
        XCTAssertEqual(package.style?.menu?.day, ["background": "#FFFFFF"])
        XCTAssertEqual(package.style?.menu?.night, ["background": "#17212B"])
    }

    func testSkinTabBarIsFloatingOrHidden() throws {
        for tabBar in ["floating", "hidden"] {
            XCTAssertEqual(try client.compileSkin(skinData(["style": ["tabBar": tabBar]]), build: 12).style?.tabBar, tabBar)
        }
        XCTAssertNil(try client.compileSkin(skinData(), build: 12).style?.tabBar)
        for tabBar: Any in ["Hidden", "bottom", "", true, ["layout": "hidden"]] {
            XCTAssertThrowsError(try client.compileSkin(skinData(["style": ["tabBar": tabBar]]), build: 12), "\(tabBar)")
        }
        var bytes = try client.editSkin(Data(), fields: ["skin": "tabbar-design", "brief": "compact desktop"])
        bytes = try client.editSkin(bytes, fields: ["style": ##"{"tabBar":"hidden"}"##])
        XCTAssertEqual(try client.compileSkin(bytes, build: 1).style?.tabBar, "hidden")
        bytes = try client.editSkin(bytes, fields: ["style": ##"{"tabBar":null}"##])
        XCTAssertNil(try client.compileSkin(bytes, build: 1).style?.tabBar)
    }

    func testSkinChatListButtonPlacements() throws {
        for buttons in ["search", "title", "sidebar"] {
            XCTAssertEqual(try client.compileSkin(skinData(["style": ["chatListButtons": buttons]]), build: 12).style?.chatListButtons, buttons)
        }
        XCTAssertNil(try client.compileSkin(skinData(), build: 12).style?.chatListButtons)
        XCTAssertEqual(try client.compileSkin(skinData(["style": ["chatListButtons": "sidebar"]]), build: 12).style?.tokens?["chatListBarHeight"], 59)
        XCTAssertEqual(try client.compileSkin(skinData(["style": ["chatListButtons": "sidebar", "tokens": ["chatListBarHeight": 54]]]), build: 12).style?.tokens?["chatListBarHeight"], 54)
        XCTAssertNil(try client.compileSkin(skinData(["style": ["chatListButtons": "title"]]), build: 12).style?.tokens?["chatListBarHeight"])
        for buttons: Any in ["Title", "top", "", 1, ["layout": "title"]] {
            XCTAssertThrowsError(try client.compileSkin(skinData(["style": ["chatListButtons": buttons]]), build: 12), "\(buttons)")
        }
    }

    func manifest(_ id: String, _ extra: [String: Any] = [:]) -> [String: Any] {
        var manifest: [String: Any] = ["id": id, "name": id, "author": "Test", "version": "1.0.0",
                                       "minimumBuild": 10, "maximumBuild": 20, "minimumLoom": 1, "maximumLoom": 10]
        manifest.merge(extra) { _, new in new }
        return manifest
    }

    func layer(_ manifest: [String: Any], components: [String: String] = [:]) throws -> Data {
        var fields: [String: Any] = ["formatVersion": 2, "manifest": manifest]
        if !components.isEmpty { fields["components"] = components }
        return try JSONSerialization.data(withJSONObject: fields)
    }

    func testSkinManifestTakesSemverPlatformAndAParent() throws {
        let release = try client.compileSkin(layer(manifest("sample", ["version": "2.4.1"])), build: 12)
        XCTAssertEqual(release.manifest.version, 2)
        XCTAssertEqual(release.manifest.release, "2.4.1")
        XCTAssertEqual(release.manifest.platform, "macos")
        XCTAssertEqual(try client.compileSkin(skinData(), build: 12).manifest.release, "1.0.0")
        for version: Any in ["2.4", "1.x.0", "0.0.0", "v1.0.0"] {
            XCTAssertThrowsError(try client.compileSkin(layer(manifest("sample", ["version": version])), build: 12), "\(version)")
        }
        XCTAssertThrowsError(try client.compileSkin(layer(manifest("sample", ["platform": "windows"])), build: 12)) { error in
            XCTAssertTrue(String(describing: error).contains("windows"))
        }
        XCTAssertThrowsError(try client.compileSkin(layer(manifest("sample", ["extends": "sample"])), build: 12))
        XCTAssertThrowsError(try client.compileSkin(layer(manifest("child", ["extends": "parent"])), build: 12)) { error in
            XCTAssertEqual(LoomSkinPackage.missingParent(error), "parent")
        }
        let chained = try client.compileSkin(LoomSkinPackage.chain([(try layer(manifest("parent", ["abstract": true])), false),
                                                                     (try layer(manifest("child", ["extends": "parent"])), false)]), build: 12)
        XCTAssertEqual(chained.chain, ["parent", "child"])
        XCTAssertEqual(chained.manifest.id, "child")
        XCTAssertThrowsError(try client.compileSkin(LoomSkinPackage.chain([(try layer(manifest("other")), false),
                                                                           (try layer(manifest("child", ["extends": "parent"])), false)]), build: 12))
    }

    func testSkinRolePrimitiveSamplesAndModifiers() throws {
        let desktop = try client.compileSkin(LoomSkinPackage.chain([(try officialSkin("desktop-base"), true), (try officialSkin("tdesktop"), true)]), build: 1)
        let source = """
        state emphasis = false
        Surface(role: .card, shape: .card) {
            VStack {
                Label("Notifications", role: emphasis ? .title : .secondary).lineLimit(1).id("label")
                Separator().padding(leading: 14).id("line")
                Separator(role: .subtle).id("subtle")
                Icon("icon.modalClose", role: .primary, size: 16).id("close")
                Icon("icon.settingsPrivacy").id("tile")
                Surface(role: .accent, shape: .capsule).frame(width: 6, height: 6).id("dot")
            }
        }.id("panel")
        """
        for (text, radius) in [(LoomPrelude.telegram, 20), (try XCTUnwrap(desktop.prelude), 0)] {
            let prelude = try LoomCompiler.PreparedPrelude(text)
            for name in ["Label", "Icon", "Surface", "Separator"] {
                let contract = try XCTUnwrap(LoomSkinContracts.named(name))
                XCTAssertEqual(contract.version, 1)
                let definition = try XCTUnwrap(LoomSkinContracts.definition(name))
                XCTAssertTrue(definition.hasPrefix("component \(name)(\(contract.parameters.joined(separator: ", "))) {"))
                XCTAssertFalse(contract.protected)
                XCTAssertTrue(contract.events.isEmpty)
                try LoomComponentContracts.check(contract, prelude: prelude)
            }
            let runtime = LoomRuntime(document: try LoomCompiler.compile(source, prelude: prelude), trust: .app)
            func element(_ id: String) throws -> Element {
                var match: Element? = runtime.root.style.id == id ? runtime.root : nil
                runtime.root.forEachDescendant { if $0.style.id == id { match = $0 } }
                return try XCTUnwrap(match, id)
            }
            let panel = try element("panel")
            XCTAssertEqual(panel.style.background, .token("card"))
            XCTAssertEqual(panel.style.cornerRadius, CGFloat(radius))
            let label = try element("label")
            XCTAssertEqual(label.style.text, "Notifications")
            XCTAssertEqual(label.style.font.style, "body")
            XCTAssertEqual(label.style.foreground, .token("secondary"))
            XCTAssertEqual(label.style.lineLimit, 1)
            XCTAssertEqual(label.style.accessibilityRole, "staticText")
            let line = try element("line")
            XCTAssertEqual(line.kind, .divider)
            XCTAssertEqual(line.style.padding.leading, 14)
            XCTAssertEqual(line.style.foreground, .token("separator"))
            XCTAssertEqual(try element("subtle").style.foreground, .alpha(.token("separator"), 0.5))
            let close = try element("close")
            XCTAssertEqual(close.style.image, "icon.modalClose")
            XCTAssertEqual(close.style.tint, .token("text"))
            XCTAssertEqual(close.style.width, 16)
            XCTAssertEqual(close.style.height, 16)
            XCTAssertEqual(close.style.contentMode, "fit")
            let tile = try element("tile")
            XCTAssertNil(tile.style.tint)
            XCTAssertNil(tile.style.width)
            XCTAssertNil(tile.style.height)
            let dot = try element("dot")
            XCTAssertEqual(dot.style.background, .token("accent"))
            XCTAssertEqual(dot.style.width, 6)
            XCTAssertEqual(dot.style.height, 6)
            runtime.set("emphasis", true)
            _ = runtime.flush()
            XCTAssertEqual(try element("label").style.font.weight, "medium")
            XCTAssertEqual(try element("label").style.foreground, .token("text"))
        }
    }

    func testSkinRolePrimitiveChoicesAreDistinctAndUnknownValuesUseDefaults() throws {
        let prelude = try LoomCompiler.PreparedPrelude(LoomPrelude.telegram)
        for (name, required) in [("Label", ["text: \"Title\""]), ("Icon", ["name: \"icon.modalClose\""]), ("Surface", []), ("Separator", [])] {
            let choices = try XCTUnwrap(LoomSkinContracts.links[name]?.allowedValues)
            XCTAssertEqual(Set(choices.keys), name == "Surface" ? ["role", "shape"] : (name == "Label" ? ["role", "tone"] : ["role"]))
            func style(_ arguments: [String]) throws -> Style {
                let source = "\(name)(\((required + arguments).joined(separator: ", ")))"
                let runtime = LoomRuntime(document: try LoomCompiler.compile(source, prelude: prelude), trust: .app)
                return runtime.root.style.snapshot
            }
            let defaultStyle = try style([])
            for (parameter, values) in choices {
                let styles = try values.map { try style(["\(parameter): \"\($0)\""]) }
                XCTAssertTrue(styles.contains(defaultStyle), "\(name).\(parameter)")
                let aliases = ["Label": ["duration", "display"]]
                let semanticAliases = Set(parameter == "role" ? aliases[name] ?? [] : [])
                XCTAssertEqual(Set(styles).count, values.filter { !semanticAliases.contains($0) }.count, "\(name).\(parameter)")
                XCTAssertEqual(try style(["\(parameter): \"#123456\""]), defaultStyle, "\(name).\(parameter)")
            }
        }
    }

    func testSkinRolePrimitiveOverrideAndFallback() throws {
        let child = try layer(manifest("sample", ["extends": "desktop-base", "contracts": ["Label": 1, "Icon": 1, "Separator": 2]]), components: [
            "Label": #"component Label(text, role = "primary", tone = "") { Text(text).color(.accent).accessibility(role: "staticText") }"#,
            "Icon": #"component Icon(name, role = "original", size = nil) { Image(name).accessibility(role: "none").onTap { emit("open") } }"#,
            "Separator": #"component Separator(role = "standard") { Divider().accessibility(role: "none") }"#
        ])
        let package = try client.compileSkin(LoomSkinPackage.chain([(try officialSkin("desktop-base"), true), (child, false)]), build: 12)
        XCTAssertEqual(Set(package.failures.keys), ["component.Icon", "component.Separator"])
        XCTAssertEqual(package.implementations?["Label"], "sample")
        for name in ["Icon", "Surface", "Separator"] { XCTAssertEqual(package.implementations?[name], "desktop-base") }
        let source = #"Label("Title")"#
        let normal = try LoomCompiler.compile(source, prelude: XCTUnwrap(package.prelude))
        let protected = try LoomCompiler.compile(source, prelude: XCTUnwrap(package.protectedPrelude))
        XCTAssertNotEqual(normal, protected)
        XCTAssertEqual(protected, try LoomCompiler.compile(source, prelude: LoomPrelude.telegram))
    }

    func testSkinContractsFallBackPerComponentAndStayOfficialOnProtectedScreens() throws {
        let actions = "component AlertActions(ok, confirm = nil, enabled = true, destructive = false, monochrome = false, destructiveTint = \"red\", glass = nil, secondaryColor = \"darkGrayText\", stacks = false, width = 280, okTextWidth = nil, exactWidePrimary = false, cancel = \"\") {\n    VStack { BuiltIn() }\n}"
        let community = try client.compileSkin(layer(manifest("sample", ["contracts": ["AlertActions": 1]]), components: ["AlertActions": actions]), build: 12)
        XCTAssertTrue(community.failures["component.AlertActions"]?.contains("official") == true, "\(community.failures)")
        XCTAssertNil(community.protectedPrelude)
        XCTAssertNil(community.prelude)
        let stale = try client.compileSkin(layer(manifest("sample", ["contracts": ["AlertActions": 2]]), components: ["AlertActions": actions]), build: 12)
        XCTAssertTrue(stale.failures["component.AlertActions"]?.contains("version 2") == true, "\(stale.failures)")
        let unknown = try client.compileSkin(layer(manifest("sample", ["contracts": ["Gadget": 1]])), build: 12)
        XCTAssertNotNil(unknown.failures["component.Gadget"])
        let nope = try client.compileSkin(layer(manifest("sample"), components: ["Nope": "component Nope() { Text(1) }"]), build: 12)
        XCTAssertNotNil(nope.failures["component.Nope"])
        let child = try layer(manifest("user", ["extends": "desktop-base", "contracts": ["AlertActions": 1]]), components: ["AlertActions": actions])
        let mixed = try client.compileSkin(LoomSkinPackage.chain([(try officialSkin("desktop-base"), true), (child, false)]), build: 12)
        XCTAssertEqual(mixed.implementations?["AlertActions"], "desktop-base")
        XCTAssertNotNil(mixed.failures["component.AlertActions"])
        XCTAssertNotNil(mixed.protectedPrelude)
    }

    func testSkinThemeIconRolesNameKnownRoles() throws {
        XCTAssertEqual(try client.compileSkin(skinData(["theme": ["icons": ["chat_header_translate": "accent", "chat_header_translate_actions": "accent"]]]), build: 12).theme?.icons, ["chat_header_translate": "accent", "chat_header_translate_actions": "accent"])
        for role in ["purple", "", "#FF0000"] {
            XCTAssertThrowsError(try client.compileSkin(skinData(["theme": ["icons": ["chat_header_translate": role]]]), build: 12), role)
        }
    }

    var iconSquare: String { #"<svg xmlns="http://www.w3.org/2000/svg" width="20" height="20" viewBox="0 0 20 20"><path d="M2 2h16v16H2z"/></svg>"# }
    var iconCorner: String { #"<svg xmlns="http://www.w3.org/2000/svg" width="20" height="20" viewBox="0 0 20 20"><path d="M0 0h4v4H0z"/></svg>"# }

    func testSkinIconsCompileInTheServiceToBoundedVectors() throws {
        let tall = #"<svg xmlns="http://www.w3.org/2000/svg" width="20" height="400"><path d="M0 0h20v20H0z"/></svg>"#
        let package = try client.compileSkin(skinData(["icons": ["Icon_SearchField": iconSquare, "composeNewChat": iconCorner, "broken": "<svg", "tall": tall, "script": "<script/>"]]), build: 12)
        let icons = try XCTUnwrap(package.iconSet())
        XCTAssertEqual(icons.names, ["Icon_SearchField", "composeNewChat"])
        XCTAssertEqual(Set(package.failures.keys), ["icon.broken", "icon.tall", "icon.script"])
        XCTAssertEqual(icons.image(named: "Icon_SearchField")?.size, NSSize(width: 20, height: 20))
        XCTAssertNil(try client.compileSkin(skinData(), build: 12).icons)
        XCTAssertNil(try client.compileSkin(skinData(["icons": [String: String]()]), build: 12).iconSet())
    }

    func testSkinIconsRefuseNamesTypesAndCountsOverTheLimits() throws {
        XCTAssertThrowsError(try client.compileSkin(skinData(["icons": ["../Icon": iconSquare]]), build: 12))
        XCTAssertThrowsError(try client.compileSkin(skinData(["icons": ["Icon_SearchField": 12]]), build: 12))
        XCTAssertThrowsError(try client.compileSkin(skinData(["icons": ["Icon_SearchField": ["path": "M0 0"]]]), build: 12))
        let many = Dictionary(uniqueKeysWithValues: (0...LoomSkinIcons.imported.count).map { ("icon\($0)", iconSquare) })
        XCTAssertThrowsError(try client.compileSkin(skinData(["icons": many]), build: 12))
        XCTAssertNoThrow(try client.compileSkin(skinData(["icons": many.filter { $0.key != "icon0" }]), build: 12))
    }

    func testSkinIconsCascadeDownTheChainAndABrokenChildKeepsTheParent() throws {
        var parent = try JSONSerialization.jsonObject(with: try layer(manifest("base"))) as! [String: Any]
        parent["icons"] = ["Icon_SearchField": iconCorner, "composeNewChat": iconCorner]
        var child = try JSONSerialization.jsonObject(with: try layer(manifest("user", ["extends": "base"]))) as! [String: Any]
        child["icons"] = ["Icon_SearchField": iconSquare, "composeNewChat": "<svg/>", "chatAttach": iconSquare]
        let package = try client.compileSkin(LoomSkinPackage.chain([(try JSONSerialization.data(withJSONObject: parent), false), (try JSONSerialization.data(withJSONObject: child), false)]), build: 12)
        let icons = try XCTUnwrap(package.iconSet())
        XCTAssertEqual(icons.names, ["Icon_SearchField", "chatAttach", "composeNewChat"])
        XCTAssertEqual(icons.vector(named: "Icon_SearchField"), try LoomSkinIcons.vector(iconSquare))
        XCTAssertEqual(icons.vector(named: "composeNewChat"), try LoomSkinIcons.vector(iconCorner))
        XCTAssertEqual(Array(package.failures.keys), ["icon.composeNewChat"])
    }

    func testSkinModalIsDefaultOrBox() throws {
        for modal in ["default", "box"] {
            XCTAssertEqual(try client.compileSkin(skinData(["style": ["modal": modal]]), build: 12).style?.modal, modal)
        }
        XCTAssertNil(try client.compileSkin(skinData(), build: 12).style?.modal)
        for modal: Any in ["Box", "square", "", false, ["style": "box"]] {
            XCTAssertThrowsError(try client.compileSkin(skinData(["style": ["modal": modal]]), build: 12), "\(modal)")
        }
        var bytes = try client.editSkin(Data(), fields: ["skin": "box-design", "brief": "compact desktop"])
        bytes = try client.editSkin(bytes, fields: ["style": ##"{"modal":"box"}"##])
        XCTAssertEqual(try client.compileSkin(bytes, build: 1).style?.modal, "box")
        bytes = try client.editSkin(bytes, fields: ["style": ##"{"modal":null}"##])
        XCTAssertNil(try client.compileSkin(bytes, build: 1).style?.modal)
    }

    func testSkinGlassAcceptsClassicChromeOnly() throws {
        for glass in ["classic", "flat", "default"] {
            XCTAssertEqual(try client.compileSkin(skinData(["style": ["glass": glass]]), build: 12).style?.glass, glass)
        }
        for glass: Any in ["Classic", "solid", "", 1] {
            XCTAssertThrowsError(try client.compileSkin(skinData(["style": ["glass": glass]]), build: 12), "\(glass)")
        }
    }
}

extension LoomCompilerXPCTests {
    private var listContracts: [String] {
        ["ListSectionGap", "ListCard", "RowSeparator", "ListSectionHeader", "Footer", "RowIcon", "ListRowTitle", "ListRowTitleDesc"]
    }

    func testSkinListContractsKeepSlotsLinksAndInsets() throws {
        let desktop = try client.compileSkin(LoomSkinPackage.chain([(try officialSkin("desktop-base"), true), (try officialSkin("tdesktop"), true)]), build: 12)
        let source = """
        state visited = ""
        on link(url) { visited = url }
        VStack {
            SectionGap().id("gap")
            Header("[More](more)", selectable: true, table: true).id("header")
            Card(trailing: 0) {
                Row(id: "action") {
                    RowIcon("icon.settingsPrivacy").id("icon")
                    RowTitle("Remove", color: "red").lineLimit(1).id("title")
                }
                RowSeparator(inset: 34).id("line")
                RowTitleDesc("Title", "Detail", enabled: false, descColor: "accent").id("pair")
            }.id("card")
            Footer("[Help](help)", selectable: true, bold: false, tight: true).id("footer")
            ListRowTitle("Unknown", role: "#abcdef").id("unknown")
        }
        """
        let base = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        XCTAssertEqual(LoomScreenContract(base).events["link"], [1])
        for (text, page, row, gap, line, iconGap, ink, captions) in [(LoomPrelude.telegram, 20, 14, 20, (48, 14), 10, "text", (5, 0)), (try XCTUnwrap(desktop.prelude), 0, 22, 12, (0, 0), 14, "rowText", (9, 8))] {
            let prelude = try LoomCompiler.PreparedPrelude(text)
            for name in listContracts {
                let contract = try XCTUnwrap(LoomSkinContracts.named(name))
                XCTAssertEqual(contract.version, 1)
                XCTAssertFalse(contract.protected)
                XCTAssertTrue(try XCTUnwrap(LoomSkinContracts.definition(name)).hasPrefix("component \(name)(\(contract.parameters.joined(separator: ", "))) {"))
                try LoomComponentContracts.check(contract, prelude: prelude)
            }
            let document = try LoomCompiler.compile(source, prelude: prelude)
            XCTAssertEqual(LoomScreenContract(document), LoomScreenContract(base))
            let runtime = LoomRuntime(document: document, trust: .app)
            var elements = [String: Element]()
            runtime.root.forEachDescendant { element in
                let id = element.style.id
                if !id.isEmpty { XCTAssertNil(elements.updateValue(element, forKey: id), id) }
            }
            XCTAssertEqual(elements["gap"]?.style.height, CGFloat(gap))
            XCTAssertEqual(elements["card"]?.style.padding.leading, CGFloat(page))
            XCTAssertEqual(elements["action"]?.style.padding.trailing, CGFloat(row))
            XCTAssertEqual(elements["line"]?.style.padding.leading, CGFloat(line.0))
            XCTAssertEqual(elements["line"]?.style.padding.trailing, CGFloat(line.1))
            let rowGlyph = try XCTUnwrap(elements["icon"])
            XCTAssertEqual((rowGlyph.layoutChildren.first ?? rowGlyph).style.padding.trailing, CGFloat(iconGap))
            XCTAssertEqual(elements["title"]?.style.foreground, .token("red"))
            XCTAssertEqual(elements["title"]?.style.lineLimit, 1)
            XCTAssertEqual(elements["pair"]?.style.accessibilityLabel, "Title")
            XCTAssertEqual(elements["pair"]?.style.accessibilityHelp, "Detail")
            XCTAssertEqual(elements["pair"]?.layoutChildren.map { $0.style.foreground }, [.token("secondary"), .token("accent")])
            XCTAssertEqual(elements["card"]?.layoutChildren.first?.layoutChildren.last?.style.height, 0)
            XCTAssertEqual(elements["unknown"]?.style.foreground, .token(ink))
            XCTAssertEqual(elements["header"]?.style.padding.bottom, CGFloat(captions.0))
            XCTAssertEqual(elements["footer"]?.style.padding.bottom, CGFloat(captions.1))
            for key in ["header", "footer"] {
                let caption = try XCTUnwrap(elements[key])
                runtime.perform(action: try XCTUnwrap(caption.style.onLink), on: caption, arguments: [.string(key)])
                XCTAssertEqual(runtime.value(of: "visited"), .string(key))
                XCTAssertEqual(caption.style.selectable, true)
                XCTAssertEqual(caption.style.padding.leading, CGFloat(page + row))
            }
            let layout = LayoutEngine(measurer: TextSystem(theme: .light))
            let action = try XCTUnwrap(elements["action"])
            let title = try XCTUnwrap(elements["title"])
            let icon = try XCTUnwrap(elements["icon"])
            for width: CGFloat in [320, 900] {
                layout.rightToLeft = false
                layout.layout(runtime.root, in: CGSize(width: width, height: 500))
                let target = action.frame
                let leading = title.frame.minX
                XCTAssertLessThan(icon.frame.midX, title.frame.midX)
                layout.rightToLeft = true
                layout.layout(runtime.root, in: CGSize(width: width, height: 500))
                XCTAssertEqual(action.frame, target)
                XCTAssertGreaterThan(icon.frame.midX, title.frame.midX)
                XCTAssertEqual(title.frame.maxX, target.width - leading, accuracy: 0.5)
            }
        }
    }

    private func settingsSource(_ id: String) throws -> String {
        let file = packages.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/\(id).loom")
        return try String(contentsOf: file, encoding: .utf8)
    }

    func testSkinListReplacementsReachSettingsScreens() throws {
        var components = [String: String]()
        for (index, name) in listContracts.enumerated() {
            let definition = try XCTUnwrap(LoomSkinContracts.definition(name))
            let start = try XCTUnwrap(definition.firstIndex(of: "{"))
            let end = try XCTUnwrap(definition.lastIndex(of: "}"))
            let body = definition[definition.index(after: start)..<end]
            components[name] = definition[...start] + " ZStack {" + body + "}.opacity(0.8\(index)) }"
        }
        let versions = components.mapValues { _ in 1 }
        let skin = try layer(manifest("sample", ["contracts": versions]), components: components)
        let package = try client.compileSkin(skin, build: 12)
        XCTAssertEqual(package.failures, [:])
        XCTAssertNil(package.protectedPrelude)
        let prelude = try XCTUnwrap(package.prelude)
        var found = Set<String>()
        for id in ["settings.language", "settings.litemode"] {
            let source = try settingsSource(id)
            let original = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry())
            let modified = try LoomCompiler.compile(source, prelude: prelude, libraries: LoomTelegramLibraries.registry())
            XCTAssertEqual(LoomScreenContract(modified), LoomScreenContract(original))
            for (index, name) in listContracts.enumerated() {
                let opacity = Double(80 + index) / 100
                let marker: (Node) -> Bool = { $0.prop(.opacity) == .constant(.double(opacity)) }
                if !original.nodes.contains(where: marker), modified.nodes.contains(where: marker) {
                    found.insert(name)
                }
            }
        }
        XCTAssertEqual(found, Set(listContracts))
    }

    func testSkinListRejectsUnversionedAndIncompatibleOverridesWithoutParent() throws {
        let components = [
            "RowIcon": "component RowIcon(name) { Image(name) }",
            "ListCard": "component ListCard(trailing = 1) { VStack { content } }",
            "ListRowTitle": "component ListRowTitle(text) { Text(text) }"
        ]
        let versions = ["ListCard": 2, "ListRowTitle": 1]
        let data = try layer(manifest("sample", ["contracts": versions]), components: components)
        let skin = try client.compileSkin(data, build: 12)
        XCTAssertEqual(Set(skin.failures.keys), Set(components.keys.map { "component." + $0 }))
        XCTAssertNil(skin.prelude)
        XCTAssertNil(skin.protectedPrelude)
    }

    func testSkinListOverridesOnSettingsAndProtectedFallback() throws {
        let parent = try officialSkin("desktop-base")
        let versions = ["ListSectionGap": 1, "ListCard": 2, "RowSeparator": 1, "Footer": 1, "RowIcon": 1]
        let child = try layer(manifest("sample", ["extends": "desktop-base", "contracts": versions]), components: [
            "ListSectionGap": "component ListSectionGap() { Spacer().frame(height: 27) }",
            "ListCard": "component ListCard(trailing = 1) { VStack { content } }",
            "RowSeparator": "component RowSeparator(inset = 0) { Divider(",
            "Footer": #"component Footer(text, selectable = false, bold = true, tight = false) { Text(text).onLink { emit("link") } }"#,
            "RowIcon": #"component RowIcon(name) { Image(name).onTap { emit("open", name) } }"#
        ])
        let mixed = try client.compileSkin(LoomSkinPackage.chain([(parent, true), (child, false)]), build: 12)
        XCTAssertEqual(Set(mixed.failures.keys), ["component.ListCard", "component.RowSeparator", "component.Footer", "component.RowIcon"])
        XCTAssertTrue(mixed.failures["component.ListCard"]?.contains("version 2") == true)
        for name in listContracts {
            XCTAssertEqual(mixed.implementations?[name], name == "ListSectionGap" ? "sample" : "desktop-base")
        }
        for id in ["settings.language", "settings.privacy.selective"] {
            let source = try settingsSource(id)
            func compile(_ text: String) throws -> Document {
                try LoomCompiler.compile(source, prelude: text, libraries: LoomTelegramLibraries.registry(), trust: .app)
            }
            let original = try compile(LoomPrelude.telegram)
            XCTAssertEqual(LoomSkinPolicy.isProtected(id), id == "settings.privacy.selective")
            if LoomSkinPolicy.isProtected(id) {
                XCTAssertEqual(try compile(XCTUnwrap(mixed.protectedPrelude)), original)
            } else {
                let modified = try compile(XCTUnwrap(mixed.prelude))
                XCTAssertNotEqual(modified, original)
                XCTAssertEqual(LoomScreenContract(modified), LoomScreenContract(original))
                XCTAssertTrue(modified.nodes.contains { $0.prop(.height) == .constant(.int(27)) })
            }
        }
    }
}

extension LoomCompilerXPCTests {
    private var controlContracts: [String] {
        ["Switch", "Checkbox", "BoxCheckbox", "Radio", "TextButtonFrame", "IconButtonFrame"]
    }

    private var feedbackContracts: [String] {
        ["Avatar", "TitleBadge", "Counter", "ProgressMeter"]
    }

    private var rowContracts: [String] {
        ["ListRowFrame", "RowAccessory", "PeerRow", "TextSeparator"]
    }

    func testSkinListRowInteractionsAndOverrides() throws {
        let source = """
        state last = ""
        on open(id) { last = id }
        on menu(id) { last = "menu-" + id }
        on pick(id) { last = "pick-" + id }
        on toggle(id) { last = "toggle-" + id }
        VStack {
            Row("sound", height: 48) {
                RowTitle("Sound").id("title")
                Spacer()
                RowValue("Default").lineLimit(1).id("value")
                RowNext().id("arrow")
            }
            Row("pending") { RowSwitch(true, pending: true) }
            PeerRow("peer", "peer:1", "Alex", trust: "Verified", selectable: true, checked: true, button: "Invite")
            PeerRow("pick", "peer:2", "Sam", select: "right")
            PeerRow("notify", "peer:3", "Kim", switchable: true)
            TextSeparator("or", height: 36).id("separator")
        }
        """
        var changes = [String: String]()
        for name in rowContracts {
            let contract = try XCTUnwrap(LoomSkinContracts.named(name))
            let definition = try XCTUnwrap(LoomSkinContracts.definition(name))
            XCTAssertTrue(definition.hasPrefix("component \(name)(\(contract.parameters.joined(separator: ", "))) {"))
            XCTAssertFalse(contract.protected)
            if name == "RowAccessory" {
                changes[name] = definition.replacingOccurrences(of: ".color(.secondary)", with: ".color(.accent)")
            } else {
                let end = try XCTUnwrap(definition.lastIndex(of: "}"))
                changes[name] = definition[..<end] + ".opacity(0.75) }"
            }
        }
        let parent = try officialSkin("desktop-base")
        let desktop = try client.compileSkin(LoomSkinPackage.chain([(parent, true)]), build: 12)
        let versions = ["ListRowFrame": 1, "RowAccessory": 1, "PeerRow": 2, "TextSeparator": 1]
        let child = try layer(manifest("sample", ["extends": "desktop-base", "contracts": versions]), components: changes)
        let custom = try client.compileSkin(LoomSkinPackage.chain([(parent, true), (child, false)]), build: 12)
        XCTAssertEqual(custom.failures, [:])
        let base = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        for (text, changed) in [(LoomPrelude.telegram, false), (try XCTUnwrap(desktop.prelude), false), (try XCTUnwrap(custom.prelude), true)] {
            let prelude = try LoomCompiler.PreparedPrelude(text)
            for name in rowContracts {
                try LoomComponentContracts.check(XCTUnwrap(LoomSkinContracts.named(name)), prelude: prelude)
            }
            let document = try LoomCompiler.compile(source, prelude: prelude)
            XCTAssertEqual(LoomScreenContract(document), LoomScreenContract(base))
            let runtime = LoomRuntime(document: document, trust: .app)
            var elements = [String: Element]()
            runtime.root.forEachDescendant { element in
                if !element.style.id.isEmpty { elements[element.style.id] = element }
            }
            let row = try XCTUnwrap(elements["sound"])
            let peer = try XCTUnwrap(elements["peer"])
            let value = try XCTUnwrap(elements["value"])
            let separator = try XCTUnwrap(elements["separator"])
            for element in [row, peer, separator] {
                XCTAssertEqual(element.style.opacity, changed ? 0.75 : 1)
            }
            XCTAssertEqual(value.style.foreground, .token(changed ? "accent" : "secondary"))
            XCTAssertEqual(value.style.lineLimit, 1)
            XCTAssertEqual(peer.style.accessibilityAction, "Invite")
            var labels = [String]()
            var roles = [String]()
            peer.forEachDescendant { labels.append($0.style.accessibilityLabel); roles.append($0.style.accessibilityRole) }
            XCTAssertTrue(labels.contains("Alex, Verified"))
            XCTAssertTrue(roles.contains("radioButton"))
            let toggle = try XCTUnwrap(elements["pending"]?.layoutChildren.first { $0.kind == .toggle })
            XCTAssertTrue(toggle.style.controlled)
            XCTAssertTrue(toggle.style.busy)
            let layout = LayoutEngine(measurer: TextSystem(theme: .light))
            for rtl in [false, true] {
                layout.rightToLeft = rtl
                layout.layout(runtime.root, in: CGSize(width: 320, height: 400))
                XCTAssertEqual(row.frame.height, 48)
                XCTAssertEqual(peer.frame.height, 49)
                XCTAssertEqual(separator.frame.height, 36)
                XCTAssertEqual(elements["arrow"]?.style.flipsForRightToLeft, rtl)
                XCTAssertEqual(try XCTUnwrap(elements["title"]).frame.midX > value.frame.midX, rtl)
            }
            for (id, expected) in [("sound", "sound"), ("peer", "peer"), ("pick", "pick-pick"), ("notify", "toggle-notify")] {
                let target = try XCTUnwrap(elements[id])
                runtime.perform(action: try XCTUnwrap(target.style.onTap), on: target)
                XCTAssertEqual(runtime.value(of: "last"), .string(expected))
                runtime.perform(action: try XCTUnwrap(target.style.onMenu), on: target)
                XCTAssertEqual(runtime.value(of: "last"), .string("menu-" + id))
            }
        }
    }
}

extension LoomCompilerXPCTests {
    func testSkinControlStateSlotsAndActions() throws {
        let source = """
        state last = ""
        on toggle(id) { last = id }
        VStack {
            Switch(true, enabled: false).id("switch")
            SwitchRow("Notify", true, "row", pending: true)
            PeerRow("peer", "peer:1", "Sam", switchable: true)
            Checkbox(true, selectedImage: "check", unselectedImage: "next").id("check")
            Radio(false).id("radio")
            BoxCheckbox(true, enabled: false).id("box")
            TextButton("Save", width: 160, height: 40, selected: true).id("save").onTap { last = "save" }
            TextButton("Archive", subtitle: "Later", image: "check", imageRight: true, enabled: false).id("pair")
            TextButton("Wait", loading: true).id("busy")
            ImageButton("check", width: 36, height: 36, hoverImage: "next").id("icon").accessibility("Done").onTap { last = "icon" }
        }
        """
        var changes = [String: String]()
        for name in controlContracts {
            let contract = try XCTUnwrap(LoomSkinContracts.named(name))
            let definition = try XCTUnwrap(LoomSkinContracts.definition(name))
            XCTAssertTrue(definition.hasPrefix("component \(name)(\(contract.parameters.joined(separator: ", "))) {"))
            XCTAssertFalse(contract.protected)
            XCTAssertTrue(contract.events.isEmpty)
            let end = try XCTUnwrap(definition.lastIndex(of: "}"))
            let flag = name == "Switch" ? "on" : "selected"
            changes[name] = definition[..<end] + ".border(\(flag) ? \"red\" : \"accent\", width: 1) }"
        }
        let parent = try officialSkin("desktop-base")
        let child = try layer(manifest("sample", ["extends": "desktop-base", "contracts": changes.mapValues { _ in 1 }]), components: changes)
        let custom = try client.compileSkin(LoomSkinPackage.chain([(parent, true), (child, false)]), build: 12)
        XCTAssertEqual(custom.failures, [:])
        for name in controlContracts { XCTAssertEqual(custom.implementations?[name], "sample") }
        let base = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        XCTAssertEqual(try LoomCompiler.compile(source, prelude: XCTUnwrap(custom.protectedPrelude)), base)
        var frames = [Bool: [String: CGRect]]()
        for (text, changed) in [(LoomPrelude.telegram, false), (try XCTUnwrap(custom.prelude), true)] {
            let prelude = try LoomCompiler.PreparedPrelude(text)
            for name in controlContracts {
                try LoomComponentContracts.check(XCTUnwrap(LoomSkinContracts.named(name)), prelude: prelude)
            }
            let document = try LoomCompiler.compile(source, prelude: prelude)
            XCTAssertEqual(LoomScreenContract(document), LoomScreenContract(base))
            let runtime = LoomRuntime(document: document, trust: .app)
            var elements = [String: Element]()
            runtime.root.forEachDescendant { if !$0.style.id.isEmpty { elements[$0.style.id] = $0 } }
            func control(_ id: String) throws -> Element { try XCTUnwrap(elements[id], id) }
            for id in ["switch", "check", "radio", "box", "save", "pair", "busy", "icon"] {
                let selected = ["switch", "check", "box", "save"].contains(id)
                XCTAssertEqual(try control(id).style.borderColor, changed ? .token(selected ? "red" : "accent") : nil, id)
            }
            for id in ["switch", "pair", "busy"] { XCTAssertTrue(try control(id).style.disabled, id) }
            let toggle = try XCTUnwrap(control("row").layoutChildren.first { $0.kind == .toggle })
            XCTAssertTrue(toggle.style.busy && toggle.style.controlled)
            XCTAssertEqual(toggle.style.borderColor, changed ? .token("red") : nil)
            var peerToggles = [Element]()
            try control("peer").forEachDescendant { if $0.kind == .toggle { peerToggles.append($0) } }
            XCTAssertEqual(peerToggles.count, 1)
            XCTAssertEqual(try XCTUnwrap(peerToggles.first).style.borderColor, changed ? .token("accent") : nil)
            XCTAssertEqual(try control("check").style.image, "next")
            XCTAssertEqual(try control("check").style.checkmark, "check")
            XCTAssertEqual(try control("check").style.value, 1)
            XCTAssertEqual(try control("check").style.accessibilityRole, "checkBox")
            XCTAssertEqual(try control("radio").style.accessibilityRole, "radioButton")
            XCTAssertEqual(try control("box").style.accessibilityRole, "none")
            XCTAssertEqual(try control("icon").style.accessibilityLabel, "Done")
            XCTAssertEqual(try control("icon").layoutChildren.first?.style.hoverImage, "next")
            XCTAssertEqual(try control("pair").layoutChildren.first?.layoutChildren.map { $0.style.text }, ["Archive", "Later"])
            XCTAssertEqual(try control("pair").layoutChildren.last?.style.image, "check")
            let layout = LayoutEngine(measurer: TextSystem(theme: .light))
            for rtl in [false, true] {
                layout.rightToLeft = rtl
                layout.layout(runtime.root, in: CGSize(width: 360, height: 520))
                XCTAssertEqual(try control("save").frame.size, CGSize(width: 160, height: 40))
                XCTAssertEqual(try control("icon").frame.size, CGSize(width: 36, height: 36))
                XCTAssertEqual(try control("box").frame.size, CGSize(width: 22, height: 22))
                let measured = elements.mapValues(\.frame)
                if changed { XCTAssertEqual(measured, frames[rtl]) } else { frames[rtl] = measured }
            }
            for id in ["save", "icon", "row"] {
                let target = try control(id)
                runtime.perform(action: try XCTUnwrap(target.style.onTap), on: target)
                XCTAssertEqual(runtime.value(of: "last"), .string(id))
            }
        }
    }

    func testSkinControlsRejectLostRolesInjectedEventsAndStaleVersions() throws {
        let changes = [
            "Switch": #"component Switch(on, enabled = true) { Toggle(value: on).onTap { emit("open") } }"#,
            "Checkbox": try XCTUnwrap(LoomSkinContracts.definition("Checkbox")).replacingOccurrences(of: ".accessibility(role: role)", with: ""),
            "Radio": try XCTUnwrap(LoomSkinContracts.definition("Radio")).replacingOccurrences(of: "radioButton", with: "checkBox"),
            "BoxCheckbox": try XCTUnwrap(LoomSkinContracts.definition("BoxCheckbox")),
            "IconButtonFrame": "component IconButtonFrame(image) { Image(image) }",
            "TextButtonFrame": try XCTUnwrap(LoomSkinContracts.definition("TextButtonFrame"))
        ]
        var versions = changes.mapValues { _ in 1 }
        versions["BoxCheckbox"] = 2
        versions.removeValue(forKey: "TextButtonFrame")
        let child = try layer(manifest("sample", ["extends": "desktop-base", "contracts": versions]), components: changes)
        let fallback = try client.compileSkin(LoomSkinPackage.chain([(try officialSkin("desktop-base"), true), (child, false)]), build: 12)
        XCTAssertEqual(Set(fallback.failures.keys), Set(controlContracts.map { "component." + $0 }))
        for name in controlContracts { XCTAssertEqual(fallback.implementations?[name], "desktop-base") }
    }
}

extension LoomCompilerXPCTests {
    static let squareBubble = """
    component BubbleFrame(b, m, flip = true, torn = false, fly = nil, selected = false) {
        ZStack(alignment: .topLeading) {
            if startsWith(b.fm, "#") {
                BubbleFill(c: b.fm, w: b.w, h: b.h).animation(m)
            } else {
                Image(b.fill).contentMode(b.fm).frame(width: b.w, height: b.h).animation(m)
            }
        }.frame(width: b.w, height: b.h).cornerRadius(4).clip()
            .offset(x: torn ? 0 : b.x, y: torn ? 0 : b.y).flipsForRightToLeft(flip).animation(torn ? nil : m)
    }
    """

    func testSkinDraftFromATemplateRecordsContractVersionsThemeAndLocatedFailures() throws {
        var bytes = try client.editSkin(Data(), fields: ["skin": "square", "template": "desktop-base", "title": "Square"])
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        var manifest = try XCTUnwrap(object["manifest"] as? [String: Any])
        XCTAssertEqual(object["formatVersion"] as? Int, 2)
        XCTAssertNil(object["style"])
        XCTAssertEqual(manifest["extends"] as? String, "desktop-base")
        XCTAssertEqual(manifest["version"] as? String, "1.0.0")
        XCTAssertEqual(manifest["platform"] as? String, "macos")
        XCTAssertThrowsError(try client.compileSkin(bytes, build: 1)) { XCTAssertEqual(LoomSkinPackage.missingParent($0), "desktop-base") }
        XCTAssertThrowsError(try client.editSkin(Data(), fields: ["skin": "square", "template": "square"]))
        let empty = try client.compileSkin(try client.editSkin(Data(), fields: ["skin": "bare", "template": "empty"]), build: 1)
        XCTAssertNil(empty.manifest.extends)
        XCTAssertEqual(empty.failures, [:])

        let version = try XCTUnwrap(LoomSkinContracts.named("BubbleFrame")).version
        bytes = try client.editSkin(bytes, fields: ["component": "BubbleFrame", "source": Self.squareBubble])
        bytes = try client.editSkin(bytes, fields: ["style": ##"{"palette":{"day":{"accent":"#7347BE"},"night":{"accent":"#C3A4FF"}}}"##,
                                                    "theme": ##"{"icons":{"chat_header_translate":"accentIcon"}}"##])
        object = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        manifest = try XCTUnwrap(object["manifest"] as? [String: Any])
        XCTAssertEqual((manifest["contracts"] as? [String: Int])?["BubbleFrame"], version)
        XCTAssertEqual((object["theme"] as? [String: [String: String]])?["icons"], ["chat_header_translate": "accentIcon"])
        let base = try officialSkin("desktop-base")
        let applied = try client.compileSkin(LoomSkinPackage.chain([(base, true), (bytes, false)]), build: 1)
        XCTAssertEqual(applied.failures, [:])
        XCTAssertEqual(applied.implementations?["BubbleFrame"], "square")
        XCTAssertEqual(applied.style?.palette?.day?["accent"], "#7347BE")
        XCTAssertEqual(applied.theme?.icons["chat_header_translate"], "accentIcon")
        XCTAssertTrue(applied.prelude?.contains("cornerRadius(4).clip()") == true)

        let broken = Self.squareBubble.replacingOccurrences(of: ".cornerRadius(4)", with: ".cornerRadius(4")
        let failing = try client.compileSkin(LoomSkinPackage.chain([(base, true), (try client.editSkin(bytes, fields: ["component": "BubbleFrame", "source": broken]), false)]), build: 1)
        let failure = try XCTUnwrap(failing.failures["component.BubbleFrame"])
        XCTAssertTrue(failure.range(of: #"^\d+:\d+: "#, options: .regularExpression) != nil, failure)
        XCTAssertEqual(failing.implementations?["BubbleFrame"], "desktop-base")
        let emitting = Self.squareBubble.replacingOccurrences(of: ".animation(torn ? nil : m)", with: ".animation(torn ? nil : m).onTap { emit(\"send\") }")
        let refused = try client.compileSkin(LoomSkinPackage.chain([(base, true), (try client.editSkin(bytes, fields: ["component": "BubbleFrame", "source": emitting]), false)]), build: 1)
        XCTAssertNotNil(refused.failures["component.BubbleFrame"])

        bytes = try client.editSkin(bytes, fields: ["component": "BubbleFrame", "source": ""])
        bytes = try client.editSkin(bytes, fields: ["theme": ##"{"icons":{"chat_header_translate":null}}"##])
        object = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        XCTAssertNil((object["manifest"] as? [String: Any])?["contracts"])
        XCTAssertNil(object["theme"])
        XCTAssertEqual((object["components"] as? [String: String]) ?? [:], [:])
        XCTAssertThrowsError(try client.editSkin(bytes, fields: ["theme": ##"{"colors":{}}"##]))
    }
}

extension LoomCompilerXPCTests {
    func testSkinTdesktopAlertIsReadyOnFirstResolveAfterPreparation() throws {
        let package = try client.compileSkin(LoomSkinPackage.chain([(try officialSkin("desktop-base"), true), (try officialSkin("tdesktop"), true)]), build: 1)
        let protectedPrelude = try XCTUnwrap(package.protectedPrelude)
        let id = "alerts.modal"
        let source = try String(contentsOf: packages.appendingPathComponent("InputDataUI/Sources/InputDataUI/Loom/\(id).loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let bundled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        let skinned = try LoomCompiler.compile(source, prelude: protectedPrelude, libraries: libraries, trust: .app)
        let tdesktopAction: (Document) -> Bool = { $0.nodes.contains { $0.prop(.id) == .constant(.string("cancel")) } }
        XCTAssertFalse(tdesktopAction(bundled))
        XCTAssertTrue(tdesktopAction(skinned))
        XCTAssertTrue(LoomScreenContract(bundled).accepts(LoomScreenContract(skinned)), "the tdesktop alert keeps the bundled screen contract")

        let savedCompile = LoomCompilation.compile, savedCompileWithModules = LoomCompilation.compileWithModules
        LoomCompilation.compile = { try LoomCompilation.inProcess($0, prelude: $1, libraries: $2, trust: $3) }
        LoomCompilation.compileWithModules = { try LoomCompilation.inProcess($0, prelude: $1, libraries: $2, trust: $3, modules: $4, sourceID: $5) }
        defer { LoomCompilation.compile = savedCompile; LoomCompilation.compileWithModules = savedCompileWithModules }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("skin-alert-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let overrides = root.appendingPathComponent("overrides")
        try FileManager.default.createDirectory(at: overrides, withIntermediateDirectories: true)
        let watcher = LoomOverrideWatcher.shared(overrides)
        let store = watcher.userPrelude
        let subscription = watcher.subscribe(id: id) {}
        defer { withExtendedLifetime(subscription) {} }
        var resolver = LoomScreenResolver(directory: overrides, prelude: LoomPrelude.telegram)
        resolver.libraries = libraries
        resolver.grantsAppAccess = true
        resolver.userPrelude = store
        let skin = LoomScreenResolver.Skin(prelude: package.prelude, protectedPrelude: protectedPrelude, source: root.appendingPathComponent("tdesktop.tgskin"),
                                           isLocked: { _ in false }, isProtected: LoomSkinPolicy.isProtected,
                                           replacement: { package.document($0, replacing: true) }, failed: { package.failures[$0] != nil })
        store.install(resolver: resolver, abi: "abi-1", cacheDirectory: root.appendingPathComponent("cache"), servedKey: { _ in "" }, screens: { completion in
            completion([LoomUserPrelude.Screen(id: id, source: { Data(source.utf8) })])
        }, warm: false)
        XCTAssertFalse(store.isPrepared(skin))
        store.prepare(skin, within: 30) {}
        XCTAssertTrue(store.waitUntilIdle())
        XCTAssertTrue(store.isPrepared(skin))
        LoomScreenResolver.activeSkin = { skin }
        defer { LoomScreenResolver.activeSkin = nil }
        store.componentsChanged()
        let (document, origin) = resolver.resolve(id: id, bundled: bundled)
        XCTAssertEqual(origin, .userPrelude(skin.source))
        XCTAssertTrue(tdesktopAction(document), "the alert draws tdesktop's flat actions, not the built-in pills")
    }
}

extension LoomCompilerXPCTests {
    func testSkinOfficialChainStylesProtectedScreensAndLocalProjectsKeepOnlyProtectedContracts() throws {
        let base = try officialSkin("desktop-base"), data = try officialSkin("tdesktop")
        let official = try client.compileSkin(LoomSkinPackage.chain([(base, true), (data, true)]), build: 1)
        let project = try client.editSkin(Data(), fields: ["skin": "local-paper", "template": "tdesktop", "title": "Paper"])
        let copy = try client.compileSkin(LoomSkinPackage.chain([(base, true), (data, true), (project, false)]), build: 1)
        let prelude = try XCTUnwrap(official.prelude)
        XCTAssertEqual(official.protectedPrelude, prelude)
        let copyProtected = try XCTUnwrap(copy.protectedPrelude)
        XCTAssertNotEqual(copyProtected, copy.prelude)
        let libraries = LoomTelegramLibraries.registry()
        let paths = ["settings.appupdate": "SettingsUI/Sources/SettingsUI/Loom/settings.appupdate.loom",
                     "alerts.modal": "InputDataUI/Sources/InputDataUI/Loom/alerts.modal.loom"]
        let tdesktopAction: (Document) -> Bool = { $0.nodes.contains { $0.prop(.id) == .constant(.string("cancel")) } }
        var sources = [String: String]()
        var skinned = [String: Document]()
        var bundled = [String: Document]()
        for (id, path) in paths {
            XCTAssertTrue(LoomSkinPolicy.isProtected(id), id)
            let source = try String(contentsOf: packages.appendingPathComponent(path), encoding: .utf8)
            func compile(_ text: String) throws -> Document { try LoomCompiler.compile(source, prelude: text, libraries: libraries, trust: .app) }
            sources[id] = source
            bundled[id] = try compile(LoomPrelude.telegram)
            skinned[id] = try compile(prelude)
            XCTAssertNotEqual(skinned[id], bundled[id], "\(id) takes tdesktop's look under the official chain")
            XCTAssertTrue(LoomScreenContract(try XCTUnwrap(bundled[id])).accepts(LoomScreenContract(try XCTUnwrap(skinned[id]))), id)
            let imported = try compile(copyProtected)
            XCTAssertNotEqual(imported, skinned[id])
            if id == "settings.appupdate" { XCTAssertEqual(imported, bundled[id]) }
            if id == "alerts.modal" { XCTAssertTrue(tdesktopAction(imported)) }
        }

        let savedCompile = LoomCompilation.compile, savedCompileWithModules = LoomCompilation.compileWithModules
        LoomCompilation.compile = { try LoomCompilation.inProcess($0, prelude: $1, libraries: $2, trust: $3) }
        LoomCompilation.compileWithModules = { try LoomCompilation.inProcess($0, prelude: $1, libraries: $2, trust: $3, modules: $4, sourceID: $5) }
        defer {
            LoomCompilation.compile = savedCompile
            LoomCompilation.compileWithModules = savedCompileWithModules
        }
        for (package, isOfficial) in [(official, true), (copy, false)] {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("skin-protected-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            let overrides = root.appendingPathComponent("overrides")
            try FileManager.default.createDirectory(at: overrides, withIntermediateDirectories: true)
            let store = LoomUserPrelude()
            var resolver = LoomScreenResolver(directory: overrides, prelude: LoomPrelude.telegram)
            resolver.libraries = libraries
            resolver.grantsAppAccess = true
            resolver.userPrelude = store
            let text = package.prelude.map(LoomPreludeText.init)
            let protectedText = package.protectedPrelude.flatMap { $0 == package.prelude ? text : LoomPreludeText($0) }
            XCTAssertEqual(protectedText === text, isOfficial)
            let skin = LoomScreenResolver.Skin(preludeText: text, protectedPreludeText: protectedText, source: root.appendingPathComponent("tdesktop.tgskin"),
                                               isLocked: { _ in false }, isProtected: LoomSkinPolicy.isProtected,
                                               replacement: { package.document($0, replacing: true) }, failed: { package.failures[$0] != nil })
            LoomScreenResolver.activeSkin = { skin }
            defer { LoomScreenResolver.activeSkin = nil }
            store.install(resolver: resolver, abi: "abi-1", cacheDirectory: root.appendingPathComponent("cache"), servedKey: { _ in "" }, screens: { completion in
                completion(sources.map { id, source in LoomUserPrelude.Screen(id: id, source: { Data(source.utf8) }) })
            })
            XCTAssertTrue(store.waitUntilIdle())
            for id in paths.keys {
                let (document, _) = resolver.resolve(id: id, bundled: try XCTUnwrap(bundled[id]))
                if id == "alerts.modal" { XCTAssertTrue(tdesktopAction(document)) }
                if isOfficial {
                    XCTAssertEqual(document, skinned[id], "\(id) resolves with the official skin's look")
                } else {
                    XCTAssertNotEqual(document, skinned[id], id)
                    if id == "settings.appupdate" { XCTAssertEqual(document, bundled[id], id) }
                }
            }
        }
    }
}

extension LoomCompilerXPCTests {
    func testEveryOfficialSkinKeepsTheBoxAndNavigationChromeContracts() throws {
        let libraries = LoomTelegramLibraries.registry()
        let paths = ["modal.chrome": "InputDataUI/Sources/InputDataUI/Loom/modal.chrome.loom", "navigation.bar": "LoomAppKit/Sources/LoomAppKit/Loom/navigation.bar.loom",
                     "chatlist.search-field": "ChatListUI/Sources/ChatListUI/Loom/chatlist.search-field.loom"]
        var sources = [String: String]()
        var bundled = [String: Document]()
        for (id, path) in paths {
            let source = try String(contentsOf: packages.appendingPathComponent(path), encoding: .utf8)
            sources[id] = source
            bundled[id] = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        }
        let savedCompile = LoomCompilation.compile
        let savedCompileWithModules = LoomCompilation.compileWithModules
        LoomCompilation.compile = { try LoomCompilation.inProcess($0, prelude: $1, libraries: $2, trust: $3) }
        LoomCompilation.compileWithModules = { try LoomCompilation.inProcess($0, prelude: $1, libraries: $2, trust: $3, modules: $4, sourceID: $5) }
        defer {
            LoomCompilation.compile = savedCompile
            LoomCompilation.compileWithModules = savedCompileWithModules
        }
        let base = try officialSkin("desktop-base")
        for leaf in ["desktop-base", "tdesktop"] {
            let layers = leaf == "desktop-base" ? [(base, true)] : [(base, true), (try officialSkin(leaf), true)]
            let official = try client.compileSkin(LoomSkinPackage.chain(layers), build: 1)
            let prelude = try XCTUnwrap(official.prelude, leaf)
            if leaf == "tdesktop" {
                for contract in ["ModalChromeHeader", "NavigationBarSurface", "NavigationBarContent", "SearchFieldFrame"] {
                    XCTAssertEqual(official.implementations?[contract], "tdesktop", contract)
                }
            }
            var skinned = [String: Document]()
            for (id, source) in sources {
                skinned[id] = try LoomCompiler.compile(source, prelude: prelude, libraries: libraries, trust: .app)
                let contract = LoomScreenContract(try XCTUnwrap(bundled[id]))
                let candidate = LoomScreenContract(try XCTUnwrap(skinned[id]))
                XCTAssertTrue(contract.accepts(candidate), "\(leaf) \(id): host events \(candidate.hostEvents) for \(contract.hostEvents), missing ids \(Set(contract.ids).subtracting(candidate.ids).sorted())")
            }
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("skin-chrome-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            let overrides = root.appendingPathComponent("overrides")
            try FileManager.default.createDirectory(at: overrides, withIntermediateDirectories: true)
            let store = LoomUserPrelude()
            var resolver = LoomScreenResolver(directory: overrides, prelude: LoomPrelude.telegram)
            resolver.libraries = libraries
            resolver.grantsAppAccess = true
            resolver.userPrelude = store
            let text = official.prelude.map(LoomPreludeText.init)
            let skin = LoomScreenResolver.Skin(preludeText: text, protectedPreludeText: text, source: root.appendingPathComponent("\(leaf).tgskin"),
                                               isLocked: { _ in false }, isProtected: LoomSkinPolicy.isProtected,
                                               replacement: { official.document($0, replacing: true) }, failed: { official.failures[$0] != nil })
            LoomScreenResolver.activeSkin = { skin }
            defer { LoomScreenResolver.activeSkin = nil }
            store.install(resolver: resolver, abi: "abi-1", cacheDirectory: root.appendingPathComponent("cache"), servedKey: { _ in "" }, screens: { completion in
                completion(sources.map { id, source in LoomUserPrelude.Screen(id: id, source: { Data(source.utf8) }) })
            })
            XCTAssertTrue(store.waitUntilIdle())
            for id in paths.keys {
                let (document, origin) = resolver.resolve(id: id, bundled: try XCTUnwrap(bundled[id]))
                XCTAssertEqual(document, skinned[id], "\(leaf) \(id) resolves with the skin's look, origin \(origin)")
            }
        }
    }
}

extension LoomCompilerXPCTests {
    func testDesktopModalFooterCoversContentThatFlowsBehindIt() throws {
        let contract = try XCTUnwrap(LoomSkinContracts.named("ModalChromeFooter"))
        let base = try client.compileSkin(LoomSkinPackage.chain([(try officialSkin("desktop-base"), true)]), build: 1)
        let tdesktop = try client.compileSkin(LoomSkinPackage.chain([(try officialSkin("desktop-base"), true), (try officialSkin("tdesktop"), true)]), build: 1)
        for (skin, package) in [("desktop-base", base), ("tdesktop", tdesktop)] {
            let prelude = try LoomCompiler.PreparedPrelude(try XCTUnwrap(package.prelude))
            for (flows, fill) in [(true, "modalContainer"), (false, "background")] {
                let sample = contract.sample.replacingOccurrences(of: "\"flowsBehind\": false", with: "\"flowsBehind\": \(flows)")
                let runtime = LoomRuntime(document: try LoomCompiler.compile("ModalChromeFooter(\(sample))", prelude: prelude), trust: .app)
                var footer: Element?
                runtime.root.forEachDescendant { if $0.style.id == "modal.footer" { footer = $0 } }
                let bar = try XCTUnwrap(footer?.children.first, skin)
                XCTAssertEqual(bar.kind, .rect, skin)
                XCTAssertEqual(bar.style.background, .token(fill), "\(skin) flowsBehind \(flows)")
            }
        }
    }

    func testSkinPlatformsAndPerPlatformVariantResolution() throws {
        let parentManifest = manifest("base-multi", ["abstract": true, "platforms": ["macos", "linux", "ios", "android"], "contracts": ["ListCard": 1]])
        let parentObject: [String: Any] = [
            "formatVersion": 2,
            "manifest": parentManifest,
            "style": ["tokens": ["cardCornerRadius": 14, "rowInset": 18, "sectionGap": 16]],
            "variants": [
                "desktop": ["style": ["tokens": ["rowInset": 14]]],
                "mobile": ["style": ["tokens": ["rowInset": 22]]],
            ],
            "components": [
                "ListCard": "component ListCard(trailing = 1) { VStack(spacing: 0) { VStack(spacing: 0) { content; Spacer().frame(height: trailing) }.background(.card).cornerRadius(cardCornerRadius).clip().fillWidth() }.padding(h: pageInset) }"
            ],
        ]
        let childManifest = manifest("multi-child", ["extends": "base-multi", "platforms": ["macos", "linux", "ios"], "contracts": ["ListCard": 1, "ListSectionHeader": 1]])
        let childObject: [String: Any] = [
            "formatVersion": 2,
            "manifest": childManifest,
            "style": ["tokens": ["cardCornerRadius": 12], "day": ["accent": "#112233"]],
            "variants": [
                "desktop": [
                    "style": ["tokens": ["cardCornerRadius": 10], "day": ["accent": "#0E7C7B"]],
                    "components": [
                        "ListSectionHeader": "component ListSectionHeader(text, selectable = false, tight = false, table = false) { Text(text).font(.caption).color(.listGray).markdown().onLink { emit(\"link\", url) }.selectable(selectable).padding(leading: headerInset, top: tight ? 0 : 2, bottom: tight || table ? 4 : 6, trailing: pageInset) }"
                    ],
                ],
                "linux": [
                    "style": ["tokens": ["cardCornerRadius": 8]],
                ],
                "mobile": [
                    "style": ["tokens": ["cardCornerRadius": 20], "day": ["accent": "#6C5CE7"]],
                    "components": [
                        "ListSectionHeader": "component ListSectionHeader(text, selectable = false, tight = false, table = false) { Text(text).font(.caption).color(.accent).markdown().onLink { emit(\"link\", url) }.selectable(selectable).padding(leading: headerInset, top: tight ? 2 : 8, bottom: tight || table ? 6 : 10, trailing: pageInset) }"
                    ],
                ],
            ],
        ]
        let parentData = try JSONSerialization.data(withJSONObject: parentObject)
        let childData = try JSONSerialization.data(withJSONObject: childObject)
        let chain = try LoomSkinPackage.chain([(parentData, false), (childData, false)])

        let mac = try client.compileSkin(chain, build: 12, platform: "macos")
        XCTAssertEqual(mac.failures, [:])
        XCTAssertEqual(mac.style?.tokens?["cardCornerRadius"], 10)
        XCTAssertEqual(mac.style?.tokens?["rowInset"], 14)
        XCTAssertEqual(mac.style?.tokens?["sectionGap"], 16)
        XCTAssertEqual(mac.style?.day?["accent"], "#0E7C7B")
        XCTAssertEqual(mac.implementations?["ListSectionHeader"], "multi-child")

        let linux = try client.compileSkin(chain, build: 12, platform: "linux")
        XCTAssertEqual(linux.failures, [:])
        XCTAssertEqual(linux.style?.tokens?["cardCornerRadius"], 8)
        XCTAssertEqual(linux.style?.tokens?["rowInset"], 14)
        XCTAssertEqual(linux.style?.day?["accent"], "#0E7C7B")

        let ios = try client.compileSkin(chain, build: 12, platform: "ios")
        XCTAssertEqual(ios.failures, [:])
        XCTAssertEqual(ios.style?.tokens?["cardCornerRadius"], 20)
        XCTAssertEqual(ios.style?.tokens?["rowInset"], 22)
        XCTAssertEqual(ios.style?.day?["accent"], "#6C5CE7")

        XCTAssertThrowsError(try client.compileSkin(chain, build: 12, platform: "windows")) { error in
            XCTAssertTrue(String(describing: error).contains("Incompatible skin"))
        }

        let mismatchedObject: [String: Any] = [
            "formatVersion": 2,
            "manifest": manifest("mismatch", ["platforms": ["macos", "ios"], "contracts": ["ListCard": 1]]),
            "variants": [
                "desktop": ["components": ["ListCard": "component ListCard(trailing = 1) { VStack(spacing: 0) { content } }"]],
                "mobile": ["components": ["ListCard": "component ListCard(trailing = 2) { VStack(spacing: 0) { content } }"]],
            ],
        ]
        XCTAssertThrowsError(try client.compileSkin(try JSONSerialization.data(withJSONObject: mismatchedObject), build: 12, platform: "macos"))

        let adaptiveFolder = root.appendingPathComponent("skins/examples/adaptive")
        let adaptiveFiles = try LoomSkinFolder.read(adaptiveFolder, limit: LoomSkinFolder.maximumFolderBytes)
        let adaptivePackage = try LoomSkinFolder.package(adaptiveFiles)
        let roundTrip = try LoomSkinFolder.files(adaptivePackage)
        XCTAssertTrue(NSDictionary(dictionary: try LoomSkinFolder.package(roundTrip)).isEqual(to: adaptivePackage))
        let adaptiveBytes = try LoomSkinFolder.data(adaptivePackage)
        for (target, expectedRadius, expectedAccent) in [("macos", 10, "#0E7C7B"), ("linux", 8, "#0E7C7B"), ("ios", 18, "#6C5CE7")] {
            let compiled = try client.compileSkin(adaptiveBytes, build: 12, platform: target)
            XCTAssertEqual(compiled.failures, [:], target)
            XCTAssertEqual(compiled.style?.tokens?["cardCornerRadius"], expectedRadius, target)
            XCTAssertEqual(compiled.style?.day?["accent"], expectedAccent, target)
        }
    }
}
