import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

// Legacy behaviour (S-044):
// - title Channel.NewChannel, Done button Navigation.Next, analytics screen create.channel
// - name field (140 counter), channel photo, description field (255) and, when a username is required, a t.me/ username field (30)
// - when a username is required, channelAddressNameAssignmentAvailability; on addressNameLimitReached the admined public channels visible in hidden-chats are listed newest first with a red TooManyError header
// - removing a listed channel asks ChannelVisibility.Confirm.Revoke, then updateAddressName(name: nil); failure keeps the list, success shows the username field
// - typing a username of 5+ UTF-16 units runs validateAddressNameInteractive; shorter text clears the status and shows the info footer; the status text links "fragment" to fragment.com/username/<name>
// - photo: tap picks a file, crops it circular and shows it; with a photo the menu offers update or remove
// - Done: empty name shakes the name; a needed free slot shows CreateChannel.Username.Error; a username that is not checked available shakes the username
// - Done otherwise: createChannel(title, about) behind a progress, then updateAddressName(username) when given (errors ignored), then the photo upload (failure shows UnknownError)
// - create errors: tooMuchJoined opens the inactive channels screen, serverProvided shows its text, anything else UnknownError; cancelling the progress allows retry
// - success calls onComplete(peerId) once (the caller opens the chat and visibility screen, or the bot request chat)

final class CreateChannelFlowTests: XCTestCase {
    private final class Screen {
        let runtime: LoomRuntime
        var actions: [[Value]] = []
        var validation: [String: (Value) -> Void] = [:]
        var replies: [String: (LoomCall, String)] = [:]

        init(requiresUsername: Bool, channels: [Value] = []) throws {
            let libraries = LoomTelegramLibraries.registry()
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let url = root.appendingPathComponent("ComposeUI/Sources/ComposeUI/Loom/channel.create.loom")
            let prelude = try LoomCompiler.PreparedPrelude(LoomPrelude.telegram)
            let binary = try XCTUnwrap(LoomScreenBuild.compile(file: url, prelude: prelude, libraries: libraries).binary)
            let document = try Document(data: binary)
            runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)

            libraries.implementSource("createChannel.options") { _, _, update in
                update(.record(["ready": true, "requiresUsername": .bool(requiresUsername), "prefix": "t.me/", "channels": .list(channels)]))
                return {}
            }
            libraries.implementSource("createChannel.validateUsername") { [weak self] args, _, update in
                let name = args[0].text
                if name.utf16.count >= 5 {
                    self?.validation[name] = update
                } else {
                    update(.null)
                }
                return { [weak self] in self?.validation[name] = nil }
            }
            for name in ["createChannel.create", "createChannel.pickPhoto", "createChannel.revoke", "ui.confirm", "ui.menu"] {
                libraries.implementAction(name) { [weak self] args, call in
                    self?.actions.append([.string(name)] + args)
                    self?.replies[name] = (call, args[0].text)
                }
            }
            for name in ["createChannel.removePhoto", "createChannel.inactiveChannels", "navigate.link", "ui.done", "ui.alert", "ui.shake"] {
                libraries.implementAction(name) { [weak self] args, _ in
                    self?.actions.append([.string(name)] + args)
                }
            }
            runtime.libraries = libraries
            runtime.activateSources()
            _ = runtime.flush()
        }

        func element(_ id: String) -> Element? {
            find(runtime.root) { $0.style.id == id }
        }

        private func find(_ element: Element, matching: (Element) -> Bool) -> Element? {
            if matching(element) { return element }
            for child in element.children {
                if let found = find(child, matching: matching) { return found }
            }
            return nil
        }

        func edit(_ id: String, _ value: String) throws {
            runtime.writeBinding(try XCTUnwrap(element(id)), .string(value))
            _ = runtime.flush()
        }

        func tap(_ id: String, remove: Bool = false) throws {
            let element = try XCTUnwrap(element(id), id)
            let control = remove ? try XCTUnwrap(find(element) { $0.kind == .button && $0.style.onTap != nil }) : element
            runtime.perform(action: try XCTUnwrap(control.style.onTap), on: control)
            _ = runtime.flush()
        }

        func event(_ name: String, _ args: [Value] = []) {
            XCTAssertTrue(runtime.handle(name, args))
            _ = runtime.flush()
        }

        func reply(_ function: String, _ values: [Value] = []) throws {
            let (call, event) = try XCTUnwrap(replies.removeValue(forKey: function), function)
            call.send(event, values)
            var delivered = false
            DispatchQueue.main.async { delivered = true }
            let deadline = Date().addingTimeInterval(5)
            while !delivered && Date() < deadline {
                RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
            }
            XCTAssertTrue(delivered, function)
            _ = runtime.flush()
        }

        func validate(_ username: String, available: Bool) throws {
            let update = try XCTUnwrap(validation[username])
            update(.record(["username": .string(username), "status": .string(available ? "available" : "taken")]))
            _ = runtime.flush()
        }
    }

    func testPrivateChannelRequiresNameAndCreatesOnce() throws {
        let screen = try Screen(requiresUsername: false)
        XCTAssertEqual(screen.runtime.document.title, "Channel.NewChannel")
        XCTAssertEqual(screen.runtime.document.meta["done"], .string("Navigation.Next"))
        XCTAssertEqual(screen.runtime.document.meta["analytics"], .string("create.channel"))
        XCTAssertNil(screen.element("username"))
        screen.event("done")
        XCTAssertEqual(screen.actions, [["ui.shake", "name"]])

        try screen.edit("name", "Lab")
        try screen.edit("about", "Updates")
        screen.event("done")
        screen.event("done")
        XCTAssertEqual(Array(screen.actions.dropFirst()), [["createChannel.create", "created", "Lab", "Updates", "", ""]])
        XCTAssertEqual(screen.runtime.value(of: "creating"), true)

        try screen.reply("createChannel.create", ["123", "", false])
        XCTAssertEqual(screen.actions.last, ["ui.done", "123"])
        XCTAssertEqual(screen.runtime.value(of: "creating"), false)
    }

    func testPublicChannelWaitsForMatchingAvailableUsername() throws {
        let screen = try Screen(requiresUsername: true)
        try screen.edit("name", "Lab")
        XCTAssertEqual(screen.element("username")?.style.limit, 30)
        try screen.edit("username", "four")
        XCTAssertTrue(screen.validation.isEmpty)
        screen.event("done")
        XCTAssertEqual(screen.actions.last, ["ui.shake", "username"])

        try screen.edit("username", "old_address")
        try screen.validate("old_address", available: true)
        try screen.edit("username", "new_address")
        XCTAssertNil(screen.validation["old_address"])
        screen.event("done")
        XCTAssertEqual(screen.actions.last, ["ui.shake", "username"])

        try screen.validate("new_address", available: false)
        XCTAssertEqual(screen.runtime.value(of: "validation"), .record(["username": "new_address", "status": "taken"]))
        screen.event("link", ["fragment"])
        XCTAssertEqual(screen.actions.last, ["navigate.link", "https://fragment.com/username/new_address"])
        screen.event("done")
        XCTAssertEqual(screen.actions.last, ["ui.shake", "username"])

        try screen.validate("new_address", available: true)
        screen.event("done")
        XCTAssertEqual(screen.actions.last, ["createChannel.create", "created", "Lab", "", "new_address", ""])
    }

    func testRevokeRequiresConfirmationAndRestoresUsernameField() throws {
        let channels: [Value] = [.record(["id": "456", "avatar": "peer:456", "title": "Updates", "status": "t.me/updates"])]
        let screen = try Screen(requiresUsername: true, channels: channels)
        try screen.edit("name", "Lab")
        XCTAssertNil(screen.element("username"))
        screen.event("done")
        XCTAssertEqual(screen.actions.last, ["ui.alert", "CreateChannel.Username.Error"])

        try screen.tap("456", remove: true)
        XCTAssertEqual(screen.actions.last, ["ui.confirm", "revokeConfirmed", .null, "ChannelVisibility.Confirm.Revoke"])
        screen.replies.removeValue(forKey: "ui.confirm")
        XCTAssertEqual(screen.runtime.value(of: "revoking"), "")
        XCTAssertNil(screen.replies["createChannel.revoke"])

        try screen.tap("456", remove: true)
        XCTAssertEqual(screen.actions.last, ["ui.confirm", "revokeConfirmed", .null, "ChannelVisibility.Confirm.Revoke"])
        try screen.reply("ui.confirm")
        XCTAssertEqual(screen.actions.last, ["createChannel.revoke", "revokeFinished", "456"])
        XCTAssertEqual(screen.runtime.value(of: "revoking"), "456")
        try screen.reply("createChannel.revoke", [false])
        XCTAssertEqual(screen.runtime.value(of: "revoking"), "")
        XCTAssertNotNil(screen.element("456"))

        try screen.tap("456", remove: true)
        try screen.reply("ui.confirm")
        try screen.reply("createChannel.revoke", [true])
        XCTAssertNil(screen.element("456"))
        XCTAssertNotNil(screen.element("username"))
        XCTAssertEqual(screen.runtime.value(of: "revoked"), true)
    }

    func testPhotoCanBePickedUpdatedAndRemoved() throws {
        let screen = try Screen(requiresUsername: false)
        try screen.tap("photo")
        XCTAssertEqual(screen.actions.last, ["createChannel.pickPhoto", "pickedPhoto"])
        try screen.reply("createChannel.pickPhoto", ["media:first"])
        XCTAssertEqual(screen.runtime.value(of: "photo"), "media:first")

        try screen.tap("photo")
        XCTAssertEqual(screen.actions.last?.first, "ui.menu")
        try screen.reply("ui.menu", ["update"])
        XCTAssertEqual(screen.actions.last, ["createChannel.pickPhoto", "pickedPhoto"])
        try screen.reply("createChannel.pickPhoto", ["media:second"])

        try screen.tap("photo")
        try screen.reply("ui.menu", ["remove"])
        XCTAssertEqual(screen.actions.last, ["createChannel.removePhoto"])
        XCTAssertEqual(screen.runtime.value(of: "photo"), "")

        try screen.tap("photo")
        try screen.reply("createChannel.pickPhoto", ["media:third"])
        try screen.edit("name", "Lab")
        screen.event("done")
        XCTAssertEqual(screen.actions.last, ["createChannel.create", "created", "Lab", "", "", "media:third"])
    }

    func testErrorsCancellationAndLimitAllowRetry() throws {
        let screen = try Screen(requiresUsername: false)
        try screen.edit("name", "Lab")
        screen.event("done")
        try screen.reply("createChannel.create", [.null, .null, false])
        XCTAssertEqual(screen.actions.last, ["ui.alert", "UnknownError"])

        screen.event("done")
        try screen.reply("createChannel.create", [.null, "Try again later", false])
        XCTAssertEqual(screen.actions.last, ["ui.alert", "Try again later"])
        XCTAssertEqual(screen.runtime.value(of: "creating"), false)

        screen.event("done")
        try screen.reply("createChannel.create", [.null, "", true])
        XCTAssertEqual(screen.actions.last, ["createChannel.inactiveChannels"])

        screen.event("done")
        let callCount = screen.actions.count
        try screen.reply("createChannel.create", [.null, "", false])
        XCTAssertEqual(screen.actions.count, callCount)
        XCTAssertEqual(screen.runtime.value(of: "creating"), false)
        XCTAssertEqual(screen.runtime.value(of: "name"), "Lab")
    }
}
