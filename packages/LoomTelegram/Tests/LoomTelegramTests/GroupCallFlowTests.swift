import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram
import LoomUI

final class GroupCallFlowTests: XCTestCase {
    private static let legacyBehaviours: [String] = [
        "1. Leave call (non-manager): leaves immediately without confirmation (leave(false)).",
        "2. Leave call (manager or creator): shows dark confirmOption with End Voice Chat checkbox; confirming sends leave(terminate).",
        "3. Speak button (voice/video, connected, can unmute): calls toggleSpeaker().",
        "4. Speak button (connecting, not scheduled): disabled and no-op.",
        "5. Speak button (muted by admin / cantUnmute): calls raiseHand() if not already raised, always plays raise-hand animation.",
        "6. Speak button (scheduled, canManageCall): calls startVoiceChat().",
        "7. Speak button (scheduled, member, not subscribed): shows subscribe toast and calls toggleReminder(true); when subscribed calls toggleReminder(false) without toast.",
        "8. Speak button (live stream, not scheduled): calls toggleWindowFullScreen().",
        "9. Video button: cancels video if active; shows muted error info if cantUnmute; beeps if connecting; shows videoLimit unavailable error if !isVideoEnabled; otherwise opens shareVideo(false).",
        "10. Screencast button: cancels screencast if active; shows muted error info if cantUnmute; beeps if connecting; shows videoLimit unavailable error if !isVideoEnabled; confirms replacing existing presenter; otherwise opens shareScreencast(false).",
        "11. Message / Settings button: opens settings when hasMessagesSetting && !commentsEnabled; otherwise toggles messageInputOpen.",
        "12. Message composer: opens the anchored emoji picker, keeps text and entities within the limit, ignores blank submit, opens anchored settings if messages were disabled, and clears the draft when the composer dismisses.",
        "13. Title bar recording dot: manager gets stop-recording confirmation -> stopRecording() + stop toast; non-manager sees recording toast.",
        "14. Title bar buttons: hide-peers tap -> togglePeersHidden(), pin-window tap -> setWindowPinned(!pinned) + pin/unpin toast, settings tap passes the originating button to the modal morph, zoomWindow event -> zoomWindow().",
        "15. Conference E2EE key pill & overlay: tapping pill toggles setShowConferenceKey(true); tapping overlay backdrop/card/close closes with setShowConferenceKey(false).",
        "16. Speaking tooltip (fullscreen hidden peers): tapping tooltip with endpoint calls focusVideo(endpoint).",
        "17. Video tiles: tapping unfocused/unpinned tile calls focusVideo(endpoint); right-click opens peerMenu(peerId); pinned/focused tile back button calls focusVideo(\"\"); pin/unpin button calls pinVideo(endpoint) or unpinVideo(); self-presentation stop button calls cancelShareScreencast(); paused & video-limit placeholders render.",
        "18. Participants list: non-conference shows Invite Members at top -> inviteMembers(); conference shows Add Member -> inviteMembers() and Share Invite Link -> shareInviteLinks() at bottom; tapping row / right-click -> peerMenu(peerId); tapping inactive peer action -> invitePeer(peerId); tapping active peer action -> peerMenu(peerId); vertical tile tap -> focusVideo(endpoint); scrollEnd -> loadMore().",
        "19. Controls tooltip (camera/micro): tapping tooltip or close button calls dismissTooltip(kind).",
        "20. Floating messages: each message link resolves using its owning message; clicking outside a link or opening the message menu shows the author's participant menu.",
        "21. Floating captions: messages stop above the caption band and the caption band stays above the controls, including when the HUD is hidden. The composer and conference-key overlays suppress captions.",
        "22. Floating messages scroll in a 360-point-wide viewport that shrinks to its contents, caps at the available height above the controls, and keeps the newest message visible.",
        "23. A livestream that has no video after its timeout fades in the error and slides the persistent spinner upward over 200 ms.",
    ]

    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(
            contentsOf: root.appendingPathComponent("GroupCallScreenUI/Sources/GroupCallScreenUI/Loom/calls.groupcall.loom"),
            encoding: .utf8
        )
    }

    private func baseData(_ overrides: [String: Value] = [:]) -> Value {
        var fields: [String: Value] = [
            "ready": .bool(true),
            "title": .string("Design Sync"),
            "participantCount": .int(3),
            "speakingNames": .string(""),
            "isRecording": .bool(false),
            "isStream": .bool(false),
            "isConference": .bool(false),
            "isScheduled": .bool(false),
            "scheduleLate": .bool(false),
            "scheduleTimerText": .string(""),
            "schedulePulse": .bool(false),
            "scheduleDateText": .string(""),
            "subscribedToScheduled": .bool(false),
            "noStream": .bool(false),
            "noStreamTimedOut": .bool(false),
            "streamPeerName": .null,
            "mode": .string("voice"),
            "networkState": .string("connected"),
            "isMuted": .bool(true),
            "canUnmute": .bool(true),
            "cantUnmute": .bool(false),
            "raisedHand": .bool(false),
            "canManageCall": .bool(false),
            "isCreator": .bool(false),
            "hasVideo": .bool(false),
            "hasScreencast": .bool(false),
            "isVideoEnabled": .bool(true),
            "videoLimit": .int(30),
            "presentingPeerName": .string(""),
            "hasMessagesSetting": .bool(true),
            "commentsEnabled": .bool(true),
            "messageInputOpen": .bool(false),
            "messageLimit": .int(10),
            "hasActiveVideos": .bool(false),
            "hasMainVideo": .bool(false),
            "videoLimitPlaceholder": .bool(false),
            "videoLimitAvatar": .string(""),
            "videoAreaHeight": .double(200),
            "isFullScreen": .bool(false),
            "windowIsFullscreen": .bool(false),
            "windowPinned": .bool(false),
            "hideParticipants": .bool(false),
            "controlsHidden": .bool(false),
            "controlsTooltip": .string(""),
            "showConferenceKey": .bool(false),
            "conferenceKeyWidth": .int(280),
            "encryptionKeyEmoji": .list([]),
            "blobState": .string("muted"),
            "blobActive": .bool(true),
            "myAudioLevel": .double(0),
            "canInvite": .bool(true),
            "hasVerticalPeers": .bool(false),
            "videoMode": .bool(false),
            "tooltipSpeaker": .null,
            "videoTiles": .list([]),
            "members": .list([]),
            "messages": .list([]),
            "captionText": .string(""),
        ]
        for (k, v) in overrides {
            fields[k] = v
        }
        return .record(fields)
    }

    private final class Harness {
        var calls: [String] = []
        var hasScreencastPicker = false
        var pushState: ((Value) -> Void)?
        var pendingConfirm: ((String, [Value]) -> Void)?
        let runtime: LoomRuntime

        init(_ test: GroupCallFlowTests, initial: Value) throws {
            let libraries = LoomTelegramLibraries.registry()
            var box: Harness?
            libraries.implementSource("groupCallScreen.state") { _, _, update in
                update(initial)
                box?.pushState = update
                return {}
            }
            libraries.implement("groupCallScreen.captionLayout") { args in
                guard let text = args.first?.asString, args.count == 3,
                      let width = args[1].asDouble, let height = args[2].asDouble,
                      width > 28, height >= 34 else { return .null }
                let lines = text.split(separator: "\n").prefix(height >= 54 ? 2 : 1)
                return .record([
                    "width": .int(200),
                    "height": .int(lines.count == 2 ? 54 : 34),
                    "text": .string(lines.joined(separator: " ")),
                    "spans": .list([.record(["text": .string(lines.joined(separator: "\n"))])]),
                ])
            }
            libraries.implementAction("groupCallScreen.leave") { args, _ in
                box?.calls.append("leave:\(args.first?.isTruthy ?? false)")
            }
            libraries.implementAction("groupCallScreen.openSettings") { args, _ in
                box?.calls.append("openSettings:\(args.first?.text ?? "")")
            }
            libraries.implementAction("groupCallScreen.toggleSpeaker") { _, _ in
                box?.calls.append("toggleSpeaker")
            }
            libraries.implementAction("groupCallScreen.raiseHand") { _, _ in
                box?.calls.append("raiseHand")
            }
            libraries.implementAction("groupCallScreen.playRaiseHandAnimation") { _, _ in
                box?.calls.append("playRaiseHandAnimation")
            }
            libraries.implementAction("groupCallScreen.startVoiceChat") { _, _ in
                box?.calls.append("startVoiceChat")
            }
            libraries.implementAction("groupCallScreen.toggleReminder") { args, _ in
                box?.calls.append("toggleReminder:\(args.first?.isTruthy ?? false)")
            }
            libraries.implementAction("groupCallScreen.toggleWindowFullScreen") { _, _ in
                box?.calls.append("toggleWindowFullScreen")
            }
            libraries.implementAction("groupCallScreen.zoomWindow") { _, _ in
                box?.calls.append("zoomWindow")
            }
            libraries.implementAction("groupCallScreen.setWindowPinned") { args, _ in
                box?.calls.append("setWindowPinned:\(args.first?.isTruthy ?? false)")
            }
            libraries.implementAction("groupCallScreen.togglePeersHidden") { _, _ in
                box?.calls.append("togglePeersHidden")
            }
            libraries.implementAction("groupCallScreen.stopRecording") { _, _ in
                box?.calls.append("stopRecording")
            }
            libraries.implementAction("groupCallScreen.shareVideo") { args, _ in
                box?.calls.append("shareVideo:\(args.first?.isTruthy ?? false)")
            }
            libraries.implementAction("groupCallScreen.cancelShareVideo") { _, _ in
                box?.calls.append("cancelShareVideo")
            }
            libraries.implement("groupCallScreen.hasScreencastPicker") { _ in
                .bool(box?.hasScreencastPicker ?? false)
            }
            libraries.implementAction("groupCallScreen.hideSharePicker") { _, _ in
                box?.calls.append("hideSharePicker")
            }
            libraries.implementAction("groupCallScreen.shareScreencast") { args, _ in
                box?.calls.append("shareScreencast:\(args.first?.isTruthy ?? false)")
            }
            libraries.implementAction("groupCallScreen.cancelShareScreencast") { _, _ in
                box?.calls.append("cancelShareScreencast")
            }
            libraries.implementAction("groupCallScreen.inviteMembers") { _, _ in
                box?.calls.append("inviteMembers")
            }
            libraries.implementAction("groupCallScreen.shareInviteLinks") { _, _ in
                box?.calls.append("shareInviteLinks")
            }
            libraries.implementAction("groupCallScreen.invitePeer") { args, _ in
                box?.calls.append("invitePeer:\(args.first?.asString ?? "")")
            }
            libraries.implementAction("groupCallScreen.openPeerMenu") { args, _ in
                box?.calls.append("openPeerMenu:\(args.first?.asString ?? "")")
            }
            libraries.implementAction("groupCallScreen.focusVideo") { args, _ in
                box?.calls.append("focusVideo:\(args.first?.asString ?? "")")
            }
            libraries.implementAction("groupCallScreen.pinVideo") { args, _ in
                box?.calls.append("pinVideo:\(args.first?.asString ?? "")")
            }
            libraries.implementAction("groupCallScreen.unpinVideo") { _, _ in
                box?.calls.append("unpinVideo")
            }
            libraries.implementAction("groupCallScreen.dismissTooltip") { args, _ in
                box?.calls.append("dismissTooltip:\(args.first?.asString ?? "")")
            }
            libraries.implementAction("groupCallScreen.setShowConferenceKey") { args, _ in
                box?.calls.append("setShowConferenceKey:\(args.first?.isTruthy ?? false)")
            }
            libraries.implementAction("groupCallScreen.setMessageInputOpen") { args, _ in
                box?.calls.append("setMessageInputOpen:\(args.first?.isTruthy ?? false)")
            }
            libraries.implementAction("groupCallScreen.openMessageEmoji") { _, _ in
                box?.calls.append("openMessageEmoji")
            }
            libraries.implementAction("groupCallScreen.openMessageLink") { args, _ in
                box?.calls.append("openMessageLink:\(args[0].text):\(args[1].text)")
            }
            libraries.implementAction("groupCallScreen.sendMessage") { args, _ in
                let count = (args.count > 1 ? (args[1].asList?.count ?? 0) : 0)
                box?.calls.append("sendMessage:\(args.first?.asString ?? ""):\(count)")
            }
            libraries.implementAction("groupCallScreen.loadMore") { _, _ in
                box?.calls.append("loadMore")
            }
            libraries.implementAction("groupCallScreen.confirm") { args, call in
                let event = args[0].text
                box?.calls.append("confirm:\(event):\(args[1].text):\(args[2].text):\(args[3].text)")
                box?.pendingConfirm = { _, cbArgs in call.send(event, cbArgs) }
            }
            libraries.implementAction("groupCallScreen.confirmOption") { args, call in
                let event = args[0].text
                box?.calls.append("confirmOption:\(event):\(args[1].text):\(args[4].text)")
                box?.pendingConfirm = { _, cbArgs in call.send(event, cbArgs) }
            }
            libraries.implementAction("ui.info") { args, _ in
                box?.calls.append("ui.info:\(args.first?.text ?? "")")
            }
            libraries.implementAction("ui.toast") { args, _ in
                box?.calls.append("ui.toast:\(args.first?.text ?? "")")
            }
            libraries.implementAction("ui.beep") { _, _ in
                box?.calls.append("ui.beep")
            }
            libraries.implementAction("ui.shake") { args, _ in
                box?.calls.append("ui.shake:\(args.first?.text ?? "")")
            }
            libraries.implementAction("ui.focus") { args, _ in
                box?.calls.append("ui.focus:\(args.first?.text ?? "")")
            }

            let compiled = try LoomCompiler.compile(try test.source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
            let doc = try Document(data: compiled.encoded())
            XCTAssertEqual(doc.title, "Call.GroupCall")
            XCTAssertEqual(doc.meta["analytics"]?.asString, "group_call.active")
            self.runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
            box = self
            self.runtime.activateSources()
            _ = self.runtime.flush()
        }

        func update(_ value: Value) {
            pushState?(value)
            _ = runtime.flush()
            realizeAll()
        }

        func realizeAll() {
            runtime.root.forEachDescendant { el in
                if el.isLazy {
                    for i in 0 ..< el.rowCount {
                        runtime.realize(el, row: i)
                    }
                }
            }
            _ = runtime.flush()
        }

        func confirm(_ event: String, _ args: [Value] = []) {
            pendingConfirm?(event, args)
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            _ = runtime.flush()
        }

        func ids() -> [String: Element] {
            realizeAll()
            var out: [String: Element] = [:]
            func visit(_ e: Element) {
                if !e.style.id.isEmpty { out[e.style.id] = e }
                e.children.forEach(visit)
                if let rows = e.lazyRows {
                    for row in rows {
                        if let row { visit(row) }
                    }
                }
            }
            visit(runtime.root)
            return out
        }

        func tap(_ id: String) throws {
            let el = try XCTUnwrap(ids()[id], "Missing element \(id)")
            runtime.perform(action: try XCTUnwrap(el.style.onTap, "Missing onTap on \(id)"), on: el)
            _ = runtime.flush()
        }

        func menu(_ id: String) throws {
            let el = try XCTUnwrap(ids()[id], "Missing element \(id)")
            runtime.perform(action: try XCTUnwrap(el.style.onMenu, "Missing onMenu on \(id)"), on: el)
            _ = runtime.flush()
        }

        func layout(width: Int, height: Int, measurer: any TextMeasurer = FixedMeasurer()) {
            runtime.set("width", .int(width))
            runtime.set("height", .int(height))
            _ = runtime.flush()
            LayoutEngine(measurer: measurer).layout(runtime.root, in: CGSize(width: width, height: height))
        }

        func frame(_ id: String) throws -> CGRect {
            let element = try XCTUnwrap(ids()[id], "Missing element \(id)")
            var frame = element.frame
            var parent = element.parent
            while let ancestor = parent {
                if !ancestor.kind.isTransparent {
                    frame.origin.x += ancestor.frame.minX
                    frame.origin.y += ancestor.frame.minY
                    if ancestor.kind.isScroll {
                        frame.origin.x -= ancestor.scrollOffset.x
                        frame.origin.y -= ancestor.scrollOffset.y
                    }
                }
                parent = ancestor.parent
            }
            return frame
        }
    }

    func testLeaveAndSpeakAllStates() throws {
        let h = try Harness(self, initial: baseData())

        try h.tap("leave-btn")
        XCTAssertEqual(h.calls, ["leave:false"])

        h.calls.removeAll()
        h.update(baseData(["canManageCall": .bool(true)]))
        try h.tap("leave-btn")
        XCTAssertEqual(h.calls, ["confirmOption:leaveConfirmed:VoiceChat.End.Title:VoiceChat.End.Third"])
        h.confirm("leaveConfirmed", [.bool(true)])
        XCTAssertEqual(h.calls.last, "leave:true")

        h.calls.removeAll()
        h.update(baseData(["isCreator": .bool(true), "canManageCall": .bool(false)]))
        try h.tap("leave-btn")
        XCTAssertEqual(h.calls, ["confirmOption:leaveConfirmed:VoiceChat.End.Title:VoiceChat.End.Third"])
        h.confirm("leaveConfirmed", [.bool(false)])
        XCTAssertEqual(h.calls.last, "leave:false")

        h.calls.removeAll()
        h.update(baseData(["networkState": .string("connected"), "cantUnmute": .bool(false)]))
        try h.tap("speak-btn")
        XCTAssertEqual(h.calls, ["toggleSpeaker"])

        h.calls.removeAll()
        h.update(baseData(["networkState": .string("connecting")]))
        try h.tap("speak-btn")
        XCTAssertEqual(h.calls, [])

        h.calls.removeAll()
        h.update(baseData(["cantUnmute": .bool(true), "raisedHand": .bool(false)]))
        try h.tap("speak-btn")
        XCTAssertEqual(h.calls, ["raiseHand", "playRaiseHandAnimation"])

        h.calls.removeAll()
        h.update(baseData(["cantUnmute": .bool(true), "raisedHand": .bool(true)]))
        try h.tap("speak-btn")
        XCTAssertEqual(h.calls, ["playRaiseHandAnimation"])

        h.calls.removeAll()
        h.update(baseData(["isScheduled": .bool(true), "canManageCall": .bool(true)]))
        try h.tap("speak-btn")
        XCTAssertEqual(h.calls, ["startVoiceChat"])

        h.calls.removeAll()
        h.update(baseData(["isScheduled": .bool(true), "canManageCall": .bool(false), "subscribedToScheduled": .bool(false)]))
        try h.tap("speak-btn")
        XCTAssertEqual(h.calls, ["ui.toast:VoiceChat.Tooltip.Subscribe", "toggleReminder:true"])

        h.calls.removeAll()
        h.update(baseData(["isScheduled": .bool(true), "canManageCall": .bool(false), "subscribedToScheduled": .bool(true)]))
        try h.tap("speak-btn")
        XCTAssertEqual(h.calls, ["toggleReminder:false"])

        h.calls.removeAll()
        h.update(baseData(["isStream": .bool(true), "noStream": .bool(true), "noStreamTimedOut": .bool(true)]))
        XCTAssertNotNil(h.ids()["no-stream-error"])
        try h.tap("speak-btn")
        XCTAssertEqual(h.calls, ["toggleWindowFullScreen"])
    }

    func testCallWindowKeepsLegacyControlAndParticipantPositions() throws {
        let h = try Harness(self, initial: baseData())
        h.layout(width: 380, height: 600)
        XCTAssertEqual(try h.frame("participants-list"), CGRect(x: 20, y: 54, width: 340, height: 420))
        XCTAssertEqual(try h.frame("speak-btn"), CGRect(x: 150, y: 500, width: 80, height: 80))

        h.update(baseData([
            "mode": .string("video"),
            "isConference": .bool(true),
            "isFullScreen": .bool(true),
            "hasMainVideo": .bool(true),
        ]))
        h.layout(width: 720, height: 600)
        XCTAssertEqual(try h.frame("video-area"), CGRect(x: 5, y: 54, width: 505, height: 541))
        XCTAssertEqual(try h.frame("participants-list"), CGRect(x: 515, y: 90, width: 200, height: 505))
        XCTAssertEqual(try h.frame("speak-btn"), CGRect(x: 220, y: 475, width: 80, height: 80))

        h.update(baseData(["isScheduled": .bool(true)]))
        h.layout(width: 380, height: 600)
        XCTAssertEqual(try h.frame("schedule-view"), CGRect(x: 20, y: 54, width: 340, height: 420))
    }

    func testStreamTimeoutAnimatesTheSpinnerAndError() throws {
        let waiting: [String: Value] = [
            "isStream": .bool(true),
            "noStream": .bool(true),
            "streamPeerName": .string("Design Sync"),
        ]
        let h = try Harness(self, initial: baseData(waiting))
        h.layout(width: 720, height: 560)
        let spinner = try XCTUnwrap(h.ids()["no-stream-spinner"])
        let error = try XCTUnwrap(h.ids()["no-stream-error"])
        let waitingTop = try h.frame("no-stream-spinner").minY
        XCTAssertEqual(try h.frame("no-stream-error").midY, 280, accuracy: 1)
        XCTAssertEqual(error.style.opacity, 0)
        XCTAssertEqual(error.style.accessibilityRole, "none")

        h.update(baseData(waiting.merging(["noStreamTimedOut": .bool(true)]) { _, current in current }))
        h.layout(width: 720, height: 560)
        XCTAssertTrue(h.ids()["no-stream-spinner"] === spinner)
        XCTAssertTrue(h.ids()["no-stream-error"] === error)
        XCTAssertEqual(try h.frame("no-stream-spinner").minY, waitingTop - 19, accuracy: 0.01)
        XCTAssertEqual(try h.frame("no-stream-error").minY, 284, accuracy: 0.01)
        XCTAssertEqual(spinner.style.animation, 0.2, accuracy: 0.01)
        XCTAssertEqual(error.style.opacity, 1)
        XCTAssertEqual(error.style.animation, 0.2, accuracy: 0.01)
    }

    func testFloatingMessageLinksPassTheOwningMessageAndLinkToken() throws {
        let messages: [Value] = ["1", "2"].map { id in
            .record([
                "id": .string(id),
                "authorId": .string("101"),
                "authorName": .string("Alice"),
                "avatar": .string(""),
                "spans": .list([
                    .record(["text": .string("See ")]),
                    .record(["text": .string("this"), "link": .string("4")]),
                    .record(["text": .string(" link"), "weight": .string("bold"), "link": .string("4")]),
                ]),
            ])
        }
        let h = try Harness(self, initial: baseData(["messages": .list(messages)]))

        for id in ["1", "2"] {
            let text = try XCTUnwrap(h.ids()["message-text-\(id)"])
            let spans = LoomSpans.parse(text.style.spans)
            XCTAssertEqual(spans.string, "See this link")
            XCTAssertEqual(spans.links.first?.target, "4")
            let action = try XCTUnwrap(text.style.onLink)
            h.runtime.perform(action: action, on: text, arguments: [.string("4")])
        }
        try h.tap("message-1")
        try h.menu("message-text-2")
        XCTAssertEqual(h.calls, ["openMessageLink:1:4", "openMessageLink:2:4", "openPeerMenu:101", "openPeerMenu:101"])
    }

    func testFloatingMessageAuthorWrapsWithBodyAndReactionKeepsItsTarget() throws {
        let messages: [Value] = [
            .record([
                "id": .string("message"),
                "authorName": .string("Alice"),
                "inlineAuthor": .bool(true),
                "spans": .list([
                    .record(["text": .string("Alice "), "weight": .string("medium")]),
                    .record(["text": .string("The first words fit beside the sender. The rest of a long message wraps beneath the sender and uses the full width.")]),
                ]),
            ]),
            .record([
                "id": .string("reaction"),
                "authorName": .string("Alice"),
                "inlineAuthor": .bool(false),
                "spans": .list([.record(["text": .string("🔥"), "emoji": .string("200")])]),
            ]),
        ]
        let h = try Harness(self, initial: baseData(["messages": .list(messages)]))
        h.layout(width: 380, height: 600, measurer: TextSystem(theme: .dark))

        let message = try h.frame("message-text-message")
        let reaction = try h.frame("message-text-reaction")
        let reactionAuthor = try h.frame("message-author-reaction")
        XCTAssertNil(h.ids()["message-author-message"])
        let messageText = try XCTUnwrap(h.ids()["message-text-message"])
        XCTAssertEqual(LoomSpans.parse(messageText.style.spans).runs.first?.weight, "medium")
        XCTAssertEqual(message.width, 240, accuracy: 1)
        XCTAssertGreaterThan(message.height, reaction.height)
        XCTAssertGreaterThan(reaction.minX, reactionAuthor.maxX)
        XCTAssertEqual(reaction.midY, reactionAuthor.midY, accuracy: 1)
    }

    func testTranscriptUsesOnePanelAndFollowsTheCallControls() throws {
        let partial = "Alice: Hello"
        let h = try Harness(self, initial: baseData())
        h.layout(width: 380, height: 600, measurer: TextSystem(theme: .dark))
        XCTAssertNil(h.ids()["caption-panel"])

        h.update(baseData(["captionText": .string(partial)]))
        h.layout(width: 380, height: 600, measurer: TextSystem(theme: .dark))
        let panel = try XCTUnwrap(h.ids()["caption-panel"])
        XCTAssertTrue(panel.style.aboveNatives)
        XCTAssertNil(panel.style.onTap)
        XCTAssertEqual(try h.frame("caption-panel"), CGRect(x: 90, y: 456, width: 200, height: 34))

        let transcript = "Alice: Hello team.\nGood morning."
        h.update(baseData([
            "captionText": .string(transcript),
            "messages": .list([.record(["id": .string("message"), "text": .string("Hi"), "spans": .list([])])]),
        ]))
        h.layout(width: 380, height: 600, measurer: TextSystem(theme: .dark))
        let scroll = try XCTUnwrap(h.ids()["message-scroll"])
        h.runtime.set("messageContentHeight", .double(Double(scroll.contentSize.height - scroll.contentLead)))
        h.layout(width: 380, height: 600, measurer: TextSystem(theme: .dark))
        XCTAssertTrue(h.ids()["caption-panel"] === panel)
        let caption = try XCTUnwrap(h.ids()["caption-text"])
        XCTAssertEqual(LoomSpans.parse(caption.style.spans).string, transcript)
        XCTAssertEqual(try h.frame("caption-panel"), CGRect(x: 90, y: 436, width: 200, height: 54))
        XCTAssertEqual(try h.frame("message-scroll").maxY, 410, accuracy: 1)

        h.update(baseData([
            "hasMainVideo": .bool(true),
            "isFullScreen": .bool(true),
            "controlsHidden": .bool(true),
            "captionText": .string(transcript),
        ]))
        h.layout(width: 721, height: 600, measurer: TextSystem(theme: .dark))
        XCTAssertEqual(try h.frame("caption-panel"), CGRect(x: 161, y: 411, width: 200, height: 54))
    }

    func testCaptionExclusionTracksTheControlsTooltipAndOverlays() throws {
        let state: [String: Value] = [
            "isConference": .bool(true),
            "captionText": .string("Alice: Hello"),
            "messages": .list([.record([
                "id": .string("message"),
                "text": .string("Hi"),
                "spans": .list([]),
            ])]),
        ]
        let h = try Harness(self, initial: baseData(["isConference": .bool(true)]))
        h.layout(width: 380, height: 600, measurer: TextSystem(theme: .dark))
        let unoccludedParticipantsBottom = try h.frame("participants-scroll").maxY
        XCTAssertEqual(unoccludedParticipantsBottom, 474, accuracy: 1)

        h.update(baseData(state))
        h.layout(width: 380, height: 600, measurer: TextSystem(theme: .dark))
        XCTAssertEqual(try h.frame("participants-scroll").maxY, 410, accuracy: 1)

        h.update(baseData(state.merging(["controlsTooltip": .string("micro")]) { _, current in current }))
        h.runtime.set("controlsTooltipTop", .double(410))
        h.layout(width: 380, height: 600, measurer: TextSystem(theme: .dark))
        XCTAssertEqual(try h.frame("caption-panel").maxY, 400, accuracy: 1)
        XCTAssertEqual(try h.frame("message-scroll").maxY, 320, accuracy: 1)
        XCTAssertEqual(try h.frame("participants-scroll").maxY, 320, accuracy: 1)
        XCTAssertGreaterThan(unoccludedParticipantsBottom, 320)

        h.runtime.set("controlsTooltipTop", .double(105))
        h.layout(width: 380, height: 600, measurer: TextSystem(theme: .dark))
        XCTAssertNil(h.ids()["caption-panel"])
        XCTAssertEqual(try h.frame("participants-scroll").maxY, unoccludedParticipantsBottom)

        for (flag, overlay) in [("messageInputOpen", "send-message-overlay"), ("showConferenceKey", "conference-key-backdrop")] {
            h.update(baseData(state.merging([flag: .bool(true)]) { _, current in current }))
            h.layout(width: 380, height: 600, measurer: TextSystem(theme: .dark))
            XCTAssertNotNil(h.ids()[overlay])
            XCTAssertNil(h.ids()["caption-panel"])
            XCTAssertEqual(try h.frame("participants-scroll").maxY, unoccludedParticipantsBottom, accuracy: 1)
        }
        h.update(baseData(state))
        XCTAssertNotNil(h.ids()["caption-panel"])
    }

    func testFloatingMessagesFitShortContentAndKeepNewestVisibleAtTheCap() throws {
        func message(_ id: Int) -> Value {
            .record([
                "id": .string(String(id)),
                "authorName": .string("Alice"),
                "avatar": .string("peer:101"),
                "text": .string("This message must stay within the area above the call controls."),
                "spans": .list([]),
            ])
        }
        let h = try Harness(self, initial: baseData(["messages": .list([message(1)])]))
        let measurer = TextSystem(theme: .dark)
        h.layout(width: 380, height: 600, measurer: measurer)
        let short = try XCTUnwrap(h.ids()["message-scroll"])
        let naturalHeight = short.contentSize.height - short.contentLead
        XCTAssertLessThan(naturalHeight, 145)
        h.runtime.set("messageContentHeight", .double(Double(naturalHeight)))
        h.layout(width: 380, height: 600, measurer: measurer)
        XCTAssertEqual(try h.frame("message-scroll").height, naturalHeight)

        h.update(baseData(["messages": .list((1...8).map(message))]))
        h.layout(width: 380, height: 600, measurer: measurer)
        let long = try XCTUnwrap(h.ids()["message-scroll"])
        h.runtime.set("messageContentHeight", .double(Double(long.contentSize.height - long.contentLead)))
        h.layout(width: 380, height: 600, measurer: measurer)
        let frame = try h.frame("message-scroll")
        XCTAssertEqual(frame.width, 360)
        XCTAssertEqual(frame.height, 145)
        XCTAssertEqual(frame.maxY, 490)
        XCTAssertGreaterThan(long.scrollOffset.y, 0)
        XCTAssertEqual(long.scrollOffset.y, long.contentSize.height - frame.height, accuracy: 1)
        XCTAssertGreaterThanOrEqual(try h.frame("message-8").minY, frame.minY)
        XCTAssertEqual(frame.maxY - (try h.frame("message-8").maxY), 5, accuracy: 1)
    }

    func testStatusCounterUsesThePublishedCountOnlyForUnscheduledCalls() throws {
        let h = try Harness(self, initial: baseData())
        XCTAssertEqual(h.ids()["call-status"]?.style.counterCount, "3")
        h.update(baseData(["isScheduled": .bool(true)]))
        XCTAssertEqual(h.ids()["call-status"]?.style.counterCount, "0")
        h.update(baseData(["participantCount": .null]))
        XCTAssertEqual(h.ids()["call-status"]?.style.counterCount, "0")
        h.update(baseData(["participantCount": .int(0)]))
        XCTAssertEqual(h.ids()["call-status"]?.style.counterCount, "0")
    }

    func testTitleSitsAboveAndStatusBelowTheTitleBarMiddle() throws {
        let h = try Harness(self, initial: baseData([:]))
        h.layout(width: 380, height: 600)
        XCTAssertEqual(try h.frame("call-title").maxY, 27)
        XCTAssertEqual(try h.frame("call-status").minY, 27)

        h.update(baseData(["isRecording": .bool(true)]))
        h.layout(width: 380, height: 600)
        XCTAssertEqual(try h.frame("call-title").maxY, 27)
        XCTAssertEqual(try h.frame("call-status").minY, 27)
        let status = try h.frame("call-status")
        XCTAssertEqual(status.minX, floor((380 - status.width) / 2))

        h.update(baseData(["speakingNames": .string("Alice and Bob")]))
        h.layout(width: 380, height: 600)
        XCTAssertEqual(try h.frame("call-title").maxY, 27)
        XCTAssertNil(h.ids()["call-status"])
        XCTAssertEqual(try h.frame("title-speaking-icon").minY, 27)
    }

    func testLongCallTitleLeavesRoomForTheLegacyTitleBarButtons() throws {
        let title = String(repeating: "Long group call title ", count: 10)
        let h = try Harness(self, initial: baseData(["title": .string(title)]))
        h.layout(width: 380, height: 600)
        XCTAssertNil(h.ids()["captions-btn"])
        let pin = try h.frame("pin-window-btn")
        let titleFrame = try h.frame("call-title")
        XCTAssertEqual(titleFrame.width, 173)
        XCTAssertLessThan(titleFrame.maxX, pin.minX)

        h.update(baseData(["title": .string(title), "isRecording": .bool(true)]))
        h.layout(width: 380, height: 600)
        XCTAssertEqual(try h.frame("call-title").width, 125)
        XCTAssertLessThan(try h.frame("recording-dot").maxX, pin.minX)
    }

    func testVideoScreencastAndControlsValidations() throws {
        let h = try Harness(self, initial: baseData(["mode": .string("video")]))

        try h.tap("video-btn")
        XCTAssertEqual(h.calls, ["shareVideo:false"])

        h.calls.removeAll()
        h.update(baseData(["mode": .string("video"), "hasVideo": .bool(true)]))
        try h.tap("video-btn")
        XCTAssertEqual(h.calls, ["cancelShareVideo"])

        h.calls.removeAll()
        h.update(baseData(["mode": .string("video"), "cantUnmute": .bool(true)]))
        try h.tap("video-btn")
        XCTAssertEqual(h.calls, ["ui.info:VoiceChat.ShareVideo.MutedError"])

        h.calls.removeAll()
        h.update(baseData(["mode": .string("video"), "networkState": .string("connecting")]))
        try h.tap("video-btn")
        XCTAssertEqual(h.calls, ["ui.beep"])

        h.calls.removeAll()
        h.update(baseData(["mode": .string("video"), "isVideoEnabled": .bool(false), "videoLimit": .int(30)]))
        try h.tap("video-btn")
        XCTAssertEqual(h.calls, ["ui.info:VoiceChat.Tooltip.Error.VideoUnavailable"])

        h.calls.removeAll()
        h.update(baseData(["mode": .string("video")]))
        try h.tap("screen-btn")
        XCTAssertEqual(h.calls, ["shareScreencast:false"])

        h.calls.removeAll()
        h.update(baseData(["mode": .string("video"), "hasScreencast": .bool(true)]))
        try h.tap("screen-btn")
        XCTAssertEqual(h.calls, ["cancelShareScreencast"])

        h.calls.removeAll()
        h.update(baseData(["mode": .string("video"), "cantUnmute": .bool(true)]))
        try h.tap("screen-btn")
        XCTAssertEqual(h.calls, ["ui.info:VoiceChat.ShareScreen.MutedError"])

        h.calls.removeAll()
        h.update(baseData(["mode": .string("video"), "networkState": .string("connecting")]))
        try h.tap("screen-btn")
        XCTAssertEqual(h.calls, ["ui.beep"])

        h.calls.removeAll()
        h.update(baseData(["mode": .string("video"), "isVideoEnabled": .bool(false), "videoLimit": .int(30)]))
        try h.tap("screen-btn")
        XCTAssertEqual(h.calls, ["ui.info:VoiceChat.Tooltip.Error.ScreenUnavailable"])

        h.calls.removeAll()
        h.update(baseData(["mode": .string("video"), "presentingPeerName": .string("Alice")]))
        try h.tap("screen-btn")
        let confirmation = ["hideSharePicker", "confirm:screencastConfirmed:VoiceChat.Screencast.Confirm.Header:VoiceChat.Screencast.Confirm.Text:VoiceChat.Screencast.Confirm.OK"]
        XCTAssertEqual(h.calls, confirmation)
        h.confirm("screencastConfirmed")
        XCTAssertEqual(h.calls, confirmation + ["shareScreencast:false"])

        h.calls.removeAll()
        h.hasScreencastPicker = true
        try h.tap("screen-btn")
        XCTAssertEqual(h.calls, ["shareScreencast:false"])

        h.calls.removeAll()
        h.update(baseData(["mode": .string("video"), "controlsTooltip": .string("camera")]))
        try h.tap("controls-tooltip-close")
        XCTAssertEqual(h.calls, ["dismissTooltip:camera"])

        h.calls.removeAll()
        h.update(baseData(["mode": .string("voice"), "hasMessagesSetting": .bool(true), "commentsEnabled": .bool(false)]))
        try h.tap("left-action-btn")
        XCTAssertEqual(h.calls, ["openSettings:left-action-btn"])

        h.calls.removeAll()
        h.update(baseData(["mode": .string("video"), "hasMessagesSetting": .bool(true), "commentsEnabled": .bool(false)]))
        try h.tap("message-btn")
        XCTAssertEqual(h.calls, ["openSettings:message-btn"])

        h.calls.removeAll()
        h.update(baseData(["mode": .string("video"), "hasMessagesSetting": .bool(true), "commentsEnabled": .bool(true), "messageInputOpen": .bool(false)]))
        try h.tap("message-btn")
        XCTAssertEqual(h.calls, ["setMessageInputOpen:true"])
    }

    func testMessageComposerValidationAndSend() throws {
        let h = try Harness(self, initial: baseData(["messageInputOpen": .bool(true), "messageLimit": .int(10)]))

        XCTAssertTrue(h.runtime.handle("focusMessageInput"))
        XCTAssertEqual(h.calls, ["ui.focus:message-input"])

        h.calls.removeAll()
        try h.tap("message-emoji-btn")
        XCTAssertEqual(h.calls, ["openMessageEmoji"])

        h.calls.removeAll()
        XCTAssertTrue(h.runtime.handle("input", [.string("message-input"), .string("   "), .list([])]))
        try h.tap("send-message-btn")
        XCTAssertEqual(h.calls, [])

        let entity = Value.record(["type": .string("bold"), "offset": .int(0), "length": .int(5)])
        XCTAssertTrue(h.runtime.handle("input", [.string("message-input"), .string("Hello"), .list([entity])]))
        XCTAssertEqual(h.runtime.value(of: "messageText")?.asString, "Hello")

        XCTAssertTrue(h.runtime.handle("input", [.string("message-input"), .string("TooLongMessage"), .list([])]))
        XCTAssertEqual(h.runtime.value(of: "messageText")?.asString, "Hello")
        XCTAssertEqual(h.calls, ["ui.shake:message-input"])

        h.calls.removeAll()
        XCTAssertTrue(h.runtime.handle("submit", [.string("message-input")]))
        XCTAssertEqual(h.calls, ["sendMessage:Hello:1"])
        XCTAssertEqual(h.runtime.value(of: "messageText")?.asString, "Hello")
        h.update(baseData(["messageInputOpen": .bool(false)]))
        XCTAssertEqual(h.runtime.value(of: "messageText")?.asString, "")

        h.update(baseData(["messageInputOpen": .bool(true)]))
        h.calls.removeAll()
        XCTAssertTrue(h.runtime.handle("input", [.string("message-input"), .string("Draft"), .list([])]))
        try h.tap("message-overlay-backdrop")
        XCTAssertEqual(h.calls, ["setMessageInputOpen:false"])
        XCTAssertEqual(h.runtime.value(of: "messageText")?.asString, "")

        XCTAssertTrue(h.runtime.handle("input", [.string("message-input"), .string("Hello"), .list([entity])]))
        h.update(baseData(["messageInputOpen": .bool(false)]))
        h.update(baseData(["messageInputOpen": .bool(true)]))
        XCTAssertEqual(h.runtime.value(of: "messageText")?.asString, "")
        XCTAssertEqual(h.runtime.value(of: "messageEntities")?.asList, [])
    }

    func testComposerKeepsDraftWhenMessagesBecomeDisabled() throws {
        let h = try Harness(self, initial: baseData(["messageInputOpen": .bool(true), "messageLimit": .int(128)]))
        let text = "Keep this draft"
        let entities = Value.list([.record(["type": .string("bold"), "offset": .int(0), "length": .int(4)])])
        XCTAssertTrue(h.runtime.handle("input", [.string("message-input"), .string(text), entities]))

        h.update(baseData([
            "messageInputOpen": .bool(true),
            "hasMessagesSetting": .bool(true),
            "commentsEnabled": .bool(false),
            "messageLimit": .int(128),
        ]))
        try h.tap("send-message-btn")
        XCTAssertTrue(h.runtime.handle("submit", [.string("message-input")]))
        XCTAssertEqual(h.calls, ["openSettings:send-message-btn", "openSettings:send-message-btn"])
        XCTAssertEqual(h.runtime.value(of: "messageText")?.asString, text)
        XCTAssertEqual(h.runtime.value(of: "messageEntities"), entities)
    }

    func testTitleBarConferenceOverlayAndTooltip() throws {
        let h = try Harness(self, initial: baseData([
            "isRecording": .bool(true),
            "canManageCall": .bool(false),
            "mode": .string("video"),
            "hasActiveVideos": .bool(true),
            "hasMainVideo": .bool(true),
            "isFullScreen": .bool(true),
            "hideParticipants": .bool(true),
            "isConference": .bool(true),
            "encryptionKeyEmoji": .list([.string("🚀"), .string("🎯"), .string("🔥"), .string("💎")]),
            "tooltipSpeaker": .record([
                "peerId": .string("101"),
                "name": .string("Alice"),
                "avatar": .string("peer:101"),
                "endpoint": .string("ep1"),
                "audioLevel": .double(0.2),
                "activityColor": .string("green"),
            ]),
        ]))

        try h.tap("recording-dot")
        XCTAssertEqual(h.calls, ["ui.toast:VoiceChat.Alert.Recording"])

        h.calls.removeAll()
        h.update(baseData(["isRecording": .bool(true), "canManageCall": .bool(true)]))
        try h.tap("recording-dot")
        XCTAssertEqual(h.calls, ["confirm:stopRecordingConfirmed:VoiceChat.Recording.Stop.Title:VoiceChat.Recording.Stop.Text:VoiceChat.Recording.Stop.OK"])
        h.confirm("stopRecordingConfirmed")
        XCTAssertEqual(h.calls.suffix(2), ["stopRecording", "ui.toast:VoiceChat.Toast.Stop"])

        h.calls.removeAll()
        h.update(baseData([
            "mode": .string("video"),
            "hasActiveVideos": .bool(true),
            "hasMainVideo": .bool(true),
            "isFullScreen": .bool(true),
            "hideParticipants": .bool(true),
            "isConference": .bool(true),
            "encryptionKeyEmoji": .list([.string("🚀"), .string("🎯"), .string("🔥"), .string("💎")]),
            "tooltipSpeaker": .record([
                "peerId": .string("101"),
                "name": .string("Alice"),
                "avatar": .string("peer:101"),
                "endpoint": .string("ep1"),
                "audioLevel": .double(0.2),
                "activityColor": .string("green"),
            ]),
        ]))
        try h.tap("hide-peers-btn")
        try h.tap("pin-window-btn")
        try h.tap("settings-btn")
        XCTAssertTrue(h.runtime.handle("zoomWindow"))
        try h.tap("conference-key-pill")
        try h.tap("speaking-tooltip")
        XCTAssertEqual(h.calls, [
            "togglePeersHidden",
            "setWindowPinned:true",
            "ui.toast:VoiceChat.Tooltip.PinWindow",
            "openSettings:settings-btn",
            "zoomWindow",
            "setShowConferenceKey:true",
            "focusVideo:ep1",
        ])

        h.calls.removeAll()
        h.update(baseData([
            "windowPinned": .bool(true),
            "isConference": .bool(true),
            "showConferenceKey": .bool(true),
            "encryptionKeyEmoji": .list([.string("🚀"), .string("🎯"), .string("🔥"), .string("💎")]),
        ]))
        try h.tap("pin-window-btn")
        try h.tap("conference-key-close")
        try h.tap("conference-key-backdrop")
        XCTAssertEqual(h.calls, [
            "setWindowPinned:false",
            "ui.toast:VoiceChat.Tooltip.UnpinWindow",
            "setShowConferenceKey:false",
            "setShowConferenceKey:false",
        ])
    }

    func testVideoTilesParticipantsMessagesAndPagination() throws {
        let tileNormal = Value.record([
            "key": .string("101_ep1"),
            "endpoint": .string("ep1"),
            "peerId": .string("101"),
            "name": .string("Alice"),
            "isMuted": .bool(false),
            "isSpeaking": .bool(true),
            "mutedByYou": .bool(false),
            "isFocused": .bool(true),
            "isPinned": .bool(false),
            "isAlone": .bool(false),
            "isStream": .bool(false),
            "isScreencast": .bool(false),
            "selfPresentation": .bool(false),
            "isPaused": .bool(false),
            "x": .double(0),
            "y": .double(0),
            "w": .double(300),
            "h": .double(200),
        ])
        let tilePinned = Value.record([
            "key": .string("102_ep2"),
            "endpoint": .string("ep2"),
            "peerId": .string("102"),
            "name": .string("Bob"),
            "isMuted": .bool(true),
            "isSpeaking": .bool(false),
            "mutedByYou": .bool(false),
            "isFocused": .bool(true),
            "isPinned": .bool(true),
            "isAlone": .bool(false),
            "isStream": .bool(false),
            "isScreencast": .bool(true),
            "selfPresentation": .bool(true),
            "isPaused": .bool(false),
            "x": .double(0),
            "y": .double(0),
            "w": .double(300),
            "h": .double(200),
        ])
        let activeMember = Value.record([
            "key": .string("101"),
            "peerId": .string("101"),
            "title": .string("Alice"),
            "compactTitle": .string("Alice"),
            "avatar": .string("peer:101"),
            "isActive": .bool(true),
            "isVertical": .bool(false),
            "endpoint": .string(""),
            "isSpeaking": .bool(true),
            "mutedByYou": .bool(false),
            "speakingBlob": .bool(true),
            "audioLevel": .double(0.2),
            "activityColor": .string("green"),
            "statusText": .string("speaking"),
            "statusColor": .string("green"),
            "volumeText": .string("150%"),
            "volumeColor": .string("green"),
            "statusIcons": .list([]),
            "videoBoxIcons": .list([]),
            "buttonIcon": .string("gc.smallSpeaking"),
            "canManageAction": .bool(true),
            "canInviteAction": .bool(false),
            "badge": .string(""),
            "mark": .string(""),
            "markWidth": .int(16),
            "drawLine": .bool(true),
        ])
        let invitedMember = Value.record([
            "key": .string("103"),
            "peerId": .string("103"),
            "title": .string("Charlie"),
            "compactTitle": .string("Charlie"),
            "avatar": .string("peer:103"),
            "isActive": .bool(false),
            "isVertical": .bool(false),
            "endpoint": .string(""),
            "isSpeaking": .bool(false),
            "mutedByYou": .bool(false),
            "speakingBlob": .bool(false),
            "audioLevel": .double(0),
            "activityColor": .string("accent"),
            "statusText": .string("recently"),
            "statusColor": .string("secondary"),
            "volumeText": .string(""),
            "volumeColor": .string("secondary"),
            "statusIcons": .list([]),
            "videoBoxIcons": .list([]),
            "buttonIcon": .string("gc.invite"),
            "canManageAction": .bool(false),
            "canInviteAction": .bool(true),
            "badge": .string(""),
            "mark": .string(""),
            "markWidth": .int(16),
            "drawLine": .bool(false),
        ])
        let verticalMember = Value.record([
            "key": .string("104_ep4"),
            "peerId": .string("104"),
            "title": .string("Dana"),
            "compactTitle": .string("Dana"),
            "avatar": .string("peer:104"),
            "isActive": .bool(true),
            "isVertical": .bool(true),
            "endpoint": .string("ep4"),
            "isSpeaking": .bool(false),
            "mutedByYou": .bool(false),
            "speakingBlob": .bool(false),
            "audioLevel": .double(0),
            "activityColor": .string("accent"),
            "statusText": .string("listening"),
            "statusColor": .string("secondary"),
            "volumeText": .string(""),
            "volumeColor": .string("secondary"),
            "statusIcons": .list([]),
            "videoBoxIcons": .list([.string("gc.videoBoxUnmuted")]),
            "buttonIcon": .string(""),
            "canManageAction": .bool(false),
            "canInviteAction": .bool(false),
            "badge": .string(""),
            "mark": .string(""),
            "markWidth": .int(16),
            "drawLine": .bool(false),
        ])
        let messageItem = Value.record([
            "id": .string("m1"),
            "authorId": .string("101"),
            "authorName": .string("Alice"),
            "avatar": .string("peer:101"),
            "text": .string("Hi team"),
            "spans": .list([.record(["text": .string("Hi team")])]),
        ])
        let h = try Harness(self, initial: baseData([
            "mode": .string("video"),
            "hasMainVideo": .bool(true),
            "videoTiles": .list([tileNormal, tilePinned]),
            "members": .list([activeMember, invitedMember, verticalMember]),
            "messages": .list([messageItem]),
            "captionText": .string("Alice: Hello everyone"),
        ]))

        XCTAssertNotNil(h.ids()["caption-panel"])
        try h.tap("video-tile-ep1")
        try h.menu("video-tile-ep1")
        try h.tap("video-back-ep1")
        try h.tap("video-pin-ep1")
        try h.tap("video-tile-ep2")
        try h.tap("video-pin-ep2")
        try h.tap("stop-self-presentation")
        try h.tap("invite-members-row")
        try h.tap("peer-101")
        try h.tap("peer-action-101")
        try h.tap("peer-action-103")
        try h.tap("peer-104_ep4")
        try h.menu("peer-104_ep4")
        try h.tap("message-m1")
        XCTAssertTrue(h.runtime.handle("scrollEnd"))

        XCTAssertEqual(h.calls, [
            "focusVideo:ep1",
            "openPeerMenu:101",
            "focusVideo:",
            "pinVideo:ep1",
            "unpinVideo",
            "cancelShareScreencast",
            "inviteMembers",
            "openPeerMenu:101",
            "openPeerMenu:101",
            "invitePeer:103",
            "focusVideo:ep4",
            "openPeerMenu:104",
            "openPeerMenu:101",
            "loadMore",
        ])

        h.calls.removeAll()
        h.update(baseData(["isConference": .bool(true), "canInvite": .bool(true)]))
        try h.tap("invite-members-row")
        try h.tap("share-invite-row")
        XCTAssertEqual(h.calls, ["inviteMembers", "shareInviteLinks"])

        h.update(baseData(["hasMainVideo": .bool(true), "videoLimitPlaceholder": .bool(true), "videoLimitAvatar": .string("peer:200")]))
        XCTAssertNotNil(h.ids()["video-limit-placeholder"])
    }
}
