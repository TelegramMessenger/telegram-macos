import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

// Legacy behaviour (S-324):
// Lines refer to f0ed58d8a6^:packages/PreviewSenderUI/Sources/PreviewSenderUI/PreviewSenderController.swift.
// [loom] = asserted below; [swift] = native PreviewSenderSession code, reviewed, not reachable from this test; [GAP] = not carried over.
// - Header title: Files_other(count) in file mode, Archive title in archive mode, Media_other(count) otherwise (515-522) [loom]
// - App-file (GIF/sticker) preview hides the actions button and has no options menu (2050-2056) [loom]
// - Options menu: Send as Media only when the files allow media, Send as File always, Archive only for 2+ files (306-336) [loom]
// - Options menu: Grouped/Ungrouped only when collage is possible and 2+ files; picking saves FastSettings.isNeedCollage (337-356) [loom; FastSettings swift]
// - Options menu: single video in media mode offers Upload/Change cover, Remove cover only when a cover exists (362-400) [loom]
// - Options menu: spoiler toggle only when spoiler is allowed (media, not secret chat, not paid) with Enable/Disable title (403-409, 2301-2302) [loom]
// - Options menu: caption above/below media only in media mode with a peer (411-417) [loom]
// - Options menu: Make paid / Remove paid only for channels with paidMediaAllowed (419-425) [loom]
// - Options menu: Send large photos toggle in media mode with an Enabled/Disabled toast (427-435) [loom]
// - Mode/collage/spoiler/sort changes record analytics steps, drop collage when impossible and scroll to top (2369-2392) [swift]
// - Initial mode: media when asMedia and all files are media; slow mode turns 2+ ungrouped files into an archive (2345-2368) [swift]
// - Make paid opens the Stars price modal; a price disables spoiler; Remove paid clears it (3039-3109) [swift]
// - Send button / Return / Enter in caption send; Cmd+Enter is recorded as cmdEnter; Return outside the caption follows the Send-with setting, readiness and marked text (267-269, 1595-1604, 3276-3281) [loom: previewSender.returnKey; check swift]
// - Send is blocked while media or sender options are still preparing: shake + blocked(preparation) (1656-1660, 2396-2401) [loom]
// - Caption over the limit: Premium users get an info alert, others a choice with Get Premium opening the caption limit sheet (1662-1702) [loom]
// - Slow mode locked: blocked(slowMode) + shake caption; slow mode with a comment on 11+/uncaptionable media: tooltip + select all + shake (2407-2416) [loom]
// - App-file sends skip the slow mode checks (2058-2075) [loom]
// - Scheduled chat: every send goes through the date picker first (1699-1713) [loom]
// - Pinned/custom link/preview chats do not send (1717-1722) [loom]
// - Send menu (right click / long press): Send without sound (not in Saved Messages), Schedule / Set reminder, Send when online (not self, when allowed), Send as spoiler; none in secret chats or non-history modes (1795-1873) [loom]
// - Send menu is unavailable while slow mode is locked or the chat is not in normal input state (1812-1817) [loom via canUseSendMenu; computed in swift]
// - Message effects strip on the send menu for 1-on-1 chats; effect badge opens the menu with Remove effect (1877-1960, 671-780) [loom: routes to openSendMenu]
// - Paid-message chats show a Stars price send button that sends on click (526-547) [loom]
// - Permission errors: toast with the restriction text; boost-required groups ask to boost and open boostToUnrestrict; Boost and Get Premium do nothing once the preview moved on (PreviewSenderChildAction, 2421-2488, 1662-1702) [loom; stale guard swift]
// - Send source changed (chat switched): shake and no send (1637-1641) [loom: prepareSend replies sourceInvalid]
// - Archive not ready / failed: row shake + blocked(preparation) (2425-2440) [swift]
// - Uncaptionable ungrouped media sends the caption as a separate message, gated by banSendText (2449-2459) [swift]
// - Paid-message confirmation with Stars price, Always-pay checkbox and Stars top-up when balance is short (2556-2589) [swift]
// - Send: sendMessage + sendMedias in chunks of 10 for albums, spoiler/effect/sort/paid content, flight animation, close without reopening the draft (2489-2550) [swift]
// - Sent state: further sends are ignored; the modal closes without morphing back to the attach button (1637, 1633) [loom: previewSender.closeSent]
// - Pending edit render: send is queued (button at half alpha) and replayed through the whole send flow when the render applies; a cancelled render shakes the send button (1642-1648, 1381-1400) [loom: prepareSend replies resend, the screen re-runs prepareSend and every check]
// - AI caption rewrite runs before the caption limit check and the send replays through it, skipping the rewrite once (1649-1653, 3505-3546) [loom: prepareSend replies resend after the rewrite; the limit and mode checks run on the rewritten caption]
// - A queued send keeps its trigger (Return/Cmd+Return/menu) and is dropped once the chat cannot send; late replays after that do nothing (1641-1648, 1717-1722) [loom]
// - Render cancel button appears 2 s into a render and cancels it (552-590) [loom]
// - Close with an edited caption asks to discard; Discard closes, Cancel records cancelConfirmation (1606-1623) [loom: routes to previewSender.confirmDiscard; openConfirmation/cancelConfirmation recorded in swift, reviewed]
// - Close with an unchanged caption closes at once and cancels the media journey (1606-1634) [loom]
// - Removing the last attachment closes the preview and puts the caption back into the chat input (2318-2324) [loom]
// - Unsent close restores the chat draft and message effect and removes temporary archives (3116-3148) [swift]
// - Gallery "edit and send" opens the image editor once the preview is ready (GalleryUIHooksInstall runDrawer) [loom: openEditor]
// - Reordering rows (2+ rows) moves attachments and records reorderMedia (2123-2131, 2314-2321) [loom]
// - Delete / edit / paint per attachment, Cmd+E opens the editor for a single editable media (2106-2122, 2597-2746, 2773-2783) [swift]
// - Video editor, video cover picker/crop and cover removal (2896-3022) [swift]
// - Drag & drop and paste of files add attachments; duplicates beep and record *Unchanged steps (1578-1593, 2748-2770, 3426-3479) [swift]
// - Caption: emoji/custom emoji/sticker picker, mentions and emoji suggestions, emoji swap panel, format shortcuts (B/I/U/X/P/K/quote/link), Tab focuses caption (1975-2045, 2786-2860, 3321-3410) [loom: emoji button; rest swift]
// - Journey analytics: previewShown on appear, journey attached by ChatController, send source validation bound by chat/story (1331-1371) [swift]
//
// Legacy behaviour (S-239), origin/loom 82bafdcccb:packages/PreviewSenderUI/Sources/PreviewSenderUI/PreviewSenderUIHooks.swift:
// - Installed hooks: the emoji button opens the hooks' emoji picker on hover enter and on click; hover exit does nothing [loom: testEmojiPickerOpensOnHoverEnterAndTap]
// - Hooks not installed (assertionFailure path): the placeholder gave an empty emoji controller and no-op updateEmojies/showMessageEffectsWindow; now there is no picker, so the emoji button is hidden while caption, send and render cancel keep working [loom: testUnavailableEmojiPickerKeepsCaptionAndSendControls; the nil picker, skipped updateEmojies and skipped effects window are swift]

final class PreviewSenderFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("PreviewSenderUI/Sources/PreviewSenderUI/Loom/media.preview_sender.loom"), encoding: .utf8)
    }

    private func elements(_ runtime: LoomRuntime, _ match: (Element) -> Bool) -> [Element] {
        _ = runtime.flush()
        var out: [Element] = []
        func visit(_ e: Element) { if match(e) { out.append(e) }; e.children.forEach(visit) }
        visit(runtime.root)
        return out
    }

    private func byId(_ runtime: LoomRuntime, _ id: String) -> Element? {
        elements(runtime, { $0.style.id == id }).first
    }

    private func drainMain(_ runtime: LoomRuntime) {
        for _ in 0 ..< 4 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            _ = runtime.flush()
        }
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let el = try XCTUnwrap(byId(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(el.style.onTap, id), on: el)
        _ = runtime.flush()
    }

    private func openMenu(_ runtime: LoomRuntime, _ id: String) throws {
        let el = try XCTUnwrap(byId(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(el.style.onMenu, id), on: el)
        _ = runtime.flush()
    }

    private func longPress(_ runtime: LoomRuntime, _ id: String) throws {
        let el = try XCTUnwrap(byId(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(el.style.onLongPress, id), on: el)
        _ = runtime.flush()
    }

    private final class Calls {
        var actions: [String] = []
        var lastMenuEvent = ""
        var lastMenuItems: [Value] = []
        var lastConfirmEvent = ""
        var lastChooseEvent = ""
        var sendReplies: [(String, String)] = []
        var prepareReplies: [String] = []
        var prepareCall: LoomCall?
        var returnVia: String? = "enter"
        var updateState: ((Value) -> Void)?
        var attachment: Value = .null
        var attachmentQueries: [String] = []
    }

    private func makeSession(overrides: [String: Value] = [:]) -> Value {
        var base: [String: Value] = [
            "ready": .bool(true),
            "isAppFile": .bool(false),
            "mode": .string("media"),
            "isCollage": .bool(false),
            "isSpoiler": .bool(false),
            "sort": .string("down"),
            "payAmount": .null,
            "canMedia": .bool(true),
            "canCollage": .bool(false),
            "canSpoiler": .bool(true),
            "totalCount": .int(1),
            "mediaCount": .int(1),
            "canHaveCaption": .bool(true),
            "hasPeer": .bool(true),
            "isSecretChat": .bool(false),
            "isChannel": .bool(false),
            "canMakePaid": .bool(false),
            "isSingleVideo": .bool(false),
            "hasVideoCover": .bool(false),
            "sendLargePhotos": .bool(false),
            "isPreparing": .bool(false),
            "isRenderingEdit": .bool(false),
            "canCancelRender": .bool(false),
            "pendingRenderSend": .bool(false),
            "captionLength": .int(0),
            "captionDirty": .bool(false),
            "captionPlaceholder": .string("PreviewSender.CaptionPlaceholder"),
            "composerHeight": .double(40),
            "hasEmojiPicker": .bool(true),
            "isPremium": .bool(false),
            "captionLimit": .int(1024),
            "paidMessageStars": .int(0),
            "paidMessageStarsText": .string(""),
            "effectId": .string(""),
            "sendMode": .string("normal"),
            "slowModeLocked": .bool(false),
            "slowModeActive": .bool(false),
            "totalBoostNeed": .int(0),
            "canSendSilent": .bool(true),
            "isSelfChat": .bool(false),
            "canScheduleWhenOnline": .bool(true),
            "canUseSendMenu": .bool(true),
            "canScheduleInMenu": .bool(true),
            "hasMessageEffectsPanel": .bool(false),
            "rows": .list([
                .record(["id": .string("single_1"), "key": .string("single_1"), "height": .double(200), "isArchive": .bool(false)])
            ]),
            "empty": .bool(false),
        ]
        for (k, v) in overrides { base[k] = v }
        return .record(base)
    }

    private func stubs(_ calls: Calls, initial: Value) -> LoomLibraries {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("previewSender.state") { _, _, update in
            calls.updateState = update
            update(initial)
            return {}
        }
        libraries.implementAction("previewSender.setMode") { args, _ in
            calls.actions.append("setMode:\(args[0].asString ?? "")")
        }
        libraries.implementAction("previewSender.setCollage") { args, _ in
            calls.actions.append("setCollage:\(args[0].isTruthy)")
        }
        libraries.implementAction("previewSender.toggleSpoiler") { _, _ in
            calls.actions.append("toggleSpoiler")
        }
        libraries.implementAction("previewSender.toggleSort") { _, _ in
            calls.actions.append("toggleSort")
        }
        libraries.implement("previewSender.attachmentAt") { args in
            calls.attachmentQueries.append("\(args[0].asString ?? ""):\(args[1].asDouble ?? -1):\(args[2].asDouble ?? -1)")
            return calls.attachment
        }
        libraries.implementAction("previewSender.toggleAttachmentSpoiler") { args, _ in
            calls.actions.append("toggleAttachmentSpoiler:\(args[0].asString ?? "")")
        }
        libraries.implementAction("previewSender.togglePaid") { _, _ in
            calls.actions.append("togglePaid")
        }
        libraries.implementAction("previewSender.toggleLargePhotos") { _, _ in
            calls.actions.append("toggleLargePhotos")
        }
        libraries.implementAction("previewSender.editVideoCover") { _, _ in
            calls.actions.append("editVideoCover")
        }
        libraries.implementAction("previewSender.removeVideoCover") { _, _ in
            calls.actions.append("removeVideoCover")
        }
        libraries.implementAction("previewSender.openPrimaryEditor") { _, _ in
            calls.actions.append("openPrimaryEditor")
        }
        libraries.implementAction("previewSender.reorder") { args, _ in
            calls.actions.append("reorder:\(args[0].asInt ?? -1)->\(args[1].asInt ?? -1)")
        }
        libraries.implementAction("previewSender.showEmoji") { args, _ in
            calls.actions.append("showEmoji:\(args[0].asString ?? "")")
        }
        libraries.implementAction("previewSender.cancelRender") { _, _ in
            calls.actions.append("cancelRender")
        }
        libraries.implementAction("previewSender.openSendMenu") { args, _ in
            calls.actions.append("openSendMenu:\(args[0].asString ?? ""):\(args[1].asString ?? ""):\(args[2].isTruthy)")
        }
        libraries.implementAction("previewSender.prepareSend") { args, call in
            calls.actions.append("prepareSend")
            calls.prepareCall = call
            let status = calls.prepareReplies.isEmpty ? "ready" : calls.prepareReplies.removeFirst()
            if status != "" {
                call.send(args[0].asString ?? "", [.string(status), .string("")])
            }
        }
        libraries.implementAction("previewSender.returnKey") { args, call in
            calls.actions.append("returnKey")
            if let via = calls.returnVia {
                call.send(args[0].asString ?? "", [.string(via)])
            }
        }
        libraries.implementAction("previewSender.closeSent") { _, _ in
            calls.actions.append("closeSent")
        }
        libraries.implementAction("previewSender.confirmDiscard") { args, _ in
            calls.lastConfirmEvent = args[0].asString ?? ""
            calls.actions.append("confirmDiscard:\(calls.lastConfirmEvent)")
        }
        libraries.implementAction("previewSender.send") { args, call in
            let event = args[0].asString ?? ""
            let silent = args[1].isTruthy
            let schedule = args[2].asString ?? ""
            let spoiler = args[3] == .null ? "nil" : "\(args[3].isTruthy)"
            let via = args[4].asString ?? ""
            calls.actions.append("send:\(silent):\(schedule):\(spoiler):\(via)")
            if !calls.sendReplies.isEmpty {
                let (status, detail) = calls.sendReplies.removeFirst()
                call.send(event, [.string(status), .string(detail)])
            }
        }
        libraries.implementAction("previewSender.shakeCaption") { args, _ in
            calls.actions.append("shakeCaption:\(args[0].isTruthy)")
        }
        libraries.implementAction("previewSender.slowModeTooltip") { args, _ in
            calls.actions.append("slowModeTooltip:\(args[0].asString ?? ""):\(args[1].asString ?? "")")
        }
        libraries.implementAction("previewSender.openCaptionLimitPremium") { args, _ in
            calls.actions.append("openCaptionLimitPremium:\(args[0].asInt ?? 0)")
        }
        libraries.implementAction("previewSender.boostToUnrestrict") { _, _ in
            calls.actions.append("boostToUnrestrict")
        }
        libraries.implementAction("previewSender.trackStep") { args, _ in
            calls.actions.append("trackStep:\(args[0].asString ?? "")")
        }
        libraries.implementAction("previewSender.prepareClose") { _, _ in
            calls.actions.append("prepareClose")
        }
        libraries.implementAction("ui.menu") { args, _ in
            calls.lastMenuEvent = args[0].asString ?? ""
            calls.lastMenuItems = args[1].asList ?? []
            calls.actions.append("ui.menu:\(calls.lastMenuEvent)")
        }
        libraries.implementAction("ui.toast") { args, _ in
            calls.actions.append("ui.toast:\(args[0].asString ?? "")")
        }
        libraries.implementAction("ui.shake") { args, _ in
            calls.actions.append("ui.shake:\(args[0].asString ?? "")")
        }
        libraries.implementAction("ui.info") { args, _ in
            calls.actions.append("ui.info:\(args[0].asString ?? "")")
        }
        libraries.implementAction("ui.choose") { args, _ in
            calls.lastChooseEvent = args[0].asString ?? ""
            calls.actions.append("ui.choose:\(calls.lastChooseEvent)")
        }
        libraries.implementAction("ui.confirm") { args, _ in
            calls.lastConfirmEvent = args[0].asString ?? ""
            calls.actions.append("ui.confirm:\(calls.lastConfirmEvent)")
        }
        libraries.implementAction("ui.done") { _, _ in
            calls.actions.append("ui.done")
        }
        return libraries
    }

    private func boot(_ calls: Calls, session: Value? = nil, initialState: [String: Value] = [:]) throws -> LoomRuntime {
        let libraries = stubs(calls, initial: session ?? makeSession())
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["header"], .bool(false))
        XCTAssertEqual(doc.meta["width"], .int(320))
        XCTAssertEqual(doc.meta["analytics"], .string("chat.media_composer"))
        let runtime = LoomRuntime(document: doc, initialState: initialState, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    func testHeaderTitlesAndAppFileHidesActionsButton() throws {
        let calls = Calls()
        let runtime = try boot(calls, session: makeSession(overrides: ["mode": .string("media"), "totalCount": .int(2)]))
        XCTAssertEqual(byId(runtime, "headerTitle")?.style.text, "PeerMedia.Title.Search.Media_other")
        XCTAssertNotNil(byId(runtime, "actionsButton"))

        calls.updateState?(makeSession(overrides: ["mode": .string("file"), "totalCount": .int(3)]))
        _ = runtime.flush()
        XCTAssertEqual(byId(runtime, "headerTitle")?.style.text, "PeerMedia.Title.Search.Files_other")

        calls.updateState?(makeSession(overrides: ["mode": .string("archive"), "totalCount": .int(3)]))
        _ = runtime.flush()
        XCTAssertEqual(byId(runtime, "headerTitle")?.style.text, "PreviewSender.Title.Archive")

        calls.updateState?(makeSession(overrides: ["isAppFile": .bool(true), "mode": .string("file"), "totalCount": .int(1)]))
        _ = runtime.flush()
        XCTAssertNil(byId(runtime, "actionsButton"))
    }

    func testOptionsMenuItemsAndActions() throws {
        let calls = Calls()
        let runtime = try boot(calls, session: makeSession(overrides: [
            "mode": .string("media"),
            "totalCount": .int(2),
            "canMedia": .bool(true),
            "canCollage": .bool(true),
            "canSpoiler": .bool(true),
            "hasPeer": .bool(true),
            "canMakePaid": .bool(true),
            "sendLargePhotos": .bool(false),
        ]))

        try tap(runtime, "actionsButton")
        XCTAssertEqual(calls.lastMenuEvent, "optionPicked")
        let ids = calls.lastMenuItems.compactMap { item -> String? in
            guard case let .record(r) = item else { return nil }
            return r["id"]?.asString
        }
        XCTAssertEqual(ids, ["media", "file", "archive", "grouped", "ungrouped", "spoiler", "sort", "paid", "largePhotos"])

        runtime.handle("optionPicked", [.string("file")])
        runtime.handle("optionPicked", [.string("archive")])
        runtime.handle("optionPicked", [.string("grouped")])
        runtime.handle("optionPicked", [.string("ungrouped")])
        runtime.handle("optionPicked", [.string("spoiler")])
        runtime.handle("optionPicked", [.string("sort")])
        runtime.handle("optionPicked", [.string("paid")])
        runtime.handle("optionPicked", [.string("largePhotos")])
        _ = runtime.flush()

        XCTAssertTrue(calls.actions.contains("setMode:file"))
        XCTAssertTrue(calls.actions.contains("setMode:archive"))
        XCTAssertTrue(calls.actions.contains("setCollage:true"))
        XCTAssertTrue(calls.actions.contains("setCollage:false"))
        XCTAssertTrue(calls.actions.contains("toggleSpoiler"))
        XCTAssertTrue(calls.actions.contains("toggleSort"))
        XCTAssertTrue(calls.actions.contains("togglePaid"))
        XCTAssertTrue(calls.actions.contains("toggleLargePhotos"))
        XCTAssertTrue(calls.actions.contains("ui.toast:GeneralSettings.SendLargePhotos.Tooltip.Enabled"))
    }

    func testSingleVideoCoverOptions() throws {
        let calls = Calls()
        let runtime = try boot(calls, session: makeSession(overrides: [
            "mode": .string("media"),
            "totalCount": .int(1),
            "isSingleVideo": .bool(true),
            "hasVideoCover": .bool(true),
        ]))

        try tap(runtime, "actionsButton")
        let ids = calls.lastMenuItems.compactMap { item -> String? in
            guard case let .record(r) = item else { return nil }
            return r["id"]?.asString
        }
        XCTAssertTrue(ids.contains("videoCover"))
        XCTAssertTrue(ids.contains("removeVideoCover"))

        runtime.handle("optionPicked", [.string("videoCover")])
        runtime.handle("optionPicked", [.string("removeVideoCover")])
        _ = runtime.flush()

        XCTAssertTrue(calls.actions.contains("editVideoCover"))
        XCTAssertTrue(calls.actions.contains("removeVideoCover"))
    }

    func testSendFlowsAndBlockingChecks() throws {
        let calls = Calls()
        let runtime = try boot(calls, session: makeSession(overrides: ["isPreparing": .bool(true)]))
        runtime.handle("returnPressed", [])
        drainMain(runtime)
        XCTAssertEqual(calls.actions, ["returnKey", "prepareSend", "trackStep:blocked:preparation", "ui.shake:sendButton"])

        calls.actions.removeAll()
        calls.updateState?(makeSession(overrides: ["captionLength": .int(1200), "captionLimit": .int(1024), "isPremium": .bool(false)]))
        _ = runtime.flush()
        try tap(runtime, "sendButton")
        drainMain(runtime)
        XCTAssertEqual(calls.actions, ["prepareSend", "trackStep:blocked:captionLimit", "ui.choose:captionLimitChoice"])
        runtime.handle("captionLimitChoice", [.int(1)])
        _ = runtime.flush()
        XCTAssertTrue(calls.actions.contains("openCaptionLimitPremium:1200"))

        calls.actions.removeAll()
        calls.updateState?(makeSession(overrides: ["captionLength": .int(2500), "captionLimit": .int(2048), "isPremium": .bool(true)]))
        _ = runtime.flush()
        try tap(runtime, "sendButton")
        drainMain(runtime)
        XCTAssertEqual(calls.actions, ["prepareSend", "trackStep:blocked:captionLimit", "ui.info:Chat.Input.Error.MessageTooLong_other"])

        calls.actions.removeAll()
        calls.updateState?(makeSession(overrides: ["slowModeLocked": .bool(true)]))
        _ = runtime.flush()
        try tap(runtime, "sendButton")
        drainMain(runtime)
        XCTAssertEqual(calls.actions, ["prepareSend", "trackStep:blocked:slowMode", "shakeCaption:false"])

        calls.actions.removeAll()
        calls.updateState?(makeSession(overrides: ["canHaveCaption": .bool(false), "slowModeActive": .bool(true), "captionLength": .int(5)]))
        _ = runtime.flush()
        try tap(runtime, "sendButton")
        drainMain(runtime)
        XCTAssertEqual(calls.actions, ["prepareSend", "trackStep:blocked:slowMode", "slowModeTooltip:sendButton:SlowMode.Multiple.Error", "shakeCaption:true"])

        calls.actions.removeAll()
        calls.updateState?(makeSession(overrides: ["sendMode": .string("scheduled")]))
        _ = runtime.flush()
        calls.sendReplies = [("permissionError", "Restricted"), ("boostNeeded", "3"), ("sourceInvalid", ""), ("sent", "")]
        try tap(runtime, "sendButton")
        drainMain(runtime)
        XCTAssertEqual(calls.actions, ["prepareSend", "send:false:pick:nil:sendControl", "ui.toast:Restricted"])

        calls.actions.removeAll()
        try tap(runtime, "sendButton")
        drainMain(runtime)
        XCTAssertEqual(calls.actions, ["prepareSend", "send:false:pick:nil:sendControl", "ui.confirm:boostConfirmed"])
        runtime.handle("boostConfirmed", [])
        _ = runtime.flush()
        XCTAssertTrue(calls.actions.contains("boostToUnrestrict"))

        calls.actions.removeAll()
        try tap(runtime, "sendButton")
        drainMain(runtime)
        XCTAssertEqual(calls.actions, ["prepareSend", "send:false:pick:nil:sendControl", "ui.shake:sendButton"])

        calls.actions.removeAll()
        try tap(runtime, "sendButton")
        drainMain(runtime)
        XCTAssertEqual(calls.actions, ["prepareSend", "send:false:pick:nil:sendControl", "closeSent"])
        XCTAssertEqual(runtime.value(of: "sent"), .bool(true))
    }

    func testQueuedRenderAndCaptionRewriteReplayEveryCheck() throws {
        let calls = Calls()
        let runtime = try boot(calls, session: makeSession(overrides: ["isRenderingEdit": .bool(true)]))
        calls.prepareReplies = [""]
        try tap(runtime, "sendButton")
        drainMain(runtime)
        XCTAssertEqual(calls.actions, ["prepareSend"])

        calls.actions.removeAll()
        calls.updateState?(makeSession(overrides: ["captionLength": .int(1100), "captionLimit": .int(1024), "isPremium": .bool(false)]))
        _ = runtime.flush()
        calls.prepareCall?.send("sendResult", [.string("resend"), .string("")])
        drainMain(runtime)
        XCTAssertEqual(calls.actions, ["prepareSend", "trackStep:blocked:captionLimit", "ui.choose:captionLimitChoice"])

        calls.actions.removeAll()
        calls.updateState?(makeSession(overrides: ["sendMode": .string("scheduled")]))
        _ = runtime.flush()
        calls.prepareReplies = [""]
        runtime.handle("sendMenuPicked", [.string("silent")])
        drainMain(runtime)
        XCTAssertEqual(calls.actions, ["prepareSend"])
        calls.prepareCall?.send("sendResult", [.string("resend"), .string("")])
        drainMain(runtime)
        XCTAssertEqual(calls.actions, ["prepareSend", "prepareSend", "send:true:pick:nil:sendMenu"])

        calls.actions.removeAll()
        calls.updateState?(makeSession(overrides: ["sendMode": .string("disabled")]))
        _ = runtime.flush()
        calls.prepareReplies = ["resend"]
        try tap(runtime, "sendButton")
        drainMain(runtime)
        XCTAssertEqual(calls.actions, ["prepareSend", "prepareSend"])

        calls.actions.removeAll()
        calls.updateState?(makeSession())
        _ = runtime.flush()
        calls.prepareReplies = ["sourceInvalid"]
        try tap(runtime, "sendButton")
        drainMain(runtime)
        XCTAssertEqual(calls.actions, ["prepareSend", "ui.shake:sendButton"])

        calls.actions.removeAll()
        calls.sendReplies = [("sent", "")]
        try tap(runtime, "sendButton")
        drainMain(runtime)
        XCTAssertEqual(calls.actions, ["prepareSend", "send:false::nil:sendControl", "closeSent"])
        calls.actions.removeAll()
        calls.prepareCall?.send("sendResult", [.string("resend"), .string("")])
        drainMain(runtime)
        XCTAssertEqual(calls.actions, [])
    }

    func testReturnKeyFollowsSendSetting() throws {
        let calls = Calls()
        let runtime = try boot(calls)
        calls.returnVia = nil
        runtime.handle("returnPressed", [])
        drainMain(runtime)
        XCTAssertEqual(calls.actions, ["returnKey"])

        calls.actions.removeAll()
        calls.returnVia = "cmdEnter"
        runtime.handle("returnPressed", [])
        drainMain(runtime)
        XCTAssertEqual(calls.actions, ["returnKey", "prepareSend", "send:false::nil:cmdEnter"])
    }

    func testSendMenusAndEffectsPanelAndRenderCancel() throws {
        let calls = Calls()
        let runtime = try boot(calls, session: makeSession(overrides: [
            "canUseSendMenu": .bool(true),
            "hasMessageEffectsPanel": .bool(false),
            "canSendSilent": .bool(true),
            "canScheduleInMenu": .bool(true),
            "canScheduleWhenOnline": .bool(true),
            "isSelfChat": .bool(false),
        ]))

        try openMenu(runtime, "sendButton")
        XCTAssertEqual(calls.lastMenuEvent, "sendMenuPicked")
        let ids = calls.lastMenuItems.compactMap { item -> String? in
            guard case let .record(r) = item else { return nil }
            return r["id"]?.asString
        }
        XCTAssertEqual(ids, ["silent", "schedule", "online", "spoiler"])

        runtime.handle("sendMenuPicked", [.string("silent")])
        drainMain(runtime)
        runtime.handle("sendMenuPicked", [.string("online")])
        drainMain(runtime)
        runtime.handle("sendMenuPicked", [.string("spoiler")])
        drainMain(runtime)
        XCTAssertTrue(calls.actions.contains("send:true::nil:sendMenu"))
        XCTAssertTrue(calls.actions.contains("send:false:online:nil:sendMenu"))
        XCTAssertTrue(calls.actions.contains("send:false::true:sendMenu"))

        calls.actions.removeAll()
        calls.updateState?(makeSession(overrides: [
            "canUseSendMenu": .bool(true),
            "hasMessageEffectsPanel": .bool(true),
            "effectId": .string("999"),
            "canCancelRender": .bool(true),
            "paidMessageStars": .int(50),
            "paidMessageStarsText": .string("50"),
        ]))
        _ = runtime.flush()

        try longPress(runtime, "sendButton")
        XCTAssertTrue(calls.actions.contains("openSendMenu:sendMenuPicked:sendButton:false"))

        try tap(runtime, "effectBadge")
        XCTAssertTrue(calls.actions.contains("openSendMenu:sendMenuPicked:effectBadge:true"))

        try tap(runtime, "renderCancelButton")
        XCTAssertTrue(calls.actions.contains("cancelRender"))
    }

    func testCloseDiscardEmptyAutoCloseAndOpenEditor() throws {
        let calls = Calls()
        let runtime = try boot(calls, session: makeSession(overrides: ["ready": .bool(false), "captionDirty": .bool(false)]), initialState: ["openEditor": .bool(true)])
        XCTAssertFalse(calls.actions.contains("openPrimaryEditor"))

        calls.updateState?(makeSession(overrides: ["ready": .bool(true), "captionDirty": .bool(true)]))
        _ = runtime.flush()
        XCTAssertTrue(calls.actions.contains("openPrimaryEditor"))

        calls.actions.removeAll()
        try tap(runtime, "closeButton")
        XCTAssertEqual(calls.actions, ["confirmDiscard:discardConfirmed"])

        calls.actions.removeAll()
        runtime.handle("discardConfirmed", [])
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["prepareClose", "ui.done"])

        let calls2 = Calls()
        let runtime2 = try boot(calls2, session: makeSession(overrides: ["empty": .bool(false)]))
        calls2.updateState?(makeSession(overrides: ["empty": .bool(true), "rows": .list([])]))
        _ = runtime2.flush()
        XCTAssertEqual(calls2.actions, ["prepareClose", "ui.done"])
    }

    func testMultiRowVerticalReorder() throws {
        let calls = Calls()
        let rows: Value = .list([
            .record(["id": .string("single_a"), "key": .string("single_a"), "height": .double(100), "isArchive": .bool(false)]),
            .record(["id": .string("single_b"), "key": .string("single_b"), "height": .double(100), "isArchive": .bool(false)]),
        ])
        let runtime = try boot(calls, session: makeSession(overrides: ["totalCount": .int(2), "mediaCount": .int(2), "rows": rows]))
        let loops = elements(runtime, { $0.style.onMove != nil })
        XCTAssertEqual(loops.count, 1)
        let loop = try XCTUnwrap(loops.first)
        runtime.performMove(loop, from: 0, to: 1)
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["reorder:0->1"])
    }

    private func rightClickRow(_ runtime: LoomRuntime, _ id: String, x: Double, y: Double) throws {
        let el = try XCTUnwrap(byId(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(el.style.onMenu, id), on: el, arguments: [.double(x), .double(y), .double(x), .double(y)])
        _ = runtime.flush()
    }

    func testRightClickHidesOneAttachmentWithSpoiler() throws {
        let calls = Calls()
        let runtime = try boot(calls)
        calls.attachment = .record(["id": .string("/tmp/a.jpg"), "canSpoiler": .bool(true), "spoiler": .bool(false)])
        try rightClickRow(runtime, "row.single_1", x: 30, y: 40)
        XCTAssertEqual(calls.attachmentQueries, ["single_1:30.0:40.0"])
        XCTAssertEqual(calls.lastMenuEvent, "attachmentPicked")
        XCTAssertEqual(menuIds(calls), ["/tmp/a.jpg"])
        XCTAssertEqual(menuTitle(calls, "/tmp/a.jpg"), "PreviewSender.SpoilerTooltip.Enable")
        XCTAssertTrue(runtime.handle("attachmentPicked", [.string("/tmp/a.jpg")]))
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["ui.menu:attachmentPicked", "toggleAttachmentSpoiler:/tmp/a.jpg"])

        calls.actions = []
        calls.attachment = .record(["id": .string("/tmp/a.jpg"), "canSpoiler": .bool(true), "spoiler": .bool(true)])
        try rightClickRow(runtime, "row.single_1", x: 30, y: 40)
        XCTAssertEqual(menuTitle(calls, "/tmp/a.jpg"), "PreviewSender.SpoilerTooltip.Disable")

        for attachment: Value in [.null, .record(["id": .string("/tmp/a.pdf"), "canSpoiler": .bool(false), "spoiler": .bool(false)])] {
            calls.actions = []
            calls.attachment = attachment
            try rightClickRow(runtime, "row.single_1", x: 30, y: 40)
            XCTAssertEqual(calls.actions, [])
        }

        calls.attachment = .record(["id": .string("/tmp/a.jpg"), "canSpoiler": .bool(true), "spoiler": .bool(false)])
        for overrides: [String: Value] in [["canSpoiler": .bool(false), "mode": .string("file")], ["isPreparing": .bool(true)]] {
            calls.actions = []
            calls.attachmentQueries = []
            calls.updateState?(makeSession(overrides: overrides))
            _ = runtime.flush()
            try rightClickRow(runtime, "row.single_1", x: 30, y: 40)
            XCTAssertEqual(calls.actions, [])
            XCTAssertEqual(calls.attachmentQueries, [])
        }
    }

    func testRightClickOnAlbumTileAndSinglePhoto() throws {
        let calls = Calls()
        let rows: Value = .list([
            .record(["id": .string("group_0"), "key": .string("group_0"), "height": .double(200), "isArchive": .bool(false)]),
            .record(["id": .string("group_1"), "key": .string("group_1"), "height": .double(200), "isArchive": .bool(false)]),
        ])
        let runtime = try boot(calls, session: makeSession(overrides: ["isCollage": .bool(true), "totalCount": .int(11), "mediaCount": .int(11), "rows": rows]))
        calls.attachment = .record(["id": .string("/tmp/b.mov"), "canSpoiler": .bool(true), "spoiler": .bool(false)])
        try rightClickRow(runtime, "row.group_1", x: 120, y: 15)
        XCTAssertEqual(calls.attachmentQueries, ["group_1:120.0:15.0"])
        XCTAssertEqual(menuIds(calls), ["/tmp/b.mov"])

        calls.attachmentQueries = []
        calls.updateState?(makeSession(overrides: ["singlePhoto": .bool(true)]))
        _ = runtime.flush()
        try rightClickRow(runtime, "row.single_1", x: 5, y: 6)
        XCTAssertEqual(calls.attachmentQueries, ["single_1:5.0:6.0"])
    }

    func testSendWithSpoilerNeedsHideableMedia() throws {
        let calls = Calls()
        let runtime = try boot(calls)
        try openMenu(runtime, "sendButton")
        XCTAssertTrue(menuIds(calls).contains("spoiler"))
        for overrides: [String: Value] in [["mode": .string("file"), "canSpoiler": .bool(false)], ["payAmount": .int(100), "canSpoiler": .bool(false)]] {
            calls.updateState?(makeSession(overrides: overrides))
            _ = runtime.flush()
            try openMenu(runtime, "sendButton")
            XCTAssertFalse(menuIds(calls).contains("spoiler"))
            XCTAssertTrue(menuIds(calls).contains("schedule"))
        }
    }

    func testGroupedAlbumRowsDoNotReorderAsAttachments() throws {
        let calls = Calls()
        let rows: Value = .list([
            .record(["id": .string("group_0"), "key": .string("group_0"), "height": .double(200), "isArchive": .bool(false)]),
            .record(["id": .string("group_1"), "key": .string("group_1"), "height": .double(200), "isArchive": .bool(false)]),
        ])
        let runtime = try boot(calls, session: makeSession(overrides: ["isCollage": .bool(true), "totalCount": .int(11), "mediaCount": .int(11), "rows": rows]))
        XCTAssertTrue(elements(runtime, { $0.style.onMove != nil }).isEmpty)
        XCTAssertNotNil(byId(runtime, "row.group_0"))
        XCTAssertNotNil(byId(runtime, "row.group_1"))
        calls.updateState?(makeSession(overrides: ["mode": .string("file"), "isCollage": .bool(true), "totalCount": .int(2), "mediaCount": .int(2), "rows": rows]))
        _ = runtime.flush()
        XCTAssertEqual(elements(runtime, { $0.style.onMove != nil }).count, 1)
    }

    private func menuIds(_ calls: Calls) -> [String] {
        calls.lastMenuItems.compactMap { item -> String? in
            guard case let .record(r) = item else { return nil }
            return r["id"]?.asString
        }
    }

    private func menuTitle(_ calls: Calls, _ id: String) -> String? {
        for item in calls.lastMenuItems {
            if case let .record(r) = item, r["id"]?.asString == id {
                return r["title"]?.asString
            }
        }
        return nil
    }

    func testOptionsMenuConditionsAndTitles() throws {
        let calls = Calls()
        let runtime = try boot(calls, session: makeSession(overrides: [
            "mode": .string("file"),
            "totalCount": .int(1),
            "canMedia": .bool(false),
            "canCollage": .bool(true),
            "canSpoiler": .bool(false),
            "canMakePaid": .bool(true),
        ]))
        try tap(runtime, "actionsButton")
        XCTAssertEqual(menuIds(calls), ["file"])

        calls.updateState?(makeSession(overrides: [
            "mode": .string("media"),
            "totalCount": .int(1),
            "canMedia": .bool(true),
            "canSpoiler": .bool(true),
            "isSpoiler": .bool(true),
            "sort": .string("up"),
            "hasPeer": .bool(true),
            "canMakePaid": .bool(true),
            "payAmount": .int(100),
            "sendLargePhotos": .bool(true),
            "isSingleVideo": .bool(true),
            "hasVideoCover": .bool(false),
        ]))
        _ = runtime.flush()
        try tap(runtime, "actionsButton")
        XCTAssertEqual(menuIds(calls), ["media", "file", "videoCover", "spoiler", "sort", "paid", "largePhotos"])
        XCTAssertEqual(menuTitle(calls, "videoCover"), "PreviewSender.UploadVideoCover")
        XCTAssertEqual(menuTitle(calls, "spoiler"), "PreviewSender.SpoilerTooltip.Disable")
        XCTAssertEqual(menuTitle(calls, "sort"), "PreviewSender.MoveTextDown")
        XCTAssertEqual(menuTitle(calls, "paid"), "PreviewSender.RemovePaid")

        runtime.handle("optionPicked", [.string("media")])
        runtime.handle("optionPicked", [.string("largePhotos")])
        _ = runtime.flush()
        XCTAssertTrue(calls.actions.contains("setMode:media"))
        XCTAssertTrue(calls.actions.contains("toggleLargePhotos"))
        XCTAssertTrue(calls.actions.contains("ui.toast:GeneralSettings.SendLargePhotos.Tooltip.Disabled"))

        calls.updateState?(makeSession(overrides: [
            "mode": .string("media"),
            "totalCount": .int(2),
            "canCollage": .bool(false),
            "canSpoiler": .bool(false),
            "hasPeer": .bool(false),
            "canMakePaid": .bool(true),
        ]))
        _ = runtime.flush()
        try tap(runtime, "actionsButton")
        XCTAssertEqual(menuIds(calls), ["media", "file", "archive", "largePhotos"])

        calls.actions.removeAll()
        calls.updateState?(makeSession(overrides: ["isAppFile": .bool(true)]))
        _ = runtime.flush()
        runtime.handle("openOptions", [])
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, [])
    }

    func testSendMenuConditions() throws {
        let calls = Calls()
        let runtime = try boot(calls, session: makeSession(overrides: [
            "canUseSendMenu": .bool(true),
            "canSendSilent": .bool(false),
            "isSelfChat": .bool(true),
            "canScheduleInMenu": .bool(true),
            "canScheduleWhenOnline": .bool(true),
        ]))
        try openMenu(runtime, "sendButton")
        XCTAssertEqual(menuIds(calls), ["schedule", "spoiler"])
        XCTAssertEqual(menuTitle(calls, "schedule"), "Chat.Send.SetReminder")

        calls.updateState?(makeSession(overrides: [
            "canUseSendMenu": .bool(true),
            "canSendSilent": .bool(true),
            "isSelfChat": .bool(false),
            "canScheduleInMenu": .bool(false),
        ]))
        _ = runtime.flush()
        try openMenu(runtime, "sendButton")
        XCTAssertEqual(menuIds(calls), ["silent"])

        calls.updateState?(makeSession(overrides: [
            "canUseSendMenu": .bool(true),
            "canScheduleInMenu": .bool(true),
            "canScheduleWhenOnline": .bool(false),
        ]))
        _ = runtime.flush()
        try openMenu(runtime, "sendButton")
        XCTAssertEqual(menuIds(calls), ["silent", "schedule", "spoiler"])
        XCTAssertEqual(menuTitle(calls, "schedule"), "Chat.Send.ScheduledMessage")

        calls.actions.removeAll()
        runtime.handle("sendMenuPicked", [.string("schedule")])
        drainMain(runtime)
        XCTAssertEqual(calls.actions, ["prepareSend", "send:false:pick:nil:sendMenu"])

        calls.actions.removeAll()
        calls.updateState?(makeSession(overrides: ["canUseSendMenu": .bool(false)]))
        _ = runtime.flush()
        try openMenu(runtime, "sendButton")
        try longPress(runtime, "sendButton")
        XCTAssertEqual(calls.actions, [])
    }

    func testSendRoutesAndGuards() throws {
        let calls = Calls()
        let runtime = try boot(calls)

        runtime.handle("enterPressed", [.string("cmdEnter")])
        drainMain(runtime)
        runtime.handle("enterPressed", [.string("enter")])
        drainMain(runtime)
        runtime.handle("returnPressed", [])
        drainMain(runtime)
        XCTAssertEqual(calls.actions, ["prepareSend", "send:false::nil:cmdEnter", "prepareSend", "send:false::nil:enter", "returnKey", "prepareSend", "send:false::nil:enter"])

        calls.actions.removeAll()
        calls.updateState?(makeSession(overrides: ["sendMode": .string("disabled")]))
        _ = runtime.flush()
        try tap(runtime, "sendButton")
        drainMain(runtime)
        XCTAssertEqual(calls.actions, ["prepareSend"])

        calls.actions.removeAll()
        calls.updateState?(makeSession(overrides: ["captionLength": .int(1024), "captionLimit": .int(1024)]))
        _ = runtime.flush()
        try tap(runtime, "sendButton")
        drainMain(runtime)
        XCTAssertEqual(calls.actions, ["prepareSend", "send:false::nil:sendControl"])

        calls.actions.removeAll()
        calls.updateState?(makeSession(overrides: ["captionLength": .int(1100), "captionLimit": .int(1024), "isPremium": .bool(false)]))
        _ = runtime.flush()
        try tap(runtime, "sendButton")
        drainMain(runtime)
        runtime.handle("captionLimitChoice", [.int(0)])
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["prepareSend", "trackStep:blocked:captionLimit", "ui.choose:captionLimitChoice"])

        calls.actions.removeAll()
        calls.updateState?(makeSession(overrides: ["isAppFile": .bool(true), "slowModeLocked": .bool(true), "slowModeActive": .bool(true), "captionLength": .int(3), "canHaveCaption": .bool(false)]))
        _ = runtime.flush()
        try tap(runtime, "sendButton")
        drainMain(runtime)
        XCTAssertEqual(calls.actions, ["prepareSend", "send:false::nil:sendControl"])

        calls.actions.removeAll()
        calls.updateState?(makeSession(overrides: ["slowModeActive": .bool(true), "mediaCount": .int(11), "canHaveCaption": .bool(true), "captionLength": .int(1)]))
        _ = runtime.flush()
        try tap(runtime, "sendButton")
        drainMain(runtime)
        XCTAssertEqual(calls.actions, ["prepareSend", "trackStep:blocked:slowMode", "slowModeTooltip:sendButton:SlowMode.Multiple.Error", "shakeCaption:true"])

        calls.actions.removeAll()
        calls.updateState?(makeSession(overrides: ["paidMessageStars": .int(20), "paidMessageStarsText": .string("20")]))
        _ = runtime.flush()
        calls.sendReplies = [("blocked", "")]
        try tap(runtime, "sendButton")
        drainMain(runtime)
        XCTAssertEqual(calls.actions, ["prepareSend", "send:false::nil:sendControl"])
        XCTAssertEqual(runtime.value(of: "sent"), .bool(false))
    }

    func testSentStateIgnoresFurtherSendsClosesAndEmpty() throws {
        let calls = Calls()
        let runtime = try boot(calls)
        calls.sendReplies = [("sent", "")]
        try tap(runtime, "sendButton")
        drainMain(runtime)
        XCTAssertEqual(calls.actions, ["prepareSend", "send:false::nil:sendControl", "closeSent"])

        calls.actions.removeAll()
        try tap(runtime, "sendButton")
        runtime.handle("returnPressed", [])
        drainMain(runtime)
        calls.updateState?(makeSession(overrides: ["empty": .bool(true), "rows": .list([])]))
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, [])

        try tap(runtime, "closeButton")
        XCTAssertEqual(calls.actions, ["ui.done"])
    }

    func testCleanCloseEmojiRenderCancelAndSingleRow() throws {
        let calls = Calls()
        let runtime = try boot(calls, session: makeSession(overrides: ["singlePhoto": .bool(true)]))
        XCTAssertTrue(elements(runtime, { $0.style.onMove != nil }).isEmpty)
        let scroll = try XCTUnwrap(byId(runtime, "mediaScroll"))
        let photo = try XCTUnwrap(byId(runtime, "row.single_1"))
        XCTAssertEqual(photo.style.image, "previewSender.photo:single_1")

        calls.updateState?(makeSession(overrides: ["singlePhoto": .bool(true), "composerHeight": .double(80)]))
        _ = runtime.flush()
        XCTAssertTrue(byId(runtime, "mediaScroll") === scroll)
        XCTAssertTrue(byId(runtime, "row.single_1") === photo)
        XCTAssertNil(byId(runtime, "renderCancelButton"))

        try tap(runtime, "emojiButton")
        XCTAssertEqual(calls.actions, ["showEmoji:emojiButton"])

        calls.actions.removeAll()
        calls.updateState?(makeSession(overrides: ["canCancelRender": .bool(true)]))
        _ = runtime.flush()
        XCTAssertNil(byId(runtime, "emojiButton"))
        XCTAssertNotNil(byId(runtime, "renderCancelButton"))

        calls.updateState?(makeSession(overrides: ["captionDirty": .bool(false)]))
        _ = runtime.flush()
        try tap(runtime, "closeButton")
        XCTAssertEqual(calls.actions, ["prepareClose", "ui.done"])

        calls.actions.removeAll()
        try tap(runtime, "closeButton")
        runtime.handle("discardConfirmed", [])
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["ui.done"])
    }

    func testEmojiPickerOpensOnHoverEnterAndTap() throws {
        let calls = Calls()
        let runtime = try boot(calls)
        let button = try XCTUnwrap(byId(runtime, "emojiButton"))
        let hover = try XCTUnwrap(button.style.onHover)

        runtime.perform(action: hover, on: button, arguments: [.bool(false)])
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, [])

        runtime.perform(action: hover, on: button, arguments: [.bool(true)])
        _ = runtime.flush()
        try tap(runtime, "emojiButton")
        XCTAssertEqual(calls.actions, ["showEmoji:emojiButton", "showEmoji:emojiButton"])
    }

    func testUnavailableEmojiPickerKeepsCaptionAndSendControls() throws {
        let calls = Calls()
        let runtime = try boot(calls, session: makeSession(overrides: ["hasEmojiPicker": .bool(false)]))

        XCTAssertNil(byId(runtime, "emojiButton"))
        XCTAssertNotNil(byId(runtime, "captionInput"))
        XCTAssertNotNil(byId(runtime, "sendButton"))
        XCTAssertEqual(calls.actions, [])

        calls.updateState?(makeSession(overrides: ["hasEmojiPicker": .bool(false), "canCancelRender": .bool(true)]))
        _ = runtime.flush()
        try tap(runtime, "renderCancelButton")
        XCTAssertEqual(calls.actions, ["cancelRender"])
    }

    func testSendButtonMatchesReleaseGeometry() throws {
        final class SendIconMeasurer: TextMeasurer {
            let fallback = FixedMeasurer()

            func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
                fallback.measureText(element, maxWidth: maxWidth)
            }

            func imageSize(_ element: Element) -> CGSize {
                if element.style.image == "icon.sendMessageLarge" {
                    return CGSize(width: 40, height: 40)
                }
                return fallback.imageSize(element)
            }
        }

        for height in [40.0, 44.0, 96.0] {
            let runtime = try boot(Calls(), session: makeSession(overrides: ["composerHeight": .double(height)]))
            LayoutEngine(measurer: SendIconMeasurer()).layout(runtime.root, in: CGSize(width: 320, height: 300))

            let composer = try XCTUnwrap(byId(runtime, "composerBox")).frameInRoot
            let button = try XCTUnwrap(byId(runtime, "sendButton"))
            let glyph = try XCTUnwrap(button.descendant { $0.style.image == "icon.sendMessageLarge" })
            let frame = button.frameInRoot
            let imageFrame = glyph.frameInRoot.offsetBy(dx: glyph.style.offsetX, dy: glyph.style.offsetY)

            XCTAssertEqual(frame.size, CGSize(width: 40, height: 32))
            XCTAssertEqual(composer.maxX - frame.maxX, 4)
            XCTAssertEqual(composer.maxY - frame.maxY, 4)
            XCTAssertEqual(imageFrame.size, CGSize(width: 40, height: 40))
            XCTAssertEqual(imageFrame.midX, frame.midX)
            XCTAssertEqual(imageFrame.midY, frame.midY)
        }
    }

    func testQueuedSendReplayKeepsRouteAndRunsChecksOnTheRewrittenCaption() throws {
        let calls = Calls()
        let runtime = try boot(calls, session: makeSession(overrides: ["isRenderingEdit": .bool(true)]))
        calls.returnVia = "cmdEnter"
        calls.prepareReplies = [""]
        runtime.handle("returnPressed", [])
        drainMain(runtime)
        XCTAssertEqual(calls.actions, ["returnKey", "prepareSend"])
        calls.updateState?(makeSession())
        _ = runtime.flush()
        calls.prepareCall?.send("sendResult", [.string("resend"), .string("")])
        drainMain(runtime)
        XCTAssertEqual(calls.actions, ["returnKey", "prepareSend", "prepareSend", "send:false::nil:cmdEnter"])

        calls.actions.removeAll()
        calls.prepareReplies = [""]
        try tap(runtime, "sendButton")
        drainMain(runtime)
        XCTAssertEqual(calls.actions, ["prepareSend"])
        calls.updateState?(makeSession(overrides: ["captionLength": .int(3000), "captionLimit": .int(2048), "isPremium": .bool(true)]))
        _ = runtime.flush()
        calls.prepareCall?.send("sendResult", [.string("resend"), .string("")])
        drainMain(runtime)
        XCTAssertEqual(calls.actions, ["prepareSend", "prepareSend", "trackStep:blocked:captionLimit", "ui.info:Chat.Input.Error.MessageTooLong_other"])

        calls.actions.removeAll()
        calls.updateState?(makeSession(overrides: ["slowModeLocked": .bool(true)]))
        _ = runtime.flush()
        calls.prepareReplies = [""]
        try tap(runtime, "sendButton")
        drainMain(runtime)
        calls.prepareCall?.send("sendResult", [.string("resend"), .string("")])
        drainMain(runtime)
        XCTAssertEqual(calls.actions, ["prepareSend", "prepareSend", "trackStep:blocked:slowMode", "shakeCaption:false"])

        calls.actions.removeAll()
        calls.updateState?(makeSession(overrides: ["sendMode": .string("scheduled")]))
        _ = runtime.flush()
        calls.prepareReplies = [""]
        runtime.handle("sendMenuPicked", [.string("online")])
        drainMain(runtime)
        calls.prepareCall?.send("sendResult", [.string("resend"), .string("")])
        drainMain(runtime)
        XCTAssertEqual(calls.actions, ["prepareSend", "prepareSend", "send:false:pick:nil:sendMenu"])

        calls.actions.removeAll()
        calls.updateState?(makeSession(overrides: ["sendMode": .string("disabled")]))
        _ = runtime.flush()
        calls.prepareReplies = [""]
        try tap(runtime, "sendButton")
        drainMain(runtime)
        calls.prepareCall?.send("sendResult", [.string("resend"), .string("")])
        drainMain(runtime)
        XCTAssertEqual(calls.actions, ["prepareSend", "prepareSend"])
        XCTAssertEqual(runtime.value(of: "pendingSend") ?? .null, .null)

        calls.actions.removeAll()
        calls.updateState?(makeSession())
        _ = runtime.flush()
        calls.prepareCall?.send("sendResult", [.string("resend"), .string("")])
        drainMain(runtime)
        XCTAssertEqual(calls.actions, [])
        XCTAssertEqual(runtime.value(of: "sent"), .bool(false))
    }
}
