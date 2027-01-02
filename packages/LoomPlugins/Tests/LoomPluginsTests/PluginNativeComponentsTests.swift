#if canImport(AppKit)
import AppKit
#endif
import Foundation
import LoomCompiler
import LoomCompilerXPC
@_spi(LoomTools) import LoomUI
import XCTest
@_spi(LoomPluginTools) @testable import LoomPlugins

final class PluginNativeComponentsTests: PluginArchiveTestCase {
    private func files(_ source: String) throws -> [String: Data] {
        try pluginFixtureFiles(id: "org.example.natives", name: "Natives", source: source,
                               entries: [["id": "settings", "point": "settings", "document": "main", "title": "Natives"]])
    }

    private func denial(_ source: String) -> String? {
        do {
            _ = try LoomPluginPackage(files: files(source))
            return nil
        } catch let LoomPluginError.denied(message) {
            return message
        } catch {
            return "\(error)"
        }
    }

    func testEnginePaintedComponentsCompileAndRunWithoutNativeControls() throws {
        startPluginTestApplication()
        let source = """
        state on = true
        state level = 0.4
        state query = ""
        VStack(spacing: 8) {
            Toggle(isOn: $on).id("switch")
            Text("Glass").padding(8).glass(radius: 12, interactive: true).id("glass")
            Text("Material").padding(8).backdrop(material: "window").id("material")
            Slider(value: $level).frame(width: 200).id("slider")
            SearchField("Search", text: $query).id("search")
        }
        """
        let document = try LoomCompiler.compile(source, libraries: LoomPluginLibraries.declarations(), trust: .user)
        XCTAssertNil(LoomSandboxViews.violation(document, profile: .plugin))
        XCTAssertNoThrow(try LoomPluginRuntime.validate(document, manifest: LoomPluginPackage(files: files(source)).manifest))
        var context = LoomUIContext(theme: .light, localize: { $0 })
        LoomSandboxNatives().apply(to: &context)
        #if canImport(AppKit)
        XCTAssertNil(context.makeNativeControl)
        #endif
        context.sandboxHost = .addon
        let page = LoomApplicationPage(id: "addon", document: document, context: context, initialState: [:], frame: CGRect(x: 0, y: 0, width: 360, height: 400), trust: .user)
        let view = try XCTUnwrap(page.platformView)
        view.updateNow()
        for id in ["switch", "glass", "material", "slider", "search"] { XCTAssertNotNil(view.element(withId: id), id) }
    }

    func testBlockedComponentsAreRejectedWithAClearReason() {
        let blocked: [(String, String)] = [
            ("Media(\"photo:1\").frame(width: 40, height: 40)", "Media is one of the unsupported views in add-ons"),
            ("state code = \"\"\nCodeField(count: 5, code: $code)", "CodeField is one of the unsupported views in add-ons"),
            ("Text(\"Blur\").backdrop(blur: 20)", "Raw backdrop filters are one of the unsupported views in add-ons"),
            ("state r = 20\nText(\"Blur\").backdrop(blur: r)", "Raw backdrop filters are one of the unsupported views in add-ons"),
            ("VStack { for i in range(3) key i { Text(\"\\(i)\").glass(radius: 8) } }", "Glass and material backgrounds can't repeat inside for loops"),
            ("VStack {\n" + (0..<17).map { "Text(\"\($0)\").glass(radius: 8)" }.joined(separator: "\n") + "\n}", "limited to 16 views per document"),
            ("Text(\"**x**\").markdown()", "markdown and rich text is one of the unsupported views in add-ons"),
        ]
        for (source, snippet) in blocked {
            XCTAssertTrue(denial(source)?.contains(snippet) == true, source)
        }
        XCTAssertNil(denial("state t = \"accent\"\nText(\"Glass\").glass(radius: 8, tint: t)"))
        XCTAssertNil(denial("Text(\"Material\").backdrop(material: \"menu\")"))
    }
}
