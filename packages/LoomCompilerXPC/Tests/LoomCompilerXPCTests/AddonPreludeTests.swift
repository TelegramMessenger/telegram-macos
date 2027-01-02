import XCTest
import LoomCompiler
import LoomCompilerServer
@testable import LoomCompilerXPC
import LoomCore
import LoomTelegram
import LoomTelegramAddons
import LoomUI

final class AddonPreludeTests: XCTestCase {
    static let settings = """
    state notify = true
    state sound = "Note"
    state name = ""
    state level = 1
    state mode = 0
    state status = ""
    on toggle(id) { if id == "notify" { notify = !notify } }
    on open(id) { status = id }
    on select(id, value) { if id == "mode" { mode = value } else if id == "level" { level = value } }
    Screen {
        SectionGap()
        Header(text: "Notifications")
        Card {
            SwitchRow(title: "Show notifications", on: notify, id: "notify")
            RowSeparator()
            Row(id: "sound") { RowIcon(name: "icon.settingsNotifications"); RowTitle(text: "Sound"); Spacer(); RowValue(text: sound); RowNext() }
            RowSeparator(inset: 34)
            LinkRow(title: "Privacy", id: "privacy", value: "Everybody")
            RowSeparator()
            SelectorRow(title: "Mode", value: "Auto", id: "selector")
            RowSeparator()
            Row(id: "checked") { RowTitle(text: "Checked"); Spacer(); RowCheck(on: true) }
            RowSeparator()
            Row(id: "desc", height: 56) { RowTitleDesc(title: "Title", desc: "Description"); Spacer(); RowSwitch(on: notify) }
        }
        Footer(text: "Applies to new messages.")
        SectionGap()
        Card {
            InputRow(text: $name, id: "name", placeholder: "Name", limit: 60, counter: true)
            RowSeparator()
            SegmentRow(title: "Layout", subtitle: "How rows look", titles: ["List", "Grid"], selected: mode, id: "mode")
            RowSeparator()
            StepSliderRow(value: level, steps: ["S", "M", "L"], id: "level")
            RowSeparator()
            PeerRow(id: "peer:2:42", avatar: "peer:2:42", title: "Design", status: "3 members", value: "5")
            RowSeparator(inset: 46)
            PeerRow(id: "peer:2:43", avatar: "peer:2:43", title: "Backend", selectable: true, checked: true)
            HStack(spacing: 10) { Checkbox(selected: true); Radio(selected: false); Switch(on: notify) }.padding(h: 14, v: 10)
            LoadingRow()
        }
        SectionGap()
        Card { ActionRow(title: "Reset", id: "reset", color: "red") }
        TextSeparator(text: "or")
        InputError(text: status)
        ErrorLabel(text: status, shown: status != "")
        HStack(spacing: 10) {
            ButtonSpinner()
            ButtonLoading(loading: notify) { Text("Save") }
            TextButton(title: "Open", padH: 20, height: 30, background: "accent", color: "accentText", radius: 15).onTap { status = "button" }.id("textButton")
            ImageButton(image: "icon.menuMore", width: 30, height: 30).id("imageButton")
            GlassButton(image: "icon.glassClose", size: 36).id("glassButton")
        }.padding(h: 20)
        ModalWideButton(title: "Save", color: "accentText", background: "accent").margin(h: 20, top: 10).id("save")
        RowLoading()
        RowTrailing(pending: notify) { RowNext() }
        RowSpinner()
    }
    """

    static let states = """
    state phase = "loading"
    if phase == "loading" { LoadingState() } else if phase == "empty" { EmptyState(text: "Nothing yet", header: "No items") } else {
        FillScreen { SettingsColumn { Card { Row(id: "a") { RowTitle(text: "A") } } } }
    }
    SettingsScreen { SectionGap() }
    """

    func compileAddon(_ source: String) throws -> Document {
        try LoomCompiler.compile(source, prelude: LoomAddonPrelude.source, libraries: LoomPluginLibraries.declarations(), trust: .user)
    }

    func testTheSubsetComesFromTheTelegramPreludeAndDropsMarkdownLinks() throws {
        let declared = LoomAddonPrelude.declarations(LoomAddonPrelude.source)
        let dependencies = ["PressRow", "StepControl", "Icon", "ListSectionGap", "ListSectionHeader", "ListCard", "ListRowFrame", "ListRowTitle", "ListRowTitleDesc", "RowAccessory", "TextButtonFrame", "IconButtonFrame", "FieldFrame", "TextFieldFrame", "SavedMessagesAvatar", "AvatarLook", "PaidStarsBadge"]
        XCTAssertEqual(Set(declared.keys), Set(LoomAddonPrelude.components).union(LoomAddonPrelude.addonOnly).union(dependencies))
        XCTAssertEqual(LoomAddonPrelude.signatures().count, LoomAddonPrelude.components.count + LoomAddonPrelude.addonOnly.count)
        XCTAssertTrue(LoomAddonPrelude.declarations(LoomPrelude.telegram)["Composer"] == nil, "Composer exists only for add-ons")
        let telegram = LoomAddonPrelude.declarations(LoomPrelude.telegram)
        let withDroppedStatements = ["PeerRow", "ModalWideButtonBody", "ButtonSpinner"]
        for name in LoomAddonPrelude.components + dependencies where !(["ListSectionHeader", "Footer"] + withDroppedStatements).contains(name) {
            XCTAssertEqual(declared[name], telegram[name], name)
        }
        for name in withDroppedStatements {
            let full = Set(try XCTUnwrap(telegram[name]).components(separatedBy: "\n"))
            XCTAssertTrue(Set(try XCTUnwrap(declared[name]).components(separatedBy: "\n")).isSubset(of: full), name)
        }
        XCTAssertTrue(try XCTUnwrap(declared["ButtonSpinner"]).contains("InfiniteProgress("))
        for name in ["ListSectionHeader", "Footer"] {
            let text = try XCTUnwrap(declared[name])
            XCTAssertFalse(text.contains(".markdown"), text)
            XCTAssertFalse(text.contains(".onLink"), text)
            XCTAssertTrue(text.contains(".font(.caption).color(.listGray)"), text)
        }
        XCTAssertFalse(LoomAddonPrelude.source.contains("l10n("))
        XCTAssertFalse(LoomAddonPrelude.source.contains("Media("))
        XCTAssertFalse(LoomAddonPrelude.source.contains("import "))
    }

    func testOnlyThePreludeCanMarkAComposer() throws {
        XCTAssertTrue(try compileAddon("Composer()").uses(.embedState))
        XCTAssertFalse(try compileAddon(#"Image("composer:glass")"#).uses(.embedState))
        XCTAssertThrowsError(try compileAddon(#"Image("composer:", marker: "composer")"#))
        XCTAssertThrowsError(try compileAddon(#"Image("composer:").embedState("composer")"#))
    }

    func testMultilineConstantsStayIntactBetweenComponents() throws {
        let source = LoomAddonPrelude.build("""
        component Screen() { content }
        let colors = [
            "base": "text",
            "link": "accent"
        ]
        component Header(text) { Text(text).color(colors["base"]) }
        """)
        let document = try LoomCompiler.compile("Header(text: \"Title\")", prelude: source, libraries: LoomWidgetProfile.libraries, trust: .untrusted)
        try LoomWidgetProfile.validate(document)
    }

    func testEveryComponentValidatesUnderThePluginAndWidgetProfiles() throws {
        for source in [Self.settings, Self.states] {
            let plugin = try compileAddon(source)
            XCTAssertNil(LoomSandboxViews.violation(plugin, profile: .plugin))
            XCTAssertNil(LoomPluginLibraries.declarations().violation(plugin, trust: .user))
            XCTAssertLessThan(plugin.nodeCount, 1024)
            let widget = try LoomCompiler.compile(source, prelude: LoomAddonPrelude.source, libraries: LoomWidgetProfile.libraries, trust: .untrusted)
            XCTAssertNoThrow(try LoomWidgetProfile.validate(widget))
        }
        let used = Set(LoomAddonPrelude.components)
        let mentioned = used.filter { Self.settings.contains($0 + "(") || Self.settings.contains($0 + " {") || Self.states.contains($0 + "(") || Self.states.contains($0 + " {") }
        XCTAssertEqual(used.subtracting(mentioned).subtracting(["ModalWideButtonBody", "SegmentText"]), [])
    }

    func testEveryAddonDesignSnippetCompilesAndValidatesAsAnAddon() throws {
        let guide = try XCTUnwrap(LoomDesignGuide.addons)
        let snippets = LoomDesignGuide.addonSnippetSources
        XCTAssertGreaterThanOrEqual(snippets.count, 6)
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("tools/loom/theme/themes.json")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var colors = Set<String>()
        var fonts = Set<String>()
        for case let theme as [String: Any] in json.values {
            if let values = theme["colors"] as? [String: Any] { colors.formUnion(values.keys) }
            if let values = theme["fonts"] as? [String: Any] { fonts.formUnion(values.keys) }
        }
        let vocabulary = LoomThemeVocabulary(colors: colors, fonts: fonts)
        let prelude = try LoomCompiler.PreparedPrelude(LoomAddonPrelude.source)
        let libraries = LoomPluginLibraries.declarations()
        for (index, snippet) in snippets.enumerated() {
            var warnings: [String] = []
            do {
                let document = try LoomCompiler.compile(snippet, prelude: prelude, libraries: libraries, trust: .user, theme: vocabulary, warnings: { warnings.append("\($0)") })
                XCTAssertNil(LoomSandboxViews.violation(document, profile: .plugin), "add-on design snippet \(index + 1)")
                XCTAssertNil(libraries.violation(document, trust: .user), "add-on design snippet \(index + 1)")
                XCTAssertLessThanOrEqual(document.nodeCount, 1024, "add-on design snippet \(index + 1)")
            } catch {
                XCTFail("add-on design snippet \(index + 1) does not compile: \(error)\n\(snippet)")
            }
            XCTAssertEqual(warnings, [], "add-on design snippet \(index + 1)")
        }
        let code = snippets.joined(separator: "\n")
        for appOnly in ["meta ", "title \"", "navigate.", "Media(", "ModalHeader(", "lottie:", "import ui"] {
            XCTAssertFalse(code.contains(appOnly), appOnly)
        }
        for appOnly in ["meta presentation =", "meta structuralAnimation", "loom shot", "{{", "duck"] {
            XCTAssertFalse(guide.contains(appOnly), appOnly)
        }
        for section in ["## In add-ons", "## Rules", "## Snippets", "## Components", "## Colors", "## Fonts", "## Spacing, radii and sizes", "## Motion", "### Settings page in cards", "### Chats from Telegram with avatars"] {
            XCTAssertTrue(guide.contains(section), section)
        }
        XCTAssertFalse(guide.contains("## Screen structure"))
        for name in LoomAddonPrelude.components {
            XCTAssertTrue(guide.contains("`" + name + "("), name)
        }
    }

    func testTheSettingsPageFitsTheNodeBudgetWithRoomToSpare() throws {
        let document = try compileAddon(Self.settings)
        XCTAssertLessThan(document.nodeCount, 400, "\(document.nodeCount) nodes")
    }

    func testAddonsCompiledInTheHelperGetTheComponentsAndStaySandboxed() throws {
        let client = LoomCompilerXPCTests.makeClient()
        let resolver: LoomModuleResolver = { _, _ in throw LoomCompilation.Failure(message: "no modules") }
        let document = try client.compilePlugin(Self.settings, sourceID: "documents/main.loom", modules: resolver)
        XCTAssertEqual(document.encoded(), try compileAddon(Self.settings).encoded())
        let widget = try client.compileWidget(Self.states)
        XCTAssertNoThrow(try LoomWidgetProfile.validate(widget.document))
        XCTAssertThrowsError(try client.compilePlugin("ModalPage(height: 300) { Text(\"x\") }", sourceID: "documents/main.loom", modules: resolver))
        XCTAssertThrowsError(try client.compilePlugin("ProfileIdentityCard(firstName: \"a\", lastName: \"b\", firstId: \"f\", lastId: \"l\", id: \"p\") { }", sourceID: "documents/main.loom", modules: resolver))
        let shadowed = try client.compilePlugin("component Card { Text(\"mine\").id(\"mine\") }\nCard()", sourceID: "documents/main.loom", modules: resolver)
        XCTAssertTrue(shadowed.has(.text))
        let smuggled = try LoomCompiler.compile("Header(text: \"x\")", prelude: LoomPrelude.telegram, libraries: LoomPluginLibraries.declarations(), trust: .user)
        XCTAssertNotNil(LoomSandboxViews.violation(smuggled, profile: .plugin))
    }

    func testCompileTimeStaysCloseToTheBarePluginCompile() throws {
        let plain = """
        state notify = true
        on toggle(id) { notify = !notify }
        VStack(spacing: 0, alignment: .leading) {
            HStack(spacing: 0) { Text("Show notifications").font(.row); Spacer(); Toggle(value: notify) }.padding(h: 14).frame(height: 40).fillWidth().onTap { emit("toggle", "notify") }.id("notify")
            Text("Applies to new messages.").font(.caption).color(.listGray).padding(leading: 34, top: 9, bottom: 2, trailing: 20)
        }.padding(h: 20).background(.background)
        """
        let libraries = LoomPluginLibraries.declarations()
        let parseStart = ProcessInfo.processInfo.systemUptime
        let prepared = try LoomCompiler.PreparedPrelude(LoomAddonPrelude.source)
        let parse = (ProcessInfo.processInfo.systemUptime - parseStart) * 1000
        func measure(_ compile: () throws -> Document) -> Double {
            var best = Double.infinity
            for _ in 0..<7 {
                let start = ProcessInfo.processInfo.systemUptime
                XCTAssertNoThrow(try compile())
                best = min(best, ProcessInfo.processInfo.systemUptime - start)
            }
            return best * 1000
        }
        let before = measure { try LoomCompiler.compile(plain, libraries: libraries, trust: .user) }
        let bare = measure { try LoomCompiler.compile(plain, prelude: prepared, libraries: libraries, trust: .user) }
        let components = measure { try LoomCompiler.compile(Self.settings, prelude: prepared, libraries: libraries, trust: .user) }
        let client = LoomCompilerXPCTests.makeClient()
        let service = measure {
            try client.compilePlugin(Self.settings, sourceID: "documents/main.loom") { _, _ in throw LoomCompilation.Failure(message: "no modules") }
        }
        print("addon compile: prelude parse once \(String(format: "%.2f", parse)) ms; hand-drawn page without prelude \(String(format: "%.2f", before)) ms, with the add-on prelude \(String(format: "%.2f", bare)) ms; settings page from components \(String(format: "%.2f", components)) ms, through the service entry \(String(format: "%.2f", service)) ms")
        XCTAssertLessThan(components, 250)
    }
}
