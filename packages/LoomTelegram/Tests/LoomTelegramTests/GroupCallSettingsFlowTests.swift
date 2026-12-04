import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class GroupCallSettingsFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the call title input (managers only) renames the call on every edit with updateTitle(force: false) and once more with force: true when the modal closes: groupcall.setTitle",
        "display as: the account and every displayAsPeers entry with subscriber counts, a check on the joined peer, a click reconnects as that peer: groupcall.joinAs; a loading row while the list is nil",
        "the messages switch (canManageComments) toggles updateMessagesEnabled: groupcall.setComments",
        "recording (managers of a peer call, not scheduled): name input, include video switch, portrait/landscape tiles (landscape first), start asks to confirm and records with the typed name (nil when empty) and the orientation only with video: groupcall.confirm + groupcall.record",
        "a running recording shows the live timer; stop asks to confirm, stops and shows VoiceChat.Toast.Stop",
        "speaking permissions: all members / only admins set updateDefaultParticipantsAreMuted: groupcall.setMuted",
        "input and output device selectors open a menu with Default plus every device and store the pick: ui.menu + calls.setDevice; the input level meter runs only while a microphone row shows",
        "push to talk: the switch checks the permission when turning on and toggles none/pushToTalk; always/pushToTalk checks; the shortcut recorder starts and stops (KeyboardGlobalHandler); a missing permission shows the Input Monitoring link: groupcall.setMode/checkPermission/recordShortcut/stopShortcut/openPermissions",
        "noise suppression switch: groupcall.setNoise",
        "creators of a peer call: reset link (toast VoiceChat.Settings.ResetLink.Success) and end call (confirm, then endGroupCall(terminate: true) with progress): groupcall.resetLink, groupcall.end",
        "RTMP streams: server URL and stream key with copy (toast Context.Alert.Copied), the key hidden by default with an eye toggle, revoke with a Yes/No confirm that re-reads the credentials: groupcall.copy, groupcall.revokeKey",
        "Return closes the modal: ui.done; Escape closes it (legacy escapeKeyAction returned .rejected, so the modal closed)",
        "legacy's share invite link row never showed: the controller always passed inviteLinks: nil",
    ]

    private final class Calls {
        var pushCall: ((Value) -> Void)?
        var pushDevices: ((Value) -> Void)?
        var pushCaptions: ((Value) -> Void)?
        var actions: [(String, [Value])] = []
        var confirms: [(event: String, cancel: Value)] = []
        var menus: [(event: String, items: Value)] = []
        var toasts: [String] = []
        var done = 0
        var callCancellations = 0
        var nowRunning: [Bool] = []
        var meterDevices: [String] = []
        var focusedFields: [String] = []

        func names(_ prefix: String) -> [[Value]] {
            actions.filter { $0.0 == prefix }.map { $0.1 }
        }
    }

    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("GroupCallScreenUI/Sources/GroupCallScreenUI/Loom/calls.groupsettings.loom"), encoding: .utf8)
    }

    private func peer(_ id: String, _ title: String, kind: String = "", subscribers: Int? = nil) -> Value {
        .record(["id": .string(id), "title": .string(title), "compactTitle": .string(title), "avatar": .string("peer:" + id), "kind": .string(kind), "subscribers": subscribers.map { .int($0) } ?? .null, "trust": .string("")])
    }

    private func callRecord(_ changes: [String: Value] = [:]) -> Value {
        var r: [String: Value] = [
            "ready": .bool(true),
            "title": .string("Weekly Sync"),
            "canManage": .bool(true),
            "isStream": .bool(false),
            "scheduled": .bool(false),
            "hasPeer": .bool(true),
            "creator": .bool(true),
            "recordable": .bool(true),
            "recordKind": .string("audio"),
            "recordingStart": .null,
            "mutedByDefault": .bool(false),
            "canComments": .bool(true),
            "comments": .bool(false),
            "joinAs": .string("10"),
            "account": peer("10", "Alice"),
            "peers": .list([peer("20", "News", kind: "channel", subscribers: 420)]),
            "mode": .string("none"),
            "shortcut": .null,
            "noise": .bool(true),
            "permission": .null,
            "credentials": .null,
        ]
        for (k, v) in changes { r[k] = v }
        return .record(r)
    }

    private func make(_ calls: Calls) throws -> LoomRuntime {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("groupcall.state") { _, _, update in
            calls.pushCall = update
            return { calls.callCancellations += 1 }
        }
        libraries.implementSource("groupcall.captions") { _, _, update in
            calls.pushCaptions = update
            return {}
        }
        libraries.implementSource("calls.devices") { _, _, update in
            calls.pushDevices = update
            return {}
        }
        libraries.implementSource("calls.inputLevel") { args, _, update in
            calls.meterDevices.append(args.first?.asString ?? "")
            update(.int(18))
            return {}
        }
        libraries.implementSource("time.now") { args, _, update in
            calls.nowRunning.append(args.count > 1 ? args[1].isTruthy : true)
            update(.double(1_700_000_065))
            return {}
        }
        libraries.implement("calls.countdown") { args in .string("T\(Int(args[0].asDouble ?? 0))") }
        libraries.implement("groupcall.credential") { args in .string(args[0].text == "server-url" ? "rtmps://example" : "KEY12345\(Int(args[1].asDouble ?? 0))") }
        for name in ["setTitle", "joinAs", "setComments", "record", "setMuted", "setMode", "recordShortcut", "stopShortcut", "checkPermission", "openPermissions", "setNoise", "setCaptions", "resetLink", "revokeKey", "copy", "end"] {
            libraries.implementAction("groupcall." + name) { args, _ in calls.actions.append((name, args)) }
        }
        libraries.implementAction("calls.setDevice") { args, _ in calls.actions.append(("setDevice", args)) }
        libraries.implementAction("groupcall.confirm") { args, _ in calls.confirms.append((args[0].text, args.count > 4 ? args[4] : .null)) }
        libraries.implementAction("ui.menu") { args, _ in calls.menus.append((args[0].text, args[1])) }
        libraries.implementAction("ui.toast") { args, _ in calls.toasts.append(args[0].text) }
        libraries.implementAction("ui.pass") { _, _ in }
        libraries.implementAction("ui.focus") { args, _ in calls.focusedFields.append(args[0].text) }
        libraries.implementAction("ui.done") { _, _ in calls.done += 1 }

        let src = try source()
        XCTAssertThrowsError(try LoomCompiler.compile(src, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user))
        let doc = try Document(data: LoomCompiler.compile(src, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["closeButton"], .bool(true))
        XCTAssertEqual(doc.meta["returnKey"], .string("primary"))
        XCTAssertEqual(doc.meta["width"], .int(460))
        XCTAssertEqual(doc.meta["horizontalInset"], .int(40))
        XCTAssertEqual(doc.meta["headerContentInset"], .int(56))
        XCTAssertEqual(doc.meta["autoFocus"], .bool(false))
        XCTAssertEqual(doc.meta["analytics"], .string("group_call.settings"))
        XCTAssertEqual(doc.meta["ready"], .string("call"))

        let runtime = LoomRuntime(document: doc, environment: DefaultEnvironment(strings: [:]), initialState: [:], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        runtime.handle("appear")
        _ = runtime.flush()
        return runtime
    }

    private func push(_ calls: Calls, _ runtime: LoomRuntime, _ changes: [String: Value] = [:]) throws {
        try XCTUnwrap(calls.pushCall)(callRecord(changes))
        _ = runtime.flush()
    }

    private func pushDevices(_ calls: Calls, _ runtime: LoomRuntime, input: String = "", output: String = "") throws {
        let mic: Value = .record(["id": .string("mic1"), "title": .string("Built-in Mic"), "available": .bool(true)])
        let speaker: Value = .record(["id": .string("spk1"), "title": .string("Speakers"), "available": .bool(true)])
        try XCTUnwrap(calls.pushDevices)(.record(["ready": .bool(true), "camera": .list([]), "input": .list([mic]), "output": .list([speaker]), "defaultCamera": .string(""), "defaultInput": .string("mic1"), "selected": .record(["camera": .string(""), "input": .string(input), "output": .string(output)])]))
        _ = runtime.flush()
    }

    private func element(_ root: Element, id: String) -> Element? {
        if root.style.id == id { return root }
        return root.children.lazy.compactMap { self.element($0, id: id) }.first
    }

    private func tappable(_ root: Element) -> [Element] {
        var out: [Element] = []
        func visit(_ e: Element) { if e.style.onTap != nil { out.append(e) } else { e.children.forEach(visit) } }
        visit(root)
        return out
    }

    private func texts(_ root: Element) -> [String] {
        var out: [String] = []
        func visit(_ e: Element) { if e.kind == .text { out.append(e.style.text) }; e.children.forEach(visit) }
        visit(root)
        return out
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let target = try XCTUnwrap(element(runtime.root, id: id), id)
        runtime.perform(action: try XCTUnwrap(target.style.onTap, id), on: target)
        _ = runtime.flush()
    }

    func testManagedVoiceChatRowsAndActions() throws {
        let calls = Calls()
        let runtime = try make(calls)
        XCTAssertTrue(texts(runtime.root).isEmpty)
        try push(calls, runtime)
        try pushDevices(calls, runtime)

        XCTAssertEqual(runtime.value(of: "title"), .string("Weekly Sync"))
        XCTAssertEqual(calls.meterDevices.last, "mic1")
        for id in ["title", "self", "peer.20", "comments", "recordName", "recordVideo", "videoOrientation", "recording", "allMembers", "onlyAdmins", "input", "output", "ptt", "noise", "resetLink", "end"] {
            XCTAssertNotNil(element(runtime.root, id: id), id)
        }
        XCTAssertNil(element(runtime.root, id: "shortcut"))
        XCTAssertNil(element(runtime.root, id: "server-url"))
        XCTAssertTrue(texts(runtime.root).contains("Built-in Mic") == false)

        XCTAssertTrue(runtime.handle("input", ["title", .string("Retro")]))
        XCTAssertEqual(calls.names("setTitle").last, [.string("Retro"), .bool(false)])

        try tap(runtime, "peer.20")
        XCTAssertEqual(calls.names("joinAs").last, [.string("20")])
        try tap(runtime, "comments")
        XCTAssertEqual(calls.names("setComments").last, [.bool(true)])
        try tap(runtime, "onlyAdmins")
        XCTAssertEqual(calls.names("setMuted").last, [.bool(true)])
        try tap(runtime, "noise")
        XCTAssertEqual(calls.names("setNoise").last, [.bool(false)])

        try tap(runtime, "recordVideo")
        XCTAssertEqual(runtime.value(of: "recordVideo"), .bool(false))
        XCTAssertNil(element(runtime.root, id: "videoOrientation"))
        try tap(runtime, "recording")
        XCTAssertEqual(calls.confirms.last?.event, "startRecording")
        XCTAssertTrue(runtime.handle("startRecording"))
        XCTAssertEqual(calls.names("record").last, [.bool(true), .null, .null])
        try tap(runtime, "recordVideo")
        XCTAssertEqual(runtime.value(of: "portrait"), .bool(false))
        let tiles = tappable(try XCTUnwrap(element(runtime.root, id: "videoOrientation")))
        XCTAssertEqual(tiles.count, 2)
        runtime.perform(action: try XCTUnwrap(tiles[0].style.onTap), on: tiles[0])
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "portrait"), .bool(true))
        runtime.set("recordName", .string("Standup"))
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("startRecording"))
        XCTAssertEqual(calls.names("record").last, [.bool(true), .string("Standup"), .bool(true)])

        try tap(runtime, "input")
        XCTAssertEqual(calls.menus.last?.event, "inputPicked")
        XCTAssertTrue(runtime.handle("inputPicked", [.string("mic1")]))
        XCTAssertEqual(calls.names("setDevice").last, [.string("input"), .string("mic1")])
        try pushDevices(calls, runtime, input: "gone")
        XCTAssertEqual(calls.meterDevices.last, "")
        try tap(runtime, "output")
        XCTAssertEqual(calls.menus.last?.event, "outputPicked")
        XCTAssertTrue(runtime.handle("outputPicked", [.string("")]))
        XCTAssertEqual(calls.names("setDevice").last, [.string("output"), .string("")])
        try tap(runtime, "allMembers")
        XCTAssertEqual(calls.names("setMuted").last, [.bool(false)])
        try tap(runtime, "ptt")
        XCTAssertEqual(calls.names("checkPermission").count, 1)
        XCTAssertEqual(calls.names("setMode").last, [.string("pushToTalk")])

        try tap(runtime, "resetLink")
        XCTAssertEqual(calls.names("resetLink").count, 1)
        XCTAssertEqual(calls.toasts.last, "VoiceChat.Settings.ResetLink.Success")
        try tap(runtime, "end")
        XCTAssertEqual(calls.confirms.last?.event, "endCall")
        XCTAssertTrue(runtime.handle("endCall"))
        XCTAssertEqual(calls.names("end").count, 1)

        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.done, 1)
        XCTAssertTrue(runtime.handle("willDisappear"))
        _ = runtime.flush()
        XCTAssertEqual(calls.names("setTitle").last, [.string("Retro"), .bool(true)])
        XCTAssertEqual(calls.meterDevices.last, "")
    }

    func testRecordingTimerAndPushToTalk() throws {
        let calls = Calls()
        let runtime = try make(calls)
        try push(calls, runtime, ["recordingStart": .int(1_700_000_000), "mode": .string("pushToTalk"), "shortcut": .string("⌥ F"), "permission": .bool(false)])
        try pushDevices(calls, runtime)

        XCTAssertNil(element(runtime.root, id: "recordName"))
        XCTAssertTrue(texts(try XCTUnwrap(element(runtime.root, id: "recording"))).contains("T65"))
        XCTAssertEqual(calls.nowRunning.last, true)
        try tap(runtime, "recording")
        XCTAssertEqual(calls.confirms.last?.event, "stopRecording")
        XCTAssertTrue(runtime.handle("stopRecording"))
        XCTAssertEqual(calls.names("record").last, [.bool(false), .string(""), .null])
        XCTAssertEqual(calls.toasts.last, "VoiceChat.Toast.Stop")

        XCTAssertTrue(texts(try XCTUnwrap(element(runtime.root, id: "shortcut"))).contains("⌥ F"))
        try tap(runtime, "shortcutButton")
        XCTAssertEqual(runtime.value(of: "editingShortcut"), .bool(true))
        XCTAssertEqual(calls.names("recordShortcut").last, [.string("shortcutRecorded")])
        XCTAssertTrue(runtime.handle("shortcutRecorded"))
        XCTAssertEqual(runtime.value(of: "editingShortcut"), .bool(false))
        try tap(runtime, "shortcutButton")
        try tap(runtime, "shortcutButton")
        XCTAssertEqual(calls.names("stopShortcut").count, 1)

        try tap(runtime, "modePushToTalk")
        XCTAssertEqual(calls.names("setMode").last, [.string("pushToTalk")])
        try tap(runtime, "modeAlways")
        XCTAssertEqual(calls.names("setMode").last, [.string("always")])
        try tap(runtime, "ptt")
        XCTAssertEqual(calls.names("setMode").last, [.string("none")])
        XCTAssertTrue(runtime.handle("link", [.string("access")]))
        XCTAssertEqual(calls.names("openPermissions").count, 1)
        try tap(runtime, "shortcutButton")
        XCTAssertEqual(runtime.value(of: "editingShortcut"), .bool(true))
        try push(calls, runtime)
        XCTAssertEqual(runtime.value(of: "editingShortcut"), .bool(false))
        XCTAssertEqual(calls.names("stopShortcut").count, 2)
        XCTAssertEqual(calls.nowRunning.last, false)
    }

    func testStreamWithCredentials() throws {
        let calls = Calls()
        let runtime = try make(calls)
        try push(calls, runtime, ["isStream": .bool(true), "credentials": .record(["keyLength": .int(9), "revision": .int(1)]), "peers": .list([])])
        try pushDevices(calls, runtime)
        XCTAssertEqual(calls.meterDevices.last, "")

        for id in ["input", "ptt", "noise", "allMembers", "self", "resetLink"] {
            XCTAssertNil(element(runtime.root, id: id), id)
        }
        let key = try XCTUnwrap(element(runtime.root, id: "stream-key"))
        XCTAssertTrue(texts(key).contains("****"))
        XCTAssertEqual(key.style.accessibilityAction, "VoiceOver.Common.Show")
        runtime.perform(action: try XCTUnwrap(key.style.onMenu), on: key)
        XCTAssertEqual(calls.menus.last?.event, "copyCredential")
        XCTAssertEqual(calls.menus.last?.items, .list([.record(["id": .string("stream-key"), "title": .string("Text.Copy"), "icon": .string("menu_copy")])]))
        XCTAssertTrue(runtime.handle("copyCredential", [.string("stream-key")]))
        XCTAssertEqual(calls.names("copy").last, [.string("stream-key")])
        XCTAssertEqual(runtime.value(of: "hideKey"), .bool(true))
        try tap(runtime, "key-visibility")
        XCTAssertTrue(texts(try XCTUnwrap(element(runtime.root, id: "stream-key"))).contains("KEY123451"))
        try tap(runtime, "server-url-copy")
        XCTAssertEqual(calls.names("copy").last, [.string("server-url")])
        XCTAssertEqual(calls.toasts.last, "Context.Alert.Copied")
        try tap(runtime, "revokeKey")
        XCTAssertEqual(calls.confirms.last?.event, "revokeKey")
        XCTAssertEqual(calls.confirms.last?.cancel, .string("Alert.NO"))
        XCTAssertTrue(runtime.handle("revokeKey"))
        XCTAssertEqual(calls.names("revokeKey").count, 1)
        try push(calls, runtime, ["isStream": .bool(true), "credentials": .record(["keyLength": .int(9), "revision": .int(2)]), "peers": .list([])])
        XCTAssertTrue(texts(try XCTUnwrap(element(runtime.root, id: "stream-key"))).contains("KEY123452"))
        XCTAssertNotNil(element(runtime.root, id: "output"))
        XCTAssertNotNil(element(runtime.root, id: "end"))
    }

    func testLoadingJoinAsWithoutManagement() throws {
        let calls = Calls()
        let runtime = try make(calls)
        try push(calls, runtime, ["canManage": .bool(false), "recordable": .bool(false), "canComments": .bool(false), "peers": .null, "creator": .bool(false)])
        XCTAssertNotNil(element(runtime.root, id: "loading"))
        XCTAssertNil(element(runtime.root, id: "title"))
        XCTAssertNil(element(runtime.root, id: "end"))
        XCTAssertNil(element(runtime.root, id: "allMembers"))
    }

    func testInitialFocusSkipsAFilledTitleAndWaitsForCallState() throws {
        let calls = Calls()
        let runtime = try make(calls)
        XCTAssertTrue(runtime.handle("presented"))
        XCTAssertTrue(calls.focusedFields.isEmpty)
        try push(calls, runtime)
        XCTAssertEqual(calls.focusedFields, ["recordName"])
        XCTAssertTrue(runtime.handle("presented"))
        XCTAssertEqual(calls.focusedFields, ["recordName"])

        let unnamedCalls = Calls()
        let unnamed = try make(unnamedCalls)
        try push(unnamedCalls, unnamed, ["title": .null])
        XCTAssertTrue(unnamed.handle("presented"))
        XCTAssertEqual(unnamedCalls.focusedFields, ["title"])
    }

    func testReturnClosesFromTheWindowOrEitherInputField() throws {
        let calls = Calls()
        let runtime = try make(calls)
        try push(calls, runtime)

        XCTAssertTrue(runtime.handle("key", [.string("escape")]))
        XCTAssertEqual(calls.done, 0)
        XCTAssertTrue(runtime.handle("key", [.string("return")]))
        XCTAssertEqual(calls.done, 1)

        for id in ["title", "recordName"] {
            let field = try XCTUnwrap(element(runtime.root, id: id))
            XCTAssertEqual(field.kind, .textField)
            runtime.perform(action: try XCTUnwrap(field.style.onTap), on: field, arguments: [.string("Entered text")])
        }
        XCTAssertEqual(calls.done, 3)
    }

    func testLiveCaptionsShowsOnlyWhenAvailableAndTogglesItsSession() throws {
        let calls = Calls()
        let runtime = try make(calls)
        try push(calls, runtime)
        XCTAssertNil(element(runtime.root, id: "captions"))

        let captions = try XCTUnwrap(calls.pushCaptions)
        captions(.bool(false))
        _ = runtime.flush()
        try tap(runtime, "captions")
        XCTAssertEqual(calls.names("setCaptions").last, [.bool(true)])

        captions(.bool(true))
        _ = runtime.flush()
        try tap(runtime, "captions")
        XCTAssertEqual(calls.names("setCaptions").last, [.bool(false)])

        captions(.null)
        _ = runtime.flush()
        XCTAssertNil(element(runtime.root, id: "captions"))
    }
}
