import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class ForumTopicFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("ForumSettingsUI/Sources/ForumSettingsUI/Loom/forum.topic.loom"), encoding: .utf8)
    }

    private func find(_ runtime: LoomRuntime, _ match: (Element) -> Bool) -> [Element] {
        var found: [Element] = []
        func visit(_ e: Element) { if match(e) { found.append(e) }; e.children.forEach(visit) }
        visit(runtime.root)
        return found
    }

    private func media(_ runtime: LoomRuntime, _ prefix: String) -> [String] {
        find(runtime) { $0.kind == .media && $0.style.image.hasPrefix(prefix) }.map { String($0.style.image.dropFirst(prefix.count)) }
    }

    private func bar(_ runtime: LoomRuntime) -> (String, Bool) {
        guard case let .record(fields)? = runtime.value(of: "bar") else { return ("", false) }
        let enabled = fields["enabled"]?.isTruthy == true
        XCTAssertEqual(runtime.value(of: "canSave")?.isTruthy, enabled, "meta doneEnabled follows the doneState record")
        return (fields["title"]?.asString ?? "", enabled)
    }

    private func make(_ state: [String: Value], environmentStrings: [String: String]? = nil, _ calls: @escaping (String) -> Void) throws -> (LoomRuntime, (Value) -> Void) {
        let libraries = LoomTelegramLibraries.registry()
        var push: ((Value) -> Void)?
        libraries.implementSource("forum.editor") { args, _, update in
            calls("editor:" + args.map { $0.text }.joined(separator: ","))
            push = update
            return {}
        }
        libraries.implementAction("forum.create") { args, _ in calls("create:" + args.map { $0.text }.joined(separator: ",")) }
        libraries.implementAction("forum.save") { args, _ in calls("save:" + args.map { $0 == .null ? "nil" : $0.text }.joined(separator: ",")) }
        libraries.implementAction("forum.open") { args, _ in calls("open:" + args.map { $0.text }.joined(separator: ",")) }
        libraries.implementAction("forum.premiumAlert") { _, _ in calls("premium") }
        libraries.implementAction("ui.shake") { args, _ in calls("shake:" + args[0].text) }
        libraries.implementAction("ui.info") { args, _ in calls("info:" + args[0].text) }
        libraries.implementAction("navigate.back") { _, _ in calls("back") }
        let source = try source()
        XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user), "forum needs app trust")
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.title, "ForumTopic.Title.Create")
        XCTAssertEqual(doc.meta["done"]?.asString, "ForumTopic.Done.New")
        XCTAssertEqual(doc.meta["doneState"]?.asString, "bar")
        XCTAssertEqual(doc.meta["doneEnabled"]?.asString, "canSave")
        XCTAssertEqual(doc.meta["ready"]?.asString, "editor")
        XCTAssertEqual(doc.meta["analytics"]?.asString, "chat.forum_topic_editor")
        let environment = DefaultEnvironment(strings: environmentStrings ?? [
            "ForumTopic.New.TopicName": "ENTER TOPIC NAME",
            "ForumTopic.New.TopicIcon": "SELECT TOPIC ICON",
            "ForumTopic.Edit.TopicName": "TOPIC NAME",
            "ForumTopic.Edit.TopicIcon": "TOPIC ICON",
            "ForumTopic.Edit.General.Show": "Show in Topics",
        ])
        let runtime = LoomRuntime(document: doc, environment: environment, initialState: state, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        _ = runtime.handle("appear")
        _ = runtime.flush()
        return (runtime, { push?($0); _ = runtime.flush() })
    }

    private func handle(_ runtime: LoomRuntime, _ name: String, _ args: [Value] = []) {
        _ = runtime.handle(name, args)
        _ = runtime.flush()
    }

    private func pick(_ kind: String, _ fileId: String, color: Int = 0, title: String = "", premium: Bool = false) -> Value {
        .record(["kind": .string(kind), "fileId": .string(fileId), "color": .int(color), "title": .string(title), "premium": .bool(premium)])
    }

    private let create: [String: Value] = ["purpose": .string("create"), "peer": .string("-1001"), "icon": .record(["kind": .string("letter"), "fileId": .string(""), "color": .int(0), "title": .string("A")])]

    private func edit(icon: Value, general: Bool = false, hidden: Bool = false) -> [String: Value] {
        var emoji = ""
        if case let .record(fields) = icon, fields["kind"]?.asString == "emoji" { emoji = fields["fileId"]?.asString ?? "" }
        return ["purpose": .string("edit"), "peer": .string("-1001"), "threadId": .string(general ? "1" : "42"), "general": .bool(general),
         "name": .string("Topic"), "originalName": .string("Topic"), "originalIcon": .string(emoji),
         "hidden": .bool(hidden), "originalHidden": .bool(hidden), "icon": icon]
    }

    func testCreateFollowsTheNameAndOpensTheNewTopic() throws {
        var calls: [String] = []
        let (runtime, push) = try make(create) { calls.append($0) }
        XCTAssertEqual(calls, ["editor:-1001,false"])
        XCTAssertEqual(bar(runtime).0, "ForumTopic.Done.New")
        XCTAssertFalse(bar(runtime).1, "Create is disabled while the name is empty")
        XCTAssertEqual(media(runtime, "forumTopic:icon:"), ["letter:0:A"])
        XCTAssertEqual(media(runtime, "forumTopic:picker:"), ["letter:0:"])
        XCTAssertEqual(find(runtime) { $0.kind == .text }.map { $0.style.text }, ["ENTER TOPIC NAME", "SELECT TOPIC ICON"])
        XCTAssertTrue(find(runtime) { $0.kind == .toggle }.isEmpty)

        calls = []
        handle(runtime, "done")
        XCTAssertEqual(calls, ["shake:name"], "Return with an empty name shakes the field")

        push(.record(["ready": .bool(true), "canManage": .bool(true)]))
        handle(runtime, "input", [.string("name"), .string("Hello")])
        XCTAssertEqual(runtime.value(of: "name")?.asString, "Hello")
        XCTAssertEqual(media(runtime, "forumTopic:icon:"), ["letter:0:Hello"])
        XCTAssertEqual(media(runtime, "forumTopic:picker:"), ["letter:0:Hello"])
        XCTAssertTrue(bar(runtime).1)

        calls = []
        handle(runtime, "done")
        XCTAssertEqual(calls, ["create:created,-1001,Hello,"])

        calls = []
        handle(runtime, "created", [.string("77"), .string("")])
        XCTAssertEqual(calls, ["open:-1001,77"])
        calls = []
        handle(runtime, "created", [.string(""), .string("generic")])
        XCTAssertEqual(calls, ["info:ForumTopic.Error.Create"])
    }

    func testPickerPicksRespectPremiumAndSwitchTheIcon() throws {
        var calls: [String] = []
        let (runtime, _) = try make(create) { calls.append($0) }
        handle(runtime, "input", [.string("name"), .string("News")])
        calls = []

        let picker = try XCTUnwrap(find(runtime) { $0.kind == .media && $0.style.image.hasPrefix("forumTopic:picker:") }.first)
        runtime.perform(action: try XCTUnwrap(picker.style.onChange), on: picker, arguments: [pick("emoji", "555", premium: true)])
        _ = runtime.flush()
        XCTAssertEqual(calls, ["premium"])
        XCTAssertEqual(media(runtime, "forumTopic:icon:"), ["letter:0:News"])

        calls = []
        handle(runtime, "pick", [pick("emoji", "556")])
        XCTAssertEqual(calls, [])
        XCTAssertEqual(media(runtime, "forumTopic:icon:"), ["emoji:556"])
        XCTAssertEqual(media(runtime, "forumTopic:picker:"), ["emoji:556"])
        handle(runtime, "input", [.string("name"), .string("Newsroom")])
        XCTAssertEqual(media(runtime, "forumTopic:icon:"), ["emoji:556"], "a custom emoji icon does not follow the name")

        handle(runtime, "pick", [pick("letter", "", color: 0xFFD67E, title: "N")])
        XCTAssertEqual(media(runtime, "forumTopic:icon:"), ["letter:\(0xFFD67E):N"])
        XCTAssertEqual(media(runtime, "forumTopic:picker:"), ["letter:\(0xFFD67E):Newsroom"])
        handle(runtime, "input", [.string("name"), .string("Board")])
        XCTAssertEqual(media(runtime, "forumTopic:icon:"), ["letter:\(0xFFD67E):Board"])

        calls = []
        handle(runtime, "pick", [pick("emoji", "557")])
        handle(runtime, "done")
        XCTAssertEqual(calls, ["create:created,-1001,Board,557"])
    }

    func testEditSavesOnlyWhatChangedAndGoesBack() throws {
        var calls: [String] = []
        let icon: Value = .record(["kind": .string("emoji"), "fileId": .string("999"), "color": .int(0), "title": .string("")])
        let (runtime, _) = try make(edit(icon: icon)) { calls.append($0) }
        XCTAssertEqual(calls, ["editor:-1001,false"])
        XCTAssertEqual(bar(runtime).0, "ForumTopic.Done.Edit")
        XCTAssertFalse(bar(runtime).1, "Done is disabled until something changes")
        XCTAssertEqual(find(runtime) { $0.kind == .text }.map { $0.style.text }, ["TOPIC NAME", "TOPIC ICON"])

        calls = []
        handle(runtime, "done")
        XCTAssertEqual(calls, [], "nothing edited: Done does nothing")

        handle(runtime, "pick", [pick("emoji", "999", premium: true)])
        XCTAssertEqual(calls, [], "the topic's own premium icon stays allowed")
        XCTAssertFalse(bar(runtime).1)

        handle(runtime, "input", [.string("name"), .string("Renamed")])
        XCTAssertTrue(bar(runtime).1)
        handle(runtime, "done")
        XCTAssertEqual(calls, ["save:saved,-1001,42,Renamed,999,nil"])

        calls = []
        handle(runtime, "saved", [.string("")])
        XCTAssertEqual(calls, ["back"])
        calls = []
        handle(runtime, "saved", [.string("generic")])
        XCTAssertEqual(calls, ["info:ForumTopic.Error.Edit"])

        handle(runtime, "input", [.string("name"), .string("Topic")])
        XCTAssertFalse(bar(runtime).1)
        handle(runtime, "pick", [pick("letter", "", color: 0x6FB9F0, title: "T")])
        XCTAssertTrue(bar(runtime).1, "dropping the custom emoji is an edit")
        calls = []
        handle(runtime, "done")
        XCTAssertEqual(calls, ["save:saved,-1001,42,Topic,,nil"])

        handle(runtime, "input", [.string("name"), .string("")])
        XCTAssertFalse(bar(runtime).1)
        calls = []
        handle(runtime, "done")
        XCTAssertEqual(calls, ["shake:name"])
    }

    func testLetterIconTopicIsNotEditedUntilSomethingChanges() throws {
        var calls: [String] = []
        let icon: Value = .record(["kind": .string("letter"), "fileId": .string(""), "color": .int(0x8EEE98), "title": .string("Topic")])
        let (runtime, _) = try make(edit(icon: icon)) { calls.append($0) }
        XCTAssertFalse(bar(runtime).1)
        XCTAssertEqual(media(runtime, "forumTopic:icon:"), ["letter:\(0x8EEE98):Topic"])
        calls = []
        handle(runtime, "done")
        XCTAssertEqual(calls, [])
    }

    func testGeneralTopicShowsTheSwitchEnabledByTheManageRight() throws {
        var calls: [String] = []
        let icon: Value = .record(["kind": .string("general"), "fileId": .string(""), "color": .int(0), "title": .string("")])
        let (runtime, push) = try make(edit(icon: icon, general: true)) { calls.append($0) }
        XCTAssertEqual(calls, ["editor:-1001,true"])
        XCTAssertTrue(media(runtime, "forumTopic:picker:").isEmpty)
        XCTAssertEqual(media(runtime, "forumTopic:icon:"), ["general"])
        XCTAssertEqual(find(runtime) { $0.kind == .text }.map { $0.style.text }.prefix(3), ["TOPIC NAME", "TOPIC ICON", "Show in Topics"])
        let toggle = try XCTUnwrap(find(runtime) { $0.kind == .toggle }.first)
        XCTAssertTrue(toggle.style.value > 0.5, "Show is on while the topic is visible")
        XCTAssertTrue(toggle.style.disabled, "disabled until the manage right is known")

        push(.record(["ready": .bool(true), "canManage": .bool(true)]))
        let enabled = try XCTUnwrap(find(runtime) { $0.kind == .toggle }.first)
        XCTAssertFalse(enabled.style.disabled)

        handle(runtime, "toggle", [.string("hidden")])
        XCTAssertEqual(runtime.value(of: "hidden"), .bool(true))
        XCTAssertTrue(bar(runtime).1)
        calls = []
        handle(runtime, "done")
        XCTAssertEqual(calls, ["save:saved,-1001,1,nil,,true"])
    }

    func testLegacyRawL10nKeysAndOrderForCreateEditAndGeneral() throws {
        func summary(_ runtime: LoomRuntime) -> [String] {
            find(runtime) { $0.kind == .text || $0.kind == .textField || $0.kind == .media || $0.kind == .toggle }.map { element in
                switch element.kind {
                case .text: return "text:\(element.style.text)"
                case .textField: return "field:\(element.style.id):\(element.style.placeholder):\(element.style.limit)"
                case .media: return "media:\(element.style.image)"
                case .toggle: return "toggle:\(element.style.value > 0.5):\(element.style.disabled)"
                default: return ""
                }
            }
        }

        let (createRuntime, _) = try make(create, environmentStrings: [:]) { _ in }
        XCTAssertEqual(bar(createRuntime).0, "ForumTopic.Done.New")
        XCTAssertFalse(bar(createRuntime).1)
        XCTAssertEqual(summary(createRuntime), [
            "text:ForumTopic.New.TopicName",
            "field:name:ForumTopic.Name.Placeholder:0",
            "media:forumTopic:icon:letter:0:A",
            "text:ForumTopic.New.TopicIcon",
            "media:forumTopic:picker:letter:0:",
        ])

        let letterIcon: Value = .record(["kind": .string("letter"), "fileId": .string(""), "color": .int(0x6FB9F0), "title": .string("Topic")])
        let (editRuntime, _) = try make(edit(icon: letterIcon), environmentStrings: [:]) { _ in }
        XCTAssertEqual(bar(editRuntime).0, "ForumTopic.Done.Edit")
        XCTAssertFalse(bar(editRuntime).1)
        XCTAssertEqual(summary(editRuntime), [
            "text:ForumTopic.Edit.TopicName",
            "field:name:ForumTopic.Name.Placeholder:0",
            "media:forumTopic:icon:letter:\(0x6FB9F0):Topic",
            "text:ForumTopic.Edit.TopicIcon",
            "media:forumTopic:picker:letter:\(0x6FB9F0):Topic",
        ])

        let longName = String(repeating: "a", count: 102)
        handle(editRuntime, "input", [.string("name"), .string(longName)])
        XCTAssertEqual(bar(editRuntime).0, "ForumTopic.Done.Edit")
        XCTAssertTrue(bar(editRuntime).1)
        XCTAssertEqual(summary(editRuntime), [
            "text:ForumTopic.Edit.TopicName",
            "field:name:ForumTopic.Name.Placeholder:0",
            "text:26",
            "media:forumTopic:icon:letter:\(0x6FB9F0):\(longName)",
            "text:ForumTopic.Edit.TopicIcon",
            "media:forumTopic:picker:letter:\(0x6FB9F0):\(longName)",
        ])

        let generalIcon: Value = .record(["kind": .string("general"), "fileId": .string(""), "color": .int(0), "title": .string("")])
        let (generalRuntime, pushGeneral) = try make(edit(icon: generalIcon, general: true), environmentStrings: [:]) { _ in }
        XCTAssertEqual(bar(generalRuntime).0, "ForumTopic.Done.Edit")
        XCTAssertFalse(bar(generalRuntime).1)
        XCTAssertEqual(find(generalRuntime) { $0.style.id == "hidden" }.count, 1)
        XCTAssertEqual(summary(generalRuntime), [
            "text:ForumTopic.Edit.TopicName",
            "field:name:ForumTopic.Name.Placeholder:0",
            "media:forumTopic:icon:general",
            "text:ForumTopic.Edit.TopicIcon",
            "text:ForumTopic.Edit.General.Show",
            "toggle:true:true",
            "text:ForumTopic.Edit.General.Info",
        ])

        pushGeneral(.record(["ready": .bool(true), "canManage": .bool(true)]))
        XCTAssertEqual(summary(generalRuntime), [
            "text:ForumTopic.Edit.TopicName",
            "field:name:ForumTopic.Name.Placeholder:0",
            "media:forumTopic:icon:general",
            "text:ForumTopic.Edit.TopicIcon",
            "text:ForumTopic.Edit.General.Show",
            "toggle:true:false",
            "text:ForumTopic.Edit.General.Info",
        ])
    }
}
