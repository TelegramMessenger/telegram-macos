import AppKit
import Foundation
import LoomCompiler
import LoomCore
import LoomTools
import XCTest
@testable import AssistantStudio

final class LoomDeveloperEditorTests: XCTestCase {
    private func labels(_ source: String, access: LoomDeveloperAccess) -> [String] {
        let editor = LoomCodeEditorView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        editor.completion = LoomDeveloperProjects.completionData(access: access)
        editor.setText(source, language: .loom)
        return editor.completions(source, cursor: (source as NSString).length).items.map(\.label)
    }

    func testCompletionFollowsTheAccessLevel() {
        let telegram = labels("import telegram\nstate x = 0\non go() { telegram.chats.", access: .full)
        XCTAssertTrue(telegram.contains("members"), "\(telegram)")
        let pluginAtUser = labels("import plugin\nstate x = 0\non go() { plugin.", access: .user)
        XCTAssertTrue(pluginAtUser.contains { $0.contains("openPanel") }, "\(pluginAtUser)")
        let accountAtUser = labels("import account\nstate x = 0\non go() { account.", access: .user)
        XCTAssertFalse(accountAtUser.contains("setPersonalChannel"), "\(accountAtUser)")
        let accountAtApp = labels("import account\nstate x = 0\non go() { account.", access: .app)
        XCTAssertTrue(accountAtApp.contains("setPersonalChannel"), "\(accountAtApp)")
        XCTAssertFalse(accountAtApp.contains("logout"), "\(accountAtApp)")
        let imports = labels("import ", access: .user)
        XCTAssertTrue(imports.contains("telegram"), "\(imports)")
        XCTAssertFalse(imports.contains("account"), "\(imports)")
        XCTAssertTrue(labels("import ", access: .app).contains("account"))
    }

    func testDocumentNamesViewsAndModifiersComplete() {
        let modifiers = labels("state counter = 0\ncomponent Badge(text) { Text(text) }\nScreen {\n    Text(\"x\").fo", access: .full)
        XCTAssertTrue(modifiers.contains { $0.hasPrefix("font") }, "\(modifiers)")
        let names = labels("state counter = 0\ncomponent Badge(text) { Text(text) }\non go() { cou", access: .full)
        XCTAssertTrue(names.contains("counter"), "\(names)")
        let views = labels("state counter = 0\ncomponent Badge(text) { Text(text) }\nScreen {\n    Ba", access: .full)
        XCTAssertTrue(views.contains { $0.hasPrefix("Badge") }, "\(views)")
    }

    func testManifestCompletesPermissionsAndExtensionPoints() {
        let editor = LoomCodeEditorView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        editor.jsonCompletions = LoomDeveloperProjects.manifestCompletions
        let permission = "{\n  \"permissions\": [{\"id\": \"chats."
        editor.setText(permission, language: .json)
        XCTAssertTrue(editor.completions(permission, cursor: (permission as NSString).length).items.contains { $0.label == "chats.read" })
        let point = "{\n  \"extensions\": [{\"point\": \"float"
        editor.setText(point, language: .json)
        XCTAssertEqual(editor.completions(point, cursor: (point as NSString).length).items.map(\.label), ["floatingPanel"])
        XCTAssertTrue(editor.completions("{ \"a\": 1 ", cursor: 9).items.isEmpty)
    }

    func testHighlighterTokenKinds() {
        let source = """
        import telegram
        // unread chats
        state count = 2
        on go() { telegram.chats.list("root", 30) }
        Screen { Text("n \\(count)").font(size: 13).color(.accent) }
        """
        let ns = source as NSString
        let tokens = LoomCodeEditorView.classify(source, language: .loom, libraries: ["telegram"])
        func kinds(_ text: String) -> Set<LoomCodeToken.Kind> {
            Set(tokens.filter { ns.substring(with: $0.range) == text }.map(\.kind))
        }
        XCTAssertTrue(kinds("import").contains(.keyword), "\(tokens)")
        XCTAssertTrue(kinds("state").contains(.keyword))
        XCTAssertTrue(tokens.contains { $0.kind == .comment && ns.substring(with: $0.range).contains("unread chats") })
        XCTAssertTrue(kinds("telegram").contains(.library))
        XCTAssertTrue(kinds("count").contains(.state))
        XCTAssertTrue(kinds("2").contains(.number))
        XCTAssertTrue(kinds("\"root\"").contains(.string))
        XCTAssertTrue(kinds("Text").contains(.view))
        XCTAssertTrue(kinds("font").contains(.member), "\(tokens.map { "\($0.kind):\(ns.substring(with: $0.range))" })")
        XCTAssertTrue(kinds("chats").contains(.member))
        XCTAssertTrue(kinds("accent").contains(.enumCase))
        XCTAssertTrue(kinds("\"n \\(count)\"").contains(.interpolation))

        let json = "{\"name\": \"Unread\", \"version\": 1, \"enabled\": true}"
        let jns = json as NSString
        let jsonTokens = LoomCodeEditorView.classify(json, language: .json)
        XCTAssertEqual(jsonTokens.map(\.kind), [.key, .string, .key, .number, .key, .literal])
        XCTAssertEqual(jns.substring(with: jsonTokens[1].range), "\"Unread\"")
        XCTAssertTrue(LoomCodeEditorView.classify("plain text", language: .plain).isEmpty)
    }
}
