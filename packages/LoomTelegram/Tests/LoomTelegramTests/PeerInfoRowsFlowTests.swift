import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomUI
import LoomTelegram

// Legacy behaviour (S-409, TextAndLabelItem rows of the profile info card):
// - each row: lowercased gray label over the value text; rows of one card share the card, a separator under every row but the last
// - a content update draws at once like legacy rows; only the business hours expand/collapse animates the rows (resizeDuration > 0)
// - a double click on a value without detected links (phone, username, birthday, address) selects the whole value (TextViewLayout.selectWholeText = !detectLinks)
// - phone: copy button copies +number (a +888 number opens its Fragment page); the menu has Copy and, for +888, the anonymous number info
// - username: links open the Fragment page of a collectible username or copy it; a QR button opens the QR studio; no copy button
// - bio: links, mentions and hashtags open in the app; more than three lines show "more", which expands the row
// - birthday: a gift button when the birthday is today or soon
// - right click shows the row's legacy menu (Copy, Translate for the bio); the host keeps it on the table row
// - a click on a row runs its action (the group/channel link row opens Share); action rows (Add Contact, Block User, Report Reaction) are one title each

final class PeerInfoRowsFlowTests: XCTestCase {
    private static let legacyTopicAddressBehaviors = [
        "A topic with an address shows one Share Link card with the accent label, plain URL and copy button. It has no QR code or text selection and disappears when there is no address record.",
        "Clicking the URL text or the card requests the existing Share Link modal for the displayed URL. If the modal is unavailable, nothing opens. The URL has no independent navigation handler.",
        "The copy button grows on press, copies the entire displayed URL and shows the existing Link Copied toast. Right-click and Control-click ask for the legacy Copy Link menu, whose item uses the same copy callback.",
        "Sharing and copying have no confirmation, validation, server request or profile state update. A new address replaces the displayed URL on the same card.",
    ]

    func testTopicAddressCardRoutesShareCopyAndContextMenu() throws {
        let behaviors = Self.legacyTopicAddressBehaviors
        let privateURL = "https://t.me/c/7770204/42"
        let publicURL = "https://t.me/labforum/42"
        func address(_ url: String) -> Value {
            row(0, [
                "kind": "topicAddress", "label": "share link", "labelColor": "#2481ccff", "plain": .string(url),
                "spans": .list([.record(["text": .string(url), "color": "#171717ff"])]),
                "button": "copy", "buttonLabel": "Copy, share link", "selectable": .bool(false), "border": .bool(false),
            ])
        }

        let runtime = try runtime([address(privateURL)])
        let topic = try XCTUnwrap(element(runtime, "r0"))
        XCTAssertEqual(topic.frame, CGRect(x: 0, y: 0, width: 380, height: 57), behaviors[0])
        XCTAssertNil(descendant(topic) { $0.kind == .rect }, behaviors[0])
        XCTAssertNil(element(runtime, "qr:r0"), behaviors[0])
        let label = try XCTUnwrap(descendant(topic) { $0.style.text == "share link" })
        XCTAssertEqual(label.style.foreground, ColorRef(string: "#2481ccff"), behaviors[0])
        XCTAssertEqual(topic.style.pressOpacity, 1, behaviors[1])

        func exerciseActions(for url: String) throws {
            let value = try XCTUnwrap(descendant(topic) { $0.style.accessibilityLabel == "share link" })
            let spans = LoomSpans.parse(value.style.spans)
            XCTAssertEqual(spans.string, url, behaviors[0])
            XCTAssertEqual(spans.runs.first?.color, ColorRef(string: "#171717ff"), behaviors[0])
            XCTAssertFalse(value.style.selectable, behaviors[0])
            XCTAssertTrue(spans.links.isEmpty, behaviors[1])
            XCTAssertNil(value.style.onTap, behaviors[1])
            let tapTarget = sequence(first: value, next: { $0.parent }).first { $0.style.onTap != nil }
            XCTAssertTrue(tapTarget === topic, behaviors[1])
            XCTAssertEqual(value.style.accessibilityValue, .string(url), behaviors[0])

            runtime.perform(action: try XCTUnwrap(topic.style.onTap), on: topic)
            XCTAssertEqual(calls, [["button", "0", "row"]], behaviors[1])
            let copy = try XCTUnwrap(element(runtime, "copy:r0"))
            XCTAssertEqual(copy.style.accessibilityLabel, "Copy, share link", behaviors[2])
            XCTAssertEqual(copy.style.pressScale, 1.03, accuracy: 0.001, behaviors[2])
            runtime.perform(action: try XCTUnwrap(copy.style.onTap), on: copy)
            runtime.perform(action: try XCTUnwrap(topic.style.onMenu), on: topic)
            XCTAssertEqual(calls, [["button", "0", "row"], ["button", "0", "copy"], ["button", "0", "menu"]], behaviors[2])
            XCTAssertEqual(runtime.value(of: "data"), card([address(url)], [:]), behaviors[3])
            calls.removeAll()
        }

        try exerciseActions(for: privateURL)
        runtime.set("data", card([address(publicURL)], [:]))
        layout(runtime)
        XCTAssertTrue(element(runtime, "r0") === topic, behaviors[3])
        try exerciseActions(for: publicURL)
        runtime.set("data", card([], [:]))
        layout(runtime)
        XCTAssertNil(element(runtime, "r0"), behaviors[0])
        XCTAssertTrue(calls.isEmpty, behaviors[3])
    }

    private static let legacyGroupAndChannelBehaviors = [
        "Verification follows the info card, or stands alone if the card is empty. It keeps the gray Telegram badge or custom emoji, gray text, detected URL links and the inline text menu for Copy, Copy Link and Translate where available. The footer has no row tap, selection or separate row menu. Profile color affects the info card and leaves the footer at its legacy inks.",
        "A linked group shows its community. Cached peer and linked-chat updates replace the placeholder with the title, chat count and 36 pt stacked avatar, keeping the same 50 pt row and chevron. Tap or accessible press opens that community.",
        "A linked group admin can remove the group. The red row has no icon or chevron and calls the legacy confirmation. Cancel leaves the link intact. Confirm unlinks the group. Failure shows the existing error and keeps the link. Success refreshes both peers and removes the section with the next profile update.",
        "Group Stars balance opens the monetization screen with Stars enabled. Channel balance shows the available TON and Stars image and opens monetization with the legacy currency permissions.",
        "The channel manage card joins Administrators, Subscribers, Statistics when permitted, Balance when permitted and available, Removed Users and Recent Actions in that order. Positive counters appear for administrators, subscribers and removed users. Missing and zero counts leave the chevron. Legacy icons, theme colors, row positions and stable IDs survive updates.",
        "Manage taps open ChannelAdminsViewController, the members controller, boosts or statistics according to datacenter and permissions, the monetization tab, the blacklist, and the event log after its peer lookup. The navigation rows have no row menu, validation or confirmation and write no Loom state.",
        "A supported section replaces the whole legacy section. Existing card positions and section gaps stay in their order. Unsupported rows keep the whole section on the table.",
    ]

    func testChannelManageRowsKeepOrderCountersAndNavigation() throws {
        let behaviors = Self.legacyGroupAndChannelBehaviors
        let records = [
            (8, "Administrators", "7", "ChannelAdminsViewController"),
            (10, "Subscribers", "1234", "ChannelMembersController"),
            (11, "Statistics", "", "ChannelStatsSegmentController"),
            (9, "Balance", "", "ChannelStatsSegmentController.monetization"),
            (12, "Removed Users", "12", "ChannelBlacklistController"),
            (13, "Recent Actions", "", "ChannelEventLogLoomController"),
        ]
        let next: Value = .record(["image": "next", "x": 359, "y": 14, "width": 7, "height": 12])
        let balance: Value = .record(["image": "peerRows:balance:9:#757575ff:2.5:1,234", "x": 257, "y": 11, "width": 96, "height": 16])
        func record(_ index: Int, counter: String, position: Int? = nil) -> Value {
            let (id, title, _, _) = records[index]
            let value: Value = counter.isEmpty ? .null : .record([
                "text": .string(counter), "color": "#757575ff", "size": 14, "x": 321, "y": 11, "width": 32, "height": 17,
            ])
            return botAction(id, position ?? index, title, color: "#171717ff", leadingIcon: "peerRows:action:\(id):#2481ccff", details: [
                "next": next, "value": value, "valueImage": id == 9 ? balance : .null,
                "border": .bool(index < records.count - 1), "borderWidth": 318,
                "topRadius": index == 0 ? 26 : 0, "bottomRadius": index == records.count - 1 ? 26 : 0,
            ])
        }

        let rows = records.enumerated().map { record($0.offset, counter: $0.element.2) }
        var destinations: [String] = []
        var visibleRows = Array(records.indices)
        let runtime = try runtime(rows, buttonRows: { args in
            if args.count == 2, let index = args[0].asInt, visibleRows.indices.contains(index), args[1] == "row" {
                destinations.append(records[visibleRows[index]].3)
            }
            return nil
        })
        var originals: [Element] = []
        for (index, entry) in records.enumerated() {
            let (id, title, counter, _) = entry
            let key = "r\(id)"
            let row = try assertBotAction(runtime, id: key, title: title, color: "#171717ff",
                                          icon: "peerRows:action:\(id):#2481ccff", message: behaviors[4])
            originals.append(row)
            XCTAssertEqual(docFrame(row), CGRect(x: 0, y: index * 41, width: 380, height: 41), behaviors[4])
            XCTAssertEqual(descendant(row) { $0.kind == .rect } != nil, index < records.count - 1, behaviors[4])
            XCTAssertEqual(element(runtime, "next:" + key)?.style.image, "next", behaviors[4])
            XCTAssertEqual(element(runtime, "next:" + key)?.frame, CGRect(x: 359, y: 14, width: 7, height: 12), behaviors[4])
            if id == 9 {
                XCTAssertEqual(element(runtime, "value:" + key)?.style.image, "peerRows:balance:9:#757575ff:2.5:1,234", behaviors[3])
            } else if counter.isEmpty {
                XCTAssertNil(element(runtime, "value:" + key), behaviors[4])
            } else {
                XCTAssertEqual(row.style.accessibilityValue, .string(counter), behaviors[4])
                XCTAssertEqual(element(runtime, "value:" + key)?.frame.maxX, 353, behaviors[4])
            }
            XCTAssertNil(row.style.onMenu, behaviors[5])
            runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        }
        XCTAssertEqual(destinations, records.map { $0.3 }, behaviors[5])
        XCTAssertEqual(calls, records.indices.map { ["button", String($0), "row"] }, behaviors[5])
        XCTAssertEqual(runtime.value(of: "data"), card(rows, [:]), behaviors[5])
        runtime.set("data", card(records.indices.map { record($0, counter: $0 == 1 ? "1235" : "") }, [:]))
        layout(runtime)
        for (index, entry) in records.enumerated() {
            XCTAssertTrue(element(runtime, "r\(entry.0)") === originals[index], behaviors[4])
        }
        XCTAssertEqual(element(runtime, "r10")?.style.accessibilityValue, .string("1235"), behaviors[4])
        for id in ["r8", "r12"] {
            XCTAssertNil(element(runtime, "value:" + id), behaviors[4])
            XCTAssertNotNil(element(runtime, "next:" + id), behaviors[4])
        }
        visibleRows = [0, 1, 4, 5]
        let compactRows = visibleRows.enumerated().map { record($0.element, counter: "", position: $0.offset) }
        runtime.set("data", card(compactRows, [:]))
        layout(runtime)
        XCTAssertNil(element(runtime, "r11"), behaviors[4])
        XCTAssertNil(element(runtime, "r9"), behaviors[4])
        let removed = try XCTUnwrap(element(runtime, "r12"))
        XCTAssertTrue(removed === originals[4], behaviors[4])
        XCTAssertEqual(docFrame(removed).minY, 82, behaviors[4])
        runtime.perform(action: try XCTUnwrap(removed.style.onTap), on: removed)
        XCTAssertEqual(destinations.last, "ChannelBlacklistController", behaviors[5])
        XCTAssertEqual(calls.last, ["button", "2", "row"], behaviors[5])
    }

    func testGroupCommunityUpdatesAndDelegatesRemoval() throws {
        let behaviors = Self.legacyGroupAndChannelBehaviors
        func community(title: String, subtitle: String, loaded: Bool) -> Value {
            .record([
                "id": "r36", "kind": "community", "index": 0, "height": 50,
                "title": .record(["text": .string(title), "x": 60, "y": 8, "width": 160, "height": 16, "size": 13, "color": "#171717ff"]),
                "subtitle": .record(["text": .string(subtitle), "x": 60, "y": 26, "width": 160, "height": 16, "size": 13, "color": "#757575ff"]),
                "avatar": loaded ? .record(["image": "peer:54321", "size": 36, "x": 14, "y": 7, "stackWidth": 54, "stackHeight": 54]) : .null,
                "next": .record(["image": "peerRows:communityNext", "x": 359, "y": 19, "width": 7, "height": 12]),
                "border": .bool(true), "borderX": 14, "borderWidth": 352, "topRadius": 26, "bottomRadius": 0,
            ])
        }
        let title = "Remove Group From Community"
        let remove = botAction(37, 1, title, color: "#ed4a48ff", details: ["topRadius": 0])
        let runtime = try runtime([community(title: "Community", subtitle: "Community", loaded: false), remove])
        let link = try XCTUnwrap(element(runtime, "r36"))
        let unlink = try assertBotAction(runtime, id: "r37", title: title, color: "#ed4a48ff", message: behaviors[2])
        XCTAssertEqual(link.style.accessibilityLabel, "Community", behaviors[1])
        XCTAssertNil(element(runtime, "avatar:r36"), behaviors[1])
        XCTAssertNil(element(runtime, "next:r37"), behaviors[2])
        XCTAssertNil(element(runtime, "icon:r37"), behaviors[2])
        XCTAssertEqual(docFrame(unlink).minY, docFrame(link).maxY, behaviors[6])
        XCTAssertEqual(link.frame, CGRect(x: 0, y: 0, width: 380, height: 50), behaviors[1])
        XCTAssertEqual(link.style.corners, .record(["topLeading": 26, "topTrailing": 26, "bottomLeading": 0, "bottomTrailing": 0]), behaviors[6])
        XCTAssertEqual(descendant(link) { $0.kind == .rect }?.frame, CGRect(x: 14, y: 49, width: 352, height: 1), behaviors[6])
        runtime.set("data", card([community(title: "Lab Community", subtitle: "Community with 3 chats", loaded: true), remove], [:]))
        layout(runtime)
        XCTAssertTrue(element(runtime, "r36") === link, behaviors[1])
        XCTAssertEqual(link.style.accessibilityLabel, "Lab Community", behaviors[1])
        XCTAssertEqual(link.style.accessibilityRole, "button", behaviors[1])
        XCTAssertEqual(link.style.accessibilityValue, .string("Community with 3 chats"), behaviors[1])
        XCTAssertEqual(element(runtime, "avatar:r36")?.frame, CGRect(x: 14, y: 7, width: 36, height: 36), behaviors[1])
        XCTAssertEqual(element(runtime, "stack:r36")?.style.image, "icon.communityAvatarStack", behaviors[1])
        XCTAssertEqual(element(runtime, "next:r36")?.frame, CGRect(x: 359, y: 19, width: 7, height: 12), behaviors[1])
        XCTAssertNil(link.style.onMenu, behaviors[1])
        runtime.perform(action: try XCTUnwrap(link.style.onTap), on: link)
        runtime.perform(action: try XCTUnwrap(unlink.style.onTap), on: unlink)
        XCTAssertEqual(calls, [["button", "0", "row"], ["button", "1", "row"]], behaviors[2])
        layout(runtime)
        XCTAssertTrue(element(runtime, "r36") === link, behaviors[2])
        XCTAssertTrue(element(runtime, "r37") === unlink, behaviors[2])
        runtime.set("data", card([], [:]))
        layout(runtime)
        XCTAssertNil(element(runtime, "r36"), behaviors[2])
        XCTAssertNil(element(runtime, "r37"), behaviors[2])
        XCTAssertEqual(calls.count, 2, behaviors[2])
    }

    func testGroupBalanceAndProfileVerificationFooters() throws {
        let behaviors = Self.legacyGroupAndChannelBehaviors
        let balance = botAction(11, 0, "Balance", color: "#171717ff", leadingIcon: "peerRows:action:11:#2481ccff", details: [
            "next": .record(["image": "next", "x": 359, "y": 14, "width": 7, "height": 12]),
            "valueImage": .record(["image": "peerRows:balance:11:#757575ff:1,234", "x": 273, "y": 11, "width": 80, "height": 16]),
        ])
        let group = try runtime([balance])
        let balanceRow = try XCTUnwrap(element(group, "r11"))
        XCTAssertEqual(element(group, "value:r11")?.style.image, "peerRows:balance:11:#757575ff:1,234", behaviors[3])
        group.perform(action: try XCTUnwrap(balanceRow.style.onTap), on: balanceRow)
        XCTAssertEqual(calls, [["button", "0", "row"]], behaviors[3])

        for isGroup in [true, false] {
            calls.removeAll()
            let body = isGroup ? " This group was verified by Telegram." : " Verified by Lab Verifier. See "
            let emojiId = isGroup ? "541" : "9410"
            var spans: [Value] = [.record(["text": "🤡", "emoji": .string(emojiId)]), .record(["text": .string(body), "color": "#757575ff"])]
            if !isGroup {
                spans.append(.record(["text": "https://telegram.org", "link": "1:0", "color": "#757575ff", "underline": .bool(true)]))
            }
            let id = isGroup ? "r9" : "r26"
            let footer: Value = .record([
                "id": .string(id), "kind": "footer", "index": isGroup ? 0 : 1, "height": 43, "fontSize": 13,
                "textX": 14, "textY": 9, "textWidth": 352, "textHeight": 32, "spans": .list(spans),
            ])
            let runtime = try runtime(isGroup ? [footer] : [row(0), footer], cardStyle: ["separator": "#ffffff26", "icon": "white", "fill": "#445566ff"])
            let verification = try XCTUnwrap(element(runtime, id))
            let footerTop: CGFloat = isGroup ? 0 : docFrame(try XCTUnwrap(element(runtime, "r0"))).maxY
            XCTAssertEqual(docFrame(verification).minY, footerTop, behaviors[0])
            XCTAssertNil(verification.style.background, behaviors[0])
            XCTAssertNil(verification.style.onTap, behaviors[0])
            let text = try XCTUnwrap(descendant(verification) { $0.kind == .text })
            let rich = LoomSpans.parse(text.style.spans)
            XCTAssertEqual(rich.emojis.map(\.id), [emojiId], behaviors[0])
            XCTAssertEqual(rich.string, "🤡" + body + (isGroup ? "" : "https://telegram.org"), behaviors[0])
            XCTAssertEqual(rich.runs.last?.color, ColorRef(string: "#757575ff"), behaviors[0])
            XCTAssertFalse(text.style.selectable, behaviors[0])
            XCTAssertNil(text.style.onMenu, behaviors[0])
            XCTAssertNotNil(text.style.onLink, behaviors[0])
            for link in rich.links {
                runtime.perform(action: try XCTUnwrap(text.style.onLink), on: text, arguments: [.string(link.target)])
            }
            XCTAssertEqual(calls, isGroup ? [] : [["link", "1:0"]], behaviors[0])
        }
    }

    private static let legacyUserExtraSectionBehaviors = [
        "The unofficial-client flag adds a standalone warning outside edit mode, after the personal channel if present. The localized warning and its red inline icon wrap together at the row insets, with a whole-row static text label that omits the icon.",
        "The warning has no action, selection, link, menu, validation, confirmation or state change.",
        "The personal channel is a standalone section outside edit mode. The heading and optional formatted subscriber count sit above the 26 pt rounded card, outside its hit area. The card shows the 50 pt avatar, single-line title, optional two-line last-message preview and right-aligned date.",
        "The card scales up and uses the legacy highlight when pressed. Mouse and VoiceOver press run the same row action once per press, opening the personal channel chat. The accessible button speaks the channel title and, when present, the preview and date. The header, avatar and preview have no independent action or selection. The tap performs no validation, confirmation, server mutation or Loom state change.",
        "Published channel history and subscriber changes update the same card, and the date uses a 0.2 second fade when introduced. A loaded empty channel has no preview or date. Absence of the channel or warning removes its row.",
        "Loading without a message shows two shimmer pills in the card (the preview line at 72,32 200x13 and the date at the trailing edge 61 pt in, 50x13), cut to half-height corners, and no preview or date.",
        "A verified, scam, fake, premium or emoji-status channel shows the big status control 2 pt after the title and 1 pt above it, in the accent colour.",
        "The preview keeps the chat list text formatting: custom emoji, media labels, spoilers and styles are drawn from the same attributed text, without links or selection, two lines at most.",
        "On a profile colour the card has no own fill (the per-card gradient is underneath) and its press highlight is legacy's white 10 % overlay over that gradient, the headings, preview and date take the profile label colour and the title is white.",
    ]

    func testUnofficialWarningKeepsInlineIconAndPassiveAccessibility() throws {
        let behaviors = Self.legacyUserExtraSectionBehaviors
        let warning = "Alice uses an unofficial Telegram client."
        let record: Value = .record([
            "id": "r205", "kind": "unofficialWarning", "height": 67,
            "textX": 14, "textY": 12, "textWidth": 352, "textHeight": 43,
            "spans": .list([.record(["text": .string("🤡 " + warning), "host": "warning/caption", "gen": 1])]),
            "icon": .record(["image": "peerRows:warning:#ff3530ff", "x": 13, "y": 10, "width": 24, "height": 21]),
        ])
        let runtime = try runtime([personalChannelRecord(), record, row(0)])
        let state = runtime.value(of: "data")
        let channel = try XCTUnwrap(element(runtime, "r206"))
        let warningRow = try XCTUnwrap(element(runtime, "r205"))
        let text = try XCTUnwrap(element(runtime, "text:r205"))
        let spans = LoomSpans.parse(text.style.spans)
        let icon = try XCTUnwrap(element(runtime, "icon:r205"))
        XCTAssertEqual(docFrame(warningRow), CGRect(x: 0, y: docFrame(channel).maxY, width: 380, height: 67), behaviors[0])
        XCTAssertEqual(element(runtime, "r0").map(docFrame)?.minY, docFrame(warningRow).maxY, behaviors[0])
        XCTAssertEqual(text.frame, CGRect(x: 14, y: 12, width: 352, height: 43), behaviors[0])
        XCTAssertEqual(text.style.lineLimit, 0, behaviors[0])
        XCTAssertEqual(spans.string, "🤡 " + warning, behaviors[0])
        XCTAssertTrue(spans.emojis.isEmpty, behaviors[0])
        XCTAssertEqual(text.style.spans, .list([.record(["text": .string("🤡 " + warning), "host": "warning/caption", "gen": 1])]), behaviors[0])
        XCTAssertEqual(icon.frame, CGRect(x: 13, y: 10, width: 24, height: 21), behaviors[0])
        XCTAssertEqual(icon.kind, .media, behaviors[0])
        XCTAssertEqual(icon.style.image, "peerRows:warning:#ff3530ff", behaviors[0])
        XCTAssertEqual(warningRow.style.accessibilityRole, "none", behaviors[0])
        XCTAssertEqual(warningRow.style.accessibilityLabel, "", behaviors[0])
        XCTAssertEqual(warningRow.style.accessibilityValue, .null, behaviors[0])
        XCTAssertEqual(text.style.accessibilityRole, "none", behaviors[0])
        XCTAssertEqual(icon.style.accessibilityRole, "none", behaviors[0])
        for element in [warningRow, text, icon] {
            XCTAssertNil(element.style.onTap, behaviors[1])
            XCTAssertNil(element.style.onLink, behaviors[1])
            XCTAssertNil(element.style.onMenu, behaviors[1])
            XCTAssertNil(element.style.onLongPress, behaviors[1])
            XCTAssertFalse(element.style.selectable, behaviors[1])
        }
        XCTAssertTrue(calls.isEmpty, behaviors[1])
        XCTAssertEqual(runtime.value(of: "data"), state, behaviors[1])

        runtime.set("data", card([personalChannelRecord(), row(0)], [:]))
        layout(runtime)
        XCTAssertNil(element(runtime, "r205"), behaviors[4])
        XCTAssertNotNil(element(runtime, "r206"), behaviors[4])

        runtime.set("data", card([record], ["icon": "white"]))
        layout(runtime)
        let restored = try XCTUnwrap(element(runtime, "r205"))
        XCTAssertEqual(restored.style.accessibilityRole, "none", behaviors[0])
        XCTAssertNotNil(element(runtime, "icon:r205"), behaviors[0])
    }

    func testPersonalChannelUsesLegacyButtonAndRespondsToHistoryUpdates() throws {
        let behaviors = Self.legacyUserExtraSectionBehaviors
        let preview = "A field report from the lab with updates from the team."
        let date = "Nov 23"
        let runtime = try runtime([personalChannelRecord()])
        let id = "r206"
        let row = try XCTUnwrap(element(runtime, id))
        let button = try XCTUnwrap(element(runtime, "card:" + id))
        let header = try XCTUnwrap(element(runtime, "header:" + id))
        let avatar = try XCTUnwrap(element(runtime, "avatar:" + id))
        let title = try XCTUnwrap(element(runtime, "title:" + id))
        XCTAssertEqual(row.frame, CGRect(x: 0, y: 0, width: 380, height: 98), behaviors[2])
        XCTAssertEqual(header.frame, CGRect(x: 14, y: 4, width: 115, height: 14), behaviors[2])
        XCTAssertEqual(header.style.text, "PERSONAL CHANNEL", behaviors[2])
        XCTAssertEqual(button.frame, CGRect(x: 0, y: 29, width: 380, height: 69), behaviors[2])
        XCTAssertEqual(button.style.cornerRadius, 26, behaviors[2])
        XCTAssertEqual(avatar.frame, CGRect(x: 12, y: 10, width: 50, height: 50), behaviors[2])
        XCTAssertEqual(avatar.style.image, "peer:42", behaviors[2])
        XCTAssertEqual(title.frame, CGRect(x: 72, y: 10, width: 110, height: 16), behaviors[2])
        XCTAssertEqual(LoomSpans.plainText(title.style.spans), "Lab Dispatches", behaviors[2])
        XCTAssertEqual(title.style.accessibilityRole, "none", behaviors[3])
        XCTAssertNil(row.style.onTap, behaviors[3])
        XCTAssertNil(header.style.onTap, behaviors[3])
        XCTAssertEqual(header.style.accessibilityRole, "none", behaviors[3])
        XCTAssertEqual(button.style.accessibilityRole, "none", behaviors[3])
        XCTAssertEqual(button.style.accessibilityLabel, "", behaviors[3])
        XCTAssertEqual(button.style.accessibilityValue, .null, behaviors[3])
        XCTAssertEqual(button.style.pressScale, 1.03, accuracy: 0.001, behaviors[3])
        XCTAssertEqual(button.style.pressColor, ColorRef(string: "#eeeeeeff"), behaviors[3])
        XCTAssertEqual(button.style.background, ColorRef(string: "#ffffffff"), behaviors[3])
        for field in ["subscribers", "preview", "date"] {
            XCTAssertNil(element(runtime, field + ":" + id), behaviors[4])
        }

        runtime.set("data", card([personalChannelRecord(preview: preview, date: date, subscribers: "1,234 subscribers")], [:]))
        layout(runtime)
        let updatedButton = try XCTUnwrap(element(runtime, "card:" + id))
        let subscribers = try XCTUnwrap(element(runtime, "subscribers:" + id))
        let previewText = try XCTUnwrap(element(runtime, "preview:" + id))
        let dateText = try XCTUnwrap(element(runtime, "date:" + id))
        XCTAssertTrue(updatedButton === button, behaviors[4])
        XCTAssertEqual(subscribers.style.text, "1,234 subscribers", behaviors[2])
        XCTAssertEqual(subscribers.frame, CGRect(x: 258, y: 4, width: 108, height: 13), behaviors[2])
        XCTAssertEqual(subscribers.style.accessibilityRole, "none", behaviors[3])
        XCTAssertEqual(LoomSpans.parse(previewText.style.spans).string, preview, behaviors[2])
        XCTAssertTrue(LoomSpans.parse(previewText.style.spans).links.isEmpty, behaviors[7])
        XCTAssertEqual(previewText.style.lineLimit, 2, behaviors[2])
        XCTAssertEqual(previewText.frame, CGRect(x: 72, y: 29, width: 300, height: 32), behaviors[2])
        XCTAssertEqual(previewText.style.spans, .list([.record([
            "text": .string(preview), "host": "personal-channel/preview", "gen": 1,
        ])]), behaviors[2])
        XCTAssertEqual(previewText.style.accessibilityRole, "none", behaviors[3])
        XCTAssertEqual(LoomSpans.plainText(dateText.style.spans), date, behaviors[2])
        XCTAssertEqual(dateText.style.accessibilityRole, "none", behaviors[3])
        XCTAssertEqual(dateText.frame, CGRect(x: 326, y: 10, width: 40, height: 14), behaviors[2])
        XCTAssertEqual(dateText.style.keyframes?.values["opacity"], [0, 1], behaviors[4])
        XCTAssertEqual(dateText.style.keyframes?.duration, 0.2, behaviors[4])
        XCTAssertEqual(dateText.style.transition, "|fade", behaviors[4])
        XCTAssertEqual(dateText.style.animation, 0.2, accuracy: 0.001, behaviors[4])
        XCTAssertEqual(updatedButton.style.accessibilityValue, .null, behaviors[3])
        for child in [avatar, title, subscribers, previewText, dateText] {
            XCTAssertNil(child.style.onTap, behaviors[3])
            XCTAssertNil(child.style.onMenu, behaviors[3])
            XCTAssertNil(child.style.onLink, behaviors[3])
            XCTAssertFalse(child.style.selectable, behaviors[3])
        }

        let loaded = runtime.value(of: "data")
        let press = try XCTUnwrap(updatedButton.style.onTap)
        runtime.perform(action: press, on: updatedButton)
        XCTAssertEqual(calls, [["button", "0", "row"]], behaviors[3])
        runtime.perform(action: press, on: updatedButton)
        layout(runtime)
        XCTAssertEqual(calls, [["button", "0", "row"], ["button", "0", "row"]], behaviors[3])
        XCTAssertEqual(runtime.value(of: "data"), loaded, behaviors[3])

        runtime.set("data", card([personalChannelRecord(subscribers: "1,235 subscribers")], [:]))
        layout(runtime)
        XCTAssertTrue(element(runtime, "card:" + id) === button, behaviors[4])
        XCTAssertEqual(element(runtime, "subscribers:" + id)?.style.text, "1,235 subscribers", behaviors[4])
        XCTAssertNil(element(runtime, "date:" + id), behaviors[4])
        XCTAssertNil(element(runtime, "preview:" + id), behaviors[4])
        XCTAssertEqual(button.style.accessibilityValue, .null, behaviors[4])

        runtime.set("data", card([], [:]))
        layout(runtime)
        XCTAssertNil(element(runtime, id), behaviors[4])
        XCTAssertEqual(calls.count, 2, behaviors[4])
    }

    private func personalChannelRecord(preview: String? = nil, date: String? = nil, subscribers: String? = nil, previewSpans: [Value]? = nil,
                                       status: Bool = false, loading: Bool = false, colored: Bool = false) -> Value {
        let label = colored ? "#bdc9e5ff" : "#757575ff"
        func field(_ text: String, size: Value, x: Int, y: Int, width: Int, height: Int, color: String? = nil) -> Value {
            .record(["text": .string(text), "size": size, "color": .string(color ?? label), "x": .int(x), "y": .int(y),
                     "width": .int(width), "height": .int(height)])
        }
        func caption(_ text: String, id: String, x: Int, width: Int, height: Int) -> Value {
            let spans: Value = .list([.record([
                "text": .string(text), "host": .string(id), "gen": .int(colored ? 2 : 1),
            ])])
            return .record(["text": .string(text), "spans": spans, "x": .int(x), "y": 10,
                            "width": .int(width), "height": .int(height)])
        }
        return .record([
            "id": "r206", "index": 0, "kind": "personalChannel", "height": 98, "cardY": 29, "cardHeight": 69, "radius": 26,
            "background": colored ? "#00000000" : "#ffffffff", "pressColor": colored ? "#ffffff1a" : "#eeeeeeff",
            "header": field("PERSONAL CHANNEL", size: .double(11.5), x: 14, y: 4, width: 115, height: 14),
            "subscribers": subscribers.map { field($0, size: 11, x: 258, y: 4, width: 108, height: 13) } ?? .null,
            "avatar": .record(["image": "peer:42", "x": 12, "y": 10, "width": 50, "height": 50]),
            "title": caption("Lab Dispatches", id: "personal-channel/title", x: 72, width: 110, height: 16),
            "status": status ? .record(["image": "peerRowsStatus:42", "x": 184, "y": 9, "width": 20, "height": 20]) : .null,
            "preview": preview.map { text in
                .record(["text": .string(text), "spans": .list(previewSpans ?? [
                    .record(["text": .string(text), "host": "personal-channel/preview", "gen": .int(colored ? 2 : 1)]),
                ]), "tint": .string(label), "x": 72, "y": 29, "width": 300, "height": 32])
            } ?? .null,
            "date": date.map { caption($0, id: "personal-channel/date", x: 326, width: 40, height: 14) } ?? .null,
            "loading": loading ? .record(["textX": 72, "textY": 32, "textWidth": 200, "dateX": 319, "dateY": 10, "dateWidth": 50, "height": 13]) : .null,
        ])
    }

    func testPersonalChannelLoadingStatusRichPreviewAndProfileColour() throws {
        let behaviors = Self.legacyUserExtraSectionBehaviors
        let id = "r206"
        let runtime = try runtime([personalChannelRecord(loading: true)])
        let textPill = try XCTUnwrap(element(runtime, "loadingText:" + id))
        let datePill = try XCTUnwrap(element(runtime, "loadingDate:" + id))
        XCTAssertEqual(textPill.frame, CGRect(x: 72, y: 32, width: 200, height: 13), behaviors[5])
        XCTAssertEqual(datePill.frame, CGRect(x: 319, y: 10, width: 50, height: 13), behaviors[5])
        XCTAssertEqual(textPill.style.corners, .record(["all": .double(6.5), "curve": .string("continuous")]), behaviors[5])
        XCTAssertNil(element(runtime, "preview:" + id), behaviors[5])
        XCTAssertNil(element(runtime, "date:" + id), behaviors[5])
        XCTAssertNil(element(runtime, "status:" + id), behaviors[6])

        let emoji: [Value] = [
            .record(["text": "Field report ", "color": "#757575ff", "size": 13]),
            .record(["text": "🤡", "emoji": "777", "size": 13]),
            .record(["text": " soon", "color": "#757575ff", "size": 13, "spoiler": .bool(true)]),
        ]
        runtime.set("data", card([personalChannelRecord(preview: "Field report 🤡 soon", date: "Nov 23", previewSpans: emoji, status: true)], [:]))
        layout(runtime)
        XCTAssertNil(element(runtime, "loadingText:" + id), behaviors[5])
        XCTAssertNil(element(runtime, "loadingDate:" + id), behaviors[5])
        let status = try XCTUnwrap(element(runtime, "status:" + id))
        XCTAssertEqual(status.kind, .media, behaviors[6])
        XCTAssertEqual(status.style.image, "peerRowsStatus:42", behaviors[6])
        XCTAssertEqual(status.frame, CGRect(x: 184, y: 9, width: 20, height: 20), behaviors[6])
        XCTAssertNil(status.style.onTap, behaviors[3])
        let preview = try XCTUnwrap(element(runtime, "preview:" + id))
        let spans = LoomSpans.parse(preview.style.spans)
        XCTAssertEqual(spans.emojis.map(\.id), ["777"], behaviors[7])
        XCTAssertTrue(spans.links.isEmpty, behaviors[7])
        XCTAssertFalse(preview.style.selectable, behaviors[7])
        XCTAssertNil(preview.style.onLink, behaviors[7])
        XCTAssertEqual(preview.style.lineLimit, 2, behaviors[7])

        runtime.set("data", card([personalChannelRecord(preview: "Field report", date: "Nov 23", colored: true)], [:]))
        layout(runtime)
        let button = try XCTUnwrap(element(runtime, "card:" + id))
        XCTAssertEqual(button.style.background, ColorRef(string: "#00000000"), behaviors[8])
        XCTAssertEqual(button.style.pressColor, ColorRef(string: "#ffffff1a"), behaviors[8])
        XCTAssertEqual(element(runtime, "title:" + id)?.style.spans, .list([.record([
            "text": "Lab Dispatches", "host": "personal-channel/title", "gen": 2,
        ])]), behaviors[8])
        XCTAssertEqual(element(runtime, "header:" + id)?.style.foreground, ColorRef(string: "#bdc9e5ff"), behaviors[8])
        XCTAssertEqual(element(runtime, "date:" + id)?.style.spans, .list([.record([
            "text": "Nov 23", "host": "personal-channel/date", "gen": 2,
        ])]), behaviors[8])
        let recolored = try XCTUnwrap(element(runtime, "preview:" + id))
        XCTAssertEqual(recolored.style.foreground, ColorRef(string: "#bdc9e5ff"), behaviors[8])
        XCTAssertEqual(recolored.style.spans, .list([.record([
            "text": "Field report", "host": "personal-channel/preview", "gen": 2,
        ])]), behaviors[8])
        let press = try XCTUnwrap(button.style.onTap)
        runtime.perform(action: press, on: button)
        XCTAssertEqual(calls, [["button", "0", "row"]], behaviors[3])
    }

    private static let legacyBotSectionBehaviors = [
        "An eligible owner gets a standalone Invite to Bot action, with the blue title and accent-tinted Add To icon. The picker filters contacts, excludes the owner and bot, and caps recipients at ten. Confirmation validates recipients and ownership, sends inviteUsersToBot once per confirmation, closes with a success toast or keeps the picker open with the appropriate error toast.",
        "The public Affiliate Program action shows the precomposed affiliate icon, regular title, formatted commission and duration and gray chevron. Its action receives the cached program and opens its preview and existing join flow. The edit-only program management action stays in its legacy section with Edit Bot Username.",
        "Add To Group or Channel has an accent title and no icon. Its picker loads the selected chat and bot. Creator and eligible channel admin selections open the admin-rights modal, and other selections ask for confirmation before adding a member. The existing group/channel calls show progress, open the resulting chat on success and show the legacy alert on failure. Canceling leaves the profile unchanged.",
        "Add Bot to a Community appears in bot editing when there is no linked community. It has the accent title and Add To icon and opens the community picker for the bot. Existing linked-community actions stay in their legacy section.",
        "Invite, the affiliate/group block and the community block retain the legacy row keys and section boundaries. Affiliate precedes Add To Group when both are present, with a separator under the affiliate title. A standalone row keeps both rounded ends.",
        "The group and community explanations are nonselectable, noninteractive text footers below their cards. The enclosing row document has no separate footer fill or divider.",
        "On a colored profile the ordinary bot action rows retain their legacy title, icon, value, card, separator and press colors. Taps and accessibility presses use the existing row callback and make no Loom state changes.",
    ]

    private static let legacyBotBalanceAndPermissionBehaviors = [
        "Stars precedes TON when both revenue balances exist. Each row keeps its legacy id, title and leading icon, with the rendered currency value image 6 pt before the chevron and 2 pt above center. A standalone balance keeps both rounded ends, and a zero Stars balance still shows the currency image.",
        "Tapping Stars or TON calls its own legacy balance action. The action opens the corresponding monetization controller if its revenue context and controller exist. Each tap leaves the section state unchanged.",
        "The ALLOW ACCESS TO label precedes Emoji Status and Geolocation with their legacy ids. The header is passive, nonselectable and outside the card, with its text at the legacy insets. The switches use the legacy frames and leading icons without chevrons, and only the first row of a two-row card has a separator.",
        "Tapping the Emoji Status row or switch, or pressing the accessibility checkbox, requests revocation through the legacy action. The action checks that permission requests are active, suppresses duplicate requests, calls toggleBotEmojiStatusAccess(false) with progress, and alerts on an error. The rendered switch value stays on until the published cached flag changes, removing the row when permission is revoked.",
        "Tapping the Geolocation row or switch, or pressing the accessibility checkbox, calls the legacy location action, which toggles isAllowed in the local permissions cache, marks location as requested and preserves the emoji preference. The rendered switch and accessibility value follow the record. The location row and header stay visible when emoji access is revoked.",
    ]

    private static let legacyAgentSectionBehaviors = [
        "An agent bot with connected providers shows one card: each provider with its 30 pt emoji icon (or the accent initial tile), name, vendor line and the accent check on the selected one, then Model and Reasoning Effort with their values and chevrons, then Add Another Provider in accent with the add icon, and the delete-provider hint as a footer under the card.",
        "A tap on a provider selects it, Model and Reasoning Effort open the agent picker, Add opens the provider screen and Retry reloads the providers, each through the legacy row action once per tap. Right click on a provider shows its legacy Delete menu (the host keeps right clicks on the card).",
        "While providers load the card shows one grey, disabled Loading Providers row with a 20 pt grey spinner at the trailing inset; it has no highlight, and its tap reaches the library, which skips the action of a disabled row. A failed load shows the accent Retry row.",
        "VoiceOver: providers are radio buttons whose value is the selection and whose help is the vendor; the other rows are buttons.",
    ]

    func testAgentSectionRowsSelectionLoadingAndTaps() throws {
        let behaviors = Self.legacyAgentSectionBehaviors
        let provider = botAction(300, 0, "OpenAI", color: "#171717ff", details: [
            "titleX": 54, "titleY": 5, "height": 52,
            "leadingIcon": .record(["image": "peerRows:agentIcon:0:30:#2481ccff:OpenAI", "x": 14, "y": 11, "width": 30, "height": 30]),
            "subtitle": .record([
                "spans": .list([.record(["text": "OpenAI", "host": "info-text/0/agent-vendor", "gen": 1])]),
                "x": 54, "y": 29, "width": 46, "height": 17,
            ]),
            "check": .record(["on": .bool(true), "x": 352, "y": 18, "width": 14, "height": 14]),
            "accessibilityRole": "radioButton", "accessibilityValue": .bool(true), "accessibilityHelp": "OpenAI",
            "border": .bool(true), "bottomRadius": 0,
        ])
        let model = botAction(301, 1, "Model", color: "#171717ff", details: [
            "next": .record(["image": "next", "x": 359, "y": 14, "width": 7, "height": 12]),
            "value": .record(["text": "gpt-5", "size": 14, "color": "#757575ff", "x": 310, "y": 11, "width": 43, "height": 17]),
            "topRadius": 0, "bottomRadius": 0, "border": .bool(true),
        ])
        let add = botAction(302, 2, "Add Another Provider", leadingIcon: "peerRows:action:302:#2481ccff", details: ["topRadius": 0])
        let footer = botFooter(303, 3, "Right click a provider to delete it.")
        let runtime = try runtime([provider, model, add, footer])
        let row = try XCTUnwrap(element(runtime, "r300"))
        let icon = try XCTUnwrap(element(runtime, "icon:r300"))
        XCTAssertEqual(icon.style.image, "peerRows:agentIcon:0:30:#2481ccff:OpenAI", behaviors[0])
        XCTAssertEqual(icon.frame, CGRect(x: 14, y: 11, width: 30, height: 30), behaviors[0])
        let vendor = try XCTUnwrap(element(runtime, "subtitle:r300"))
        XCTAssertEqual(LoomSpans.parse(vendor.style.spans).string, "OpenAI", behaviors[0])
        XCTAssertEqual(vendor.frame, CGRect(x: 54, y: 29, width: 46, height: 17), behaviors[0])
        XCTAssertFalse(vendor.style.selectable, behaviors[1])
        XCTAssertNil(vendor.style.onTap, behaviors[1])
        XCTAssertEqual(vendor.style.accessibilityRole, "none", behaviors[3])
        let check = try XCTUnwrap(element(runtime, "check:r300"))
        XCTAssertEqual(check.style.image, "check", behaviors[0])
        XCTAssertEqual(check.frame, CGRect(x: 352, y: 18, width: 14, height: 14), behaviors[0])
        XCTAssertFalse(check.style.hidden, behaviors[0])
        XCTAssertEqual(row.style.accessibilityRole, "radioButton", behaviors[3])
        XCTAssertEqual(row.style.accessibilityValue, .bool(true), behaviors[3])
        XCTAssertEqual(row.style.accessibilityHelp, "OpenAI", behaviors[3])
        XCTAssertEqual(element(runtime, "value:r301")?.style.text, "gpt-5", behaviors[0])
        XCTAssertNotNil(element(runtime, "next:r301"), behaviors[0])
        _ = try assertBotAction(runtime, id: "r302", title: "Add Another Provider", icon: "peerRows:action:302:#2481ccff", message: behaviors[0])
        XCTAssertNotNil(element(runtime, "r303"), behaviors[0])
        for (index, id) in ["r300", "r301", "r302"].enumerated() {
            let target = try XCTUnwrap(element(runtime, id))
            runtime.perform(action: try XCTUnwrap(target.style.onTap), on: target)
            XCTAssertEqual(calls.last, ["button", "\(index)", "row"], behaviors[1])
        }
        XCTAssertNil(row.style.onMenu, behaviors[1])

        calls.removeAll()
        let loading = botAction(304, 0, "Loading Providers", color: "#757575ff", details: [
            "loading": .record(["x": 346, "y": 9, "color": "#a0a0a0ff"]), "pressColor": "",
        ])
        runtime.set("data", card([loading], [:]))
        layout(runtime)
        let loadingRow = try XCTUnwrap(element(runtime, "r304"))
        let spinner = try XCTUnwrap(element(runtime, "loading:r304"))
        XCTAssertEqual(spinner.frame, CGRect(x: 346, y: 9, width: 20, height: 20), behaviors[2])
        XCTAssertNil(loadingRow.style.pressColor, behaviors[2])
        XCTAssertEqual(loadingRow.style.accessibilityRole, "button", behaviors[3])
        XCTAssertNil(element(runtime, "r300"), behaviors[2])
        runtime.perform(action: try XCTUnwrap(loadingRow.style.onTap), on: loadingRow)
        XCTAssertEqual(calls, [["button", "0", "row"]], behaviors[2])
    }

    func testBotBalanceImagesAndActionsKeepTheirLegacyOrder() throws {
        let behaviors = Self.legacyBotBalanceAndPermissionBehaviors
        let balances = [(110, "Stars Balance", "1,234 Stars", 82), (111, "TON Balance", "2.5", 40)]
        let records = balances.enumerated().map { index, balance in
            let (id, title, text, width) = balance
            return botAction(id, index, title, color: "#171717ff", leadingIcon: "peerRows:action:\(id):#2481ccff", details: [
                "next": .record(["image": "next", "x": 359, "y": 14, "width": 7, "height": 12]),
                "valueImage": .record(["image": .string("peerRows:balance:\(id):#757575ff:\(text)"), "x": .int(353 - width),
                                       "y": 11, "width": .int(width), "height": 16]),
                "topRadius": index == 0 ? 26 : 0, "bottomRadius": index == 0 ? 0 : 26,
                "border": .bool(index == 0), "borderWidth": 318,
            ])
        }
        let runtime = try runtime(records)
        let state = runtime.value(of: "data")
        for (index, balance) in balances.enumerated() {
            let (key, title, text, width) = balance
            let id = "r\(key)"
            let row = try assertBotAction(runtime, id: id, title: title, color: "#171717ff",
                                          icon: "peerRows:action:\(key):#2481ccff", message: behaviors[0])
            XCTAssertEqual(docFrame(row), CGRect(x: 0, y: index * 41, width: 380, height: 41), behaviors[0])
            let value = try XCTUnwrap(element(runtime, "value:" + id))
            XCTAssertEqual(value.kind, .image, behaviors[0])
            XCTAssertEqual(value.style.image, "peerRows:balance:\(key):#757575ff:\(text)", behaviors[0])
            XCTAssertEqual(value.frame, CGRect(x: 353 - width, y: 11, width: width, height: 16), behaviors[0])
            let arrow = try XCTUnwrap(element(runtime, "next:" + id))
            XCTAssertEqual(arrow.style.image, "next", behaviors[0])
            XCTAssertEqual(arrow.frame, CGRect(x: 359, y: 14, width: 7, height: 12), behaviors[0])
            XCTAssertEqual(arrow.frame.minX - value.frame.maxX, 6, behaviors[0])
            XCTAssertEqual(descendant(row) { $0.kind == .rect } != nil, index == 0, behaviors[0])
            runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        }
        layout(runtime)
        XCTAssertEqual(calls, [["button", "0", "row"], ["button", "1", "row"]], behaviors[1])
        XCTAssertEqual(runtime.value(of: "data"), state, behaviors[1])

        runtime.set("data", card([botAction(110, 0, "Stars Balance", details: [
            "valueImage": .record(["image": "peerRows:balance:110:#757575ff:", "x": 337, "y": 11, "width": 16, "height": 16]),
            "next": .record(["image": "next", "x": 359, "y": 14, "width": 7, "height": 12]),
        ])], [:]))
        layout(runtime)
        let stars = try XCTUnwrap(element(runtime, "r110"))
        XCTAssertEqual(stars.style.corners, .record(["topLeading": 26, "topTrailing": 26, "bottomLeading": 26, "bottomTrailing": 26]), behaviors[0])
        XCTAssertEqual(element(runtime, "value:r110")?.style.image, "peerRows:balance:110:#757575ff:", behaviors[0])
        XCTAssertNotNil(element(runtime, "next:r110"), behaviors[0])
        XCTAssertNil(element(runtime, "r111"), behaviors[0])
    }

    func testBotPermissionTapsDispatchAndRecordsDriveSwitchState() throws {
        let behaviors = Self.legacyBotBalanceAndPermissionBehaviors
        let header: Value = .record([
            "id": "r112", "index": 0, "kind": "header", "fontSize": .double(11.5),
            "spans": .list([.record(["text": "ALLOW ACCESS TO", "color": "#757575ff"])]),
            "textX": 14, "textY": 4, "textWidth": 112, "textHeight": 15, "height": 26,
        ])
        func permission(_ id: Int, _ index: Int, _ title: String, on: Bool, joined: Bool) -> Value {
            let first = index == 1
            return botAction(id, index, title, color: "#171717ff", leadingIcon: "peerRows:action:\(id):#2481ccff", details: [
                "permissionSwitch": .record(["on": .bool(on), "x": 322, "y": 8]),
                "topRadius": joined && !first ? 0 : 26, "bottomRadius": joined && first ? 0 : 26,
                "border": .bool(joined && first), "borderWidth": 318,
            ])
        }
        let status = permission(113, 1, "Emoji Status", on: true, joined: true)
        let location = permission(114, 2, "Geolocation", on: false, joined: true)
        let runtime = try runtime([header, status, location])
        let state = runtime.value(of: "data")
        let heading = try XCTUnwrap(element(runtime, "r112"))
        let label = try XCTUnwrap(descendant(heading) { $0.kind == .text })
        let spans = LoomSpans.parse(label.style.spans)
        XCTAssertEqual(spans.string, "ALLOW ACCESS TO", behaviors[2])
        XCTAssertTrue(spans.links.isEmpty, behaviors[2])
        XCTAssertEqual(label.frame, CGRect(x: 14, y: 4, width: 112, height: 15), behaviors[2])
        XCTAssertFalse(label.style.selectable, behaviors[2])
        XCTAssertNil(heading.style.onTap, behaviors[2])
        XCTAssertNil(heading.style.background, behaviors[2])
        XCTAssertNil(descendant(heading) { $0.kind == .rect }, behaviors[2])

        for (id, title, on, index) in [("r113", "Emoji Status", true, 1), ("r114", "Geolocation", false, 2)] {
            let message = behaviors[index + 2]
            let row = try XCTUnwrap(element(runtime, id), behaviors[2])
            let name = try XCTUnwrap(descendant(row) { $0.kind == .text })
            XCTAssertEqual(LoomSpans.parse(name.style.spans).string, title, behaviors[2])
            XCTAssertEqual(element(runtime, "icon:" + id)?.style.image, "peerRows:action:\(id.dropFirst()):#2481ccff", behaviors[2])
            XCTAssertNil(element(runtime, "next:" + id), behaviors[2])
            XCTAssertEqual(docFrame(row), CGRect(x: 0, y: docFrame(heading).maxY + CGFloat((index - 1) * 41), width: 380, height: 41), behaviors[2])
            XCTAssertEqual(descendant(row) { $0.kind == .rect } != nil, index == 1, behaviors[2])
            XCTAssertEqual(row.style.accessibilityLabel, title, behaviors[2])
            XCTAssertEqual(row.style.accessibilityRole, "checkBox", behaviors[2])
            XCTAssertEqual(row.style.accessibilityValue, .bool(on), message)
            let controlId = "permissionSwitch:" + id
            let control = try XCTUnwrap(element(runtime, controlId), message)
            XCTAssertEqual(control.kind, .toggle, message)
            XCTAssertEqual(control.frame, CGRect(x: 322, y: 8, width: 44, height: 24), behaviors[2])
            XCTAssertEqual(control.style.value, on ? 1 : 0, message)
            XCTAssertNil(control.style.binding, message)
            XCTAssertEqual(control.style.accessibilityRole, "none", message)
            runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
            layout(runtime)
            XCTAssertEqual(calls.count, index * 2 - 1, message)
            XCTAssertEqual(calls.last, ["button", "\(index)", "row"], message)
            XCTAssertEqual(runtime.value(of: "data"), state, message)
            XCTAssertEqual(element(runtime, controlId)?.style.value, on ? 1 : 0, message)
            runtime.perform(action: try XCTUnwrap(control.style.onChange), on: control, arguments: [.bool(!on)])
            layout(runtime)
            XCTAssertEqual(calls.count, index * 2, message)
            XCTAssertEqual(calls.last, ["button", "\(index)", "row"], message)
            XCTAssertEqual(runtime.value(of: "data"), state, message)
            XCTAssertEqual(element(runtime, controlId)?.style.value, on ? 1 : 0, message)
            XCTAssertEqual(element(runtime, id)?.style.accessibilityValue, .bool(on), message)
        }

        let allowed = permission(114, 2, "Geolocation", on: true, joined: true)
        runtime.set("data", card([header, status, allowed], [:]))
        layout(runtime)
        XCTAssertEqual(element(runtime, "permissionSwitch:r114")?.style.value, 1, behaviors[4])
        XCTAssertEqual(element(runtime, "r114")?.style.accessibilityValue, .bool(true), behaviors[4])
        XCTAssertEqual(element(runtime, "permissionSwitch:r113")?.style.value, 1, behaviors[3])
        let locationOnly = permission(114, 1, "Geolocation", on: true, joined: false)
        runtime.set("data", card([header, locationOnly], [:]))
        layout(runtime)
        XCTAssertNil(element(runtime, "r113"), behaviors[3])
        XCTAssertNil(element(runtime, "permissionSwitch:r113"), behaviors[3])
        let geo = try XCTUnwrap(element(runtime, "r114"), behaviors[4])
        XCTAssertEqual(docFrame(geo).minY, docFrame(heading).maxY, behaviors[4])
        XCTAssertEqual(geo.style.corners, .record(["topLeading": 26, "topTrailing": 26, "bottomLeading": 26, "bottomTrailing": 26]), behaviors[4])
        runtime.perform(action: try XCTUnwrap(geo.style.onTap), on: geo)
        XCTAssertEqual(calls.last, ["button", "1", "row"], behaviors[4])
    }

    func testBotAffiliateAndAddToGroupKeepTheirOrderAndActions() throws {
        let behaviors = Self.legacyBotSectionBehaviors
        let value = "12.5%, 6 months"
        let separator = "#e0e0e0ff"
        let program = botAction(108, 0, "Affiliate Program", color: "#171717ff", leadingIcon: "peerRows:action:108:#2481ccff", details: [
            "next": .record(["image": "next", "x": 359, "y": 14, "width": 7, "height": 12]),
            "value": .record(["text": .string(value), "size": 14, "color": "#757575ff", "x": 255, "y": 11, "width": 98, "height": 17]),
            "border": .bool(true), "borderWidth": 318, "bottomRadius": 0,
        ])
        let group = botAction(131, 1, "Add To Group or Channel", details: ["topRadius": 0])
        let footer = botFooter(132, 2, "This bot is able to manage a group or channel.")
        calls.removeAll()
        var actions: [String] = []
        let runtime = try runtime([program, group, footer], cardStyle: ["separator": .string(separator)], buttonRows: { args in
            if args == [0, "row"] { actions.append("openAffiliate(program)") }
            if args == [1, "row"] { actions.append("botAddToGroup()") }
            return nil
        })

        let affiliate = try assertBotAction(runtime, id: "r108", title: "Affiliate Program", color: "#171717ff",
                                            icon: "peerRows:action:108:#2481ccff", message: behaviors[1])
        let add = try assertBotAction(runtime, id: "r131", title: "Add To Group or Channel", message: behaviors[2])
        let explanation = try assertBotFooter(runtime, id: "r132", text: "This bot is able to manage a group or channel.",
                                              below: add, message: behaviors[5])
        let context = try XCTUnwrap(element(runtime, "value:r108"), behaviors[1])
        XCTAssertEqual(context.style.text, value, behaviors[1])
        XCTAssertEqual(context.style.foreground, ColorRef(string: "#757575ff"), behaviors[1])
        XCTAssertEqual(context.frame, CGRect(x: 255, y: 11, width: 98, height: 17), behaviors[1])
        XCTAssertEqual(context.style.lineLimit, 1, behaviors[1])
        XCTAssertEqual(affiliate.style.accessibilityValue, .string(value), behaviors[1])
        let chevron = try XCTUnwrap(element(runtime, "next:r108"), behaviors[1])
        XCTAssertEqual(chevron.style.image, "next", behaviors[1])
        XCTAssertEqual(chevron.frame, CGRect(x: 359, y: 14, width: 7, height: 12), behaviors[1])
        XCTAssertNil(element(runtime, "value:r131"), behaviors[2])
        XCTAssertNil(element(runtime, "next:r131"), behaviors[2])
        let border = try XCTUnwrap(descendant(affiliate) { $0.kind == .rect }, behaviors[4])
        XCTAssertEqual(border.frame, CGRect(x: 48, y: 40, width: 318, height: 1), behaviors[4])
        XCTAssertEqual(border.style.background, ColorRef(string: separator), behaviors[6])
        XCTAssertEqual(affiliate.frame, CGRect(x: 0, y: 0, width: 380, height: 41), behaviors[4])
        XCTAssertEqual(docFrame(add).minY, docFrame(affiliate).maxY, behaviors[4])
        XCTAssertNil(descendant(add) { $0.kind == .rect }, behaviors[4])
        XCTAssertEqual(affiliate.style.corners, .record(["topLeading": 26, "topTrailing": 26, "bottomLeading": 0, "bottomTrailing": 0]), behaviors[4])
        XCTAssertEqual(add.style.corners, .record(["topLeading": 0, "topTrailing": 0, "bottomLeading": 26, "bottomTrailing": 26]), behaviors[4])

        let state = runtime.value(of: "data")
        for action in [affiliate, add] {
            runtime.perform(action: try XCTUnwrap(action.style.onTap), on: action)
        }
        layout(runtime)
        XCTAssertEqual(actions, ["openAffiliate(program)", "botAddToGroup()"], behaviors[1] + " " + behaviors[2])
        XCTAssertEqual(calls, [["button", "0", "row"], ["button", "1", "row"]])
        XCTAssertEqual(runtime.value(of: "data"), state, behaviors[6])
        for row in [affiliate, add, explanation] {
            XCTAssertTrue(element(runtime, row.style.id) === row, behaviors[4])
        }
    }

    func testBotInviteGroupAndCommunityStandaloneCards() throws {
        let behaviors = Self.legacyBotSectionBehaviors
        let cases: [(Int, String, String?, (Int, String)?, String, String)] = [
            (165, "Invite to Bot", "peerRows:action:165:#2481ccff", nil, "presentBotInvitePicker(bot)", behaviors[0]),
            (131, "Add To Group or Channel", nil, (132, "This bot is able to manage a group or channel."), "botAddToGroup()", behaviors[2]),
            (161, "Add Bot to a Community", "peerRows:action:161:#2481ccff", (162, "Make your bot part of a community with multiple related chats"), "addBotToCommunity()", behaviors[3]),
        ]
        for (key, title, icon, footer, action, behavior) in cases {
            calls.removeAll()
            var actions: [String] = []
            var records = [botAction(key, 0, title, leadingIcon: icon)]
            if let (key, text) = footer { records.append(botFooter(key, 1, text)) }
            let runtime = try runtime(records, buttonRows: { args in
                if args == [0, "row"] { actions.append(action) }
                return nil
            })
            let row = try assertBotAction(runtime, id: "r\(key)", title: title, icon: icon, message: behavior)
            XCTAssertEqual(row.frame, CGRect(x: 0, y: 0, width: 380, height: 41), behaviors[4])
            XCTAssertEqual(row.style.corners, .record(["topLeading": 26, "topTrailing": 26, "bottomLeading": 26, "bottomTrailing": 26]), behaviors[4])
            XCTAssertNil(descendant(row) { $0.kind == .rect }, behaviors[4])
            XCTAssertNil(element(runtime, "next:r\(key)"), behavior)
            for other in [165, 131, 161, 108] where other != key {
                XCTAssertNil(element(runtime, "r\(other)"), behaviors[4])
            }
            if let (key, text) = footer {
                _ = try assertBotFooter(runtime, id: "r\(key)", text: text, below: row, message: behaviors[5])
            }
            let state = runtime.value(of: "data")
            runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
            XCTAssertEqual(calls, [["button", "0", "row"]], behavior)
            XCTAssertEqual(actions, [action], behavior)
            layout(runtime)
            XCTAssertEqual(runtime.value(of: "data"), state, behaviors[6])
        }
    }

    private static let legacyActionAndPeerIdBehaviors = [
        "The Encryption Key action has a title and right chevron, with the legacy inset and vertical centering; the chevron keeps the legacy grayText at 0.5 on colored cards too, and there the press highlight is the white 10 % overlay GeneralRowContainerView draws over its gradient (PeerInfoActionRowView clears its own highlight colour)",
        "Clicking Encryption Key dispatches its row action, which opens the existing secret-chat key screen when available",
        "Verification follows the action card as a transparent footer. Card rows keep their ids and only the inner boundaries have separators",
        "Verification starts with the custom emoji file and keeps its description, list-gray ink and underlined peer, explicit URL and detected URL links",
        "Each verification link dispatches its own target to the existing executor. Peer links carry the peer-info callback and URLs carry their original link actions",
        "The standalone PEER ID card shows the lowercase profile label, numeric value and Copy button, with whole-value selection and no separator",
        "Clicking the Copy button invokes the row's copy callback. The context menu uses the same row's legacy Copy Text handler. Both copy the id and show the existing toast",
        "These actions leave the profile data and keyed rows intact, with no new validation, confirmation or mutation in the Loom flow",
        "The verification footer uses the text menu with the original link targets and does not select its text",
    ]

    private static let secretChatKeyRowBehaviors = [
        "A secret chat's profile shows the Encryption Key action with the key's 24 pt identicon left of the chevron, vertically centred with it; the identicon image comes from the secret chat's key fingerprint",
        "Before the key fingerprint arrives the row shows only the title and chevron",
        "Clicking the row, or its identicon, dispatches the row action that pushes the peerinfo.secretkey screen",
    ]

    func testSecretChatEncryptionKeyRowShowsTheKeyIdenticon() throws {
        let behaviors = Self.secretChatKeyRowBehaviors
        let chevron: Value = .record(["image": "next", "x": 359, "y": 14, "width": 7, "height": 12])
        var withKey = action(0, "Encryption Key", border: false, next: chevron)
        if case var .record(fields) = withKey {
            fields["valueImage"] = .record(["image": "peerRows:secretKey:0011223344556677aabbccddeeff0011:48", "x": 329, "y": 8, "width": 24, "height": 24])
            withKey = .record(fields)
        }
        var rows = [action(0, "Encryption Key", border: false, next: chevron)]
        let runtime = try runtime(rows, buttonRows: { _ in nil })
        XCTAssertNil(element(runtime, "value:r0"), behaviors[1])
        XCTAssertNotNil(element(runtime, "next:r0"), behaviors[1])

        rows = [withKey]
        let keyed = try self.runtime(rows)
        let row = try XCTUnwrap(element(keyed, "r0"))
        let identicon = try XCTUnwrap(element(keyed, "value:r0"), behaviors[0])
        let arrow = try XCTUnwrap(element(keyed, "next:r0"), behaviors[0])
        XCTAssertEqual(identicon.style.image, "peerRows:secretKey:0011223344556677aabbccddeeff0011:48", behaviors[0])
        XCTAssertEqual(identicon.frame, CGRect(x: 329, y: 8, width: 24, height: 24), behaviors[0])
        XCTAssertEqual(docFrame(identicon).maxX + 6, docFrame(arrow).minX, behaviors[0])
        XCTAssertEqual(docFrame(identicon).midY, docFrame(arrow).midY, behaviors[0])
        XCTAssertLessThanOrEqual(docFrame(identicon).maxY, docFrame(row).maxY, behaviors[0])
        let title = try XCTUnwrap(descendant(row) { $0.kind == .text })
        XCTAssertEqual(LoomSpans.parse(title.style.spans).string, "Encryption Key", behaviors[0])
        XCTAssertLessThan(docFrame(title).maxX, docFrame(identicon).minX, behaviors[0])

        calls.removeAll()
        XCTAssertNil(identicon.style.onTap, behaviors[2])
        keyed.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        XCTAssertEqual(calls, [["button", "0", "row"]], behaviors[2])
    }

    func testEncryptionKeyAndVerificationFollowLegacyActionCard() throws {
        let behaviors = Self.legacyActionAndPeerIdBehaviors
        let gray: Value = "#757575ff"
        let spans: [Value] = [
            .record(["text": "🤡", "emoji": "9410", "color": gray]),
            .record(["text": " Verified by ", "color": gray]),
            .record(["text": "Lab Verifier", "link": "3:0", "underline": .bool(true), "color": gray]),
            .record(["text": ". See ", "color": gray]),
            .record(["text": "Telegram", "link": "3:1", "underline": .bool(true), "color": gray]),
            .record(["text": " or visit ", "color": gray]),
            .record(["text": "https://telegram.org", "link": "3:2", "underline": .bool(true), "color": gray]),
        ]
        let footer: Value = .record([
            "id": "r3", "index": 3, "kind": "footer", "hosted": .bool(true), "spans": .list(spans), "fontSize": 13,
            "spoken": "Verified by Lab Verifier. See Telegram or visit https://telegram.org",
            "textX": 14, "textY": 9, "textWidth": 338, "textHeight": 32, "height": 43,
        ])
        for colored in [false, true] {
            calls.removeAll()
            let chevronName: Value = "next"
            let chevron: Value = .record(["image": chevronName, "x": 359, "y": 14, "width": 7, "height": 12])
            let separator = colored ? "#ffffff26" : "#e0e0e0ff"
            let runtime = try runtime([
                action(0, "Add Contact", border: true),
                action(1, "Encryption Key", border: true, next: chevron, pressColor: colored ? "#ffffff1a" : "highlight"),
                action(2, "Block User", border: false),
                footer,
            ], cardStyle: ["separator": .string(separator), "icon": colored ? "white" : ""])
            let addContact = try XCTUnwrap(element(runtime, "r0"))
            let encryptionKey = try XCTUnwrap(element(runtime, "r1"))
            let block = try XCTUnwrap(element(runtime, "r2"))
            let verification = try XCTUnwrap(element(runtime, "r3"))
            let arrow = try XCTUnwrap(element(runtime, "next:r1"))
            let title = try XCTUnwrap(descendant(encryptionKey) { $0.kind == .text })
            XCTAssertEqual(LoomSpans.parse(title.style.spans).string, "Encryption Key", behaviors[0])
            XCTAssertEqual(title.frame, CGRect(x: 14, y: 11, width: 90, height: 17), behaviors[0])
            XCTAssertEqual(arrow.style.image, chevronName.text, behaviors[0])
            XCTAssertEqual(arrow.frame, CGRect(x: 359, y: 14, width: 7, height: 12), behaviors[0])
            XCTAssertEqual(encryptionKey.style.accessibilityLabel, "Encryption Key", behaviors[1])
            XCTAssertEqual(encryptionKey.style.accessibilityRole, "button", behaviors[1])
            XCTAssertEqual(encryptionKey.style.pressColor, ColorRef(string: colored ? "#ffffff1a" : "highlight"), behaviors[0])
            XCTAssertNil(element(runtime, "next:r0"), behaviors[0])
            XCTAssertNil(element(runtime, "next:r2"), behaviors[0])
            for cardRow in [addContact, encryptionKey] {
                let line = try XCTUnwrap(descendant(cardRow) { $0.kind == .rect }, behaviors[2])
                XCTAssertEqual(line.frame, CGRect(x: 14, y: 40, width: 352, height: 1), behaviors[2])
                XCTAssertEqual(line.style.background, ColorRef(string: separator), behaviors[2])
            }
            XCTAssertEqual(docFrame(encryptionKey).minY, docFrame(addContact).maxY, behaviors[2])
            XCTAssertEqual(docFrame(block).minY, docFrame(encryptionKey).maxY, behaviors[2])
            XCTAssertNil(descendant(block) { $0.kind == .rect }, behaviors[2])
            XCTAssertEqual(docFrame(verification), CGRect(x: 0, y: docFrame(block).maxY, width: 380, height: 43), behaviors[2])
            XCTAssertNil(verification.style.background, behaviors[2])
            XCTAssertNil(verification.style.onTap, behaviors[2])
            XCTAssertNil(descendant(verification) { $0.kind == .rect }, behaviors[2])

            let state = runtime.value(of: "data")
            runtime.perform(action: try XCTUnwrap(encryptionKey.style.onTap), on: encryptionKey)
            XCTAssertEqual(calls, [["button", "1", "row"]], behaviors[1])
            let description = try XCTUnwrap(descendant(verification) { $0.kind == .text })
            XCTAssertEqual(description.style.id, "section-text:3", behaviors[8])
            XCTAssertEqual(runtime.document.meta["accessibilityLinkFrames"], .bool(true), behaviors[4])
            XCTAssertEqual(description.style.accessibilityLabel, "Verified by Lab Verifier. See Telegram or visit https://telegram.org", behaviors[3])
            XCTAssertFalse(description.style.selectable, behaviors[8])
            XCTAssertNil(description.style.onMenu, behaviors[8])
            XCTAssertNotNil(description.style.onLink, behaviors[8])
            let rich = LoomSpans.parse(description.style.spans)
            XCTAssertEqual(rich.string, "🤡 Verified by Lab Verifier. See Telegram or visit https://telegram.org", behaviors[3])
            XCTAssertEqual(rich.emojis.map(\.id), ["9410"], behaviors[3])
            XCTAssertEqual(rich.emojis.map(\.range), [NSRange(location: 0, length: 2)], behaviors[3])
            XCTAssertTrue(rich.runs.allSatisfy { $0.color == ColorRef(string: gray.text) }, behaviors[3])
            XCTAssertEqual(rich.runs.filter(\.underline).compactMap(\.link), ["3:0", "3:1", "3:2"], behaviors[3])
            XCTAssertEqual(rich.links.map { (rich.string as NSString).substring(with: $0.range) }, ["Lab Verifier", "Telegram", "https://telegram.org"], behaviors[4])
            for link in rich.links {
                runtime.perform(action: try XCTUnwrap(description.style.onLink), on: description, arguments: [.string(link.target)])
            }
            XCTAssertEqual(calls, [["button", "1", "row"], ["link", "3:0"], ["link", "3:1"], ["link", "3:2"]], behaviors[4])
            layout(runtime)
            XCTAssertEqual(runtime.value(of: "data"), state, behaviors[7])
            for row in [addContact, encryptionKey, block, verification] {
                XCTAssertTrue(element(runtime, row.style.id) === row, behaviors[7])
            }
        }
    }

    func testStandalonePeerIdUsesLegacyCopyAndMenuActions() throws {
        let behaviors = Self.legacyActionAndPeerIdBehaviors
        let value: Value = "7770102"
        let runtime = try runtime([row(0, [
            "kind": "peerId", "label": "peer id", "plain": value, "spans": .list([.record(["text": value])]),
            "button": "copy", "buttonLabel": "Copy, peer id", "border": .bool(false), "hasMenu": .bool(true),
        ])])
        let peerId = try XCTUnwrap(element(runtime, "r0"))
        let label = try XCTUnwrap(descendant(peerId) { $0.style.text == "peer id" }, behaviors[5])
        let text = try XCTUnwrap(descendant(peerId) { $0.style.accessibilityLabel == "peer id" }, behaviors[5])
        let copy = try XCTUnwrap(element(runtime, "copy:r0"), behaviors[5])
        XCTAssertEqual(label.frame.minY, 10, behaviors[5])
        XCTAssertEqual(text.frame.minY, 30, behaviors[5])
        XCTAssertEqual(LoomSpans.parse(text.style.spans).string, value.text, behaviors[5])
        XCTAssertEqual(text.style.accessibilityValue, value, behaviors[5])
        XCTAssertTrue(text.style.selectable && text.style.selectWhole, behaviors[5])
        XCTAssertNil(text.style.onLink, behaviors[5])
        XCTAssertEqual(peerId.frame, CGRect(x: 0, y: 0, width: 380, height: 57), behaviors[5])
        XCTAssertNil(descendant(peerId) { $0.kind == .rect }, behaviors[5])
        XCTAssertEqual(copy.style.accessibilityLabel, "Copy, peer id", behaviors[5])
        XCTAssertEqual(copy.style.pressScale, 1, behaviors[5])
        XCTAssertNil(peerId.style.onTap, behaviors[6])

        let state = runtime.value(of: "data")
        runtime.perform(action: try XCTUnwrap(copy.style.onTap), on: copy)
        runtime.perform(action: try XCTUnwrap(peerId.style.onMenu), on: peerId)
        runtime.perform(action: try XCTUnwrap(text.style.onMenu), on: text)
        XCTAssertEqual(calls, [["button", "0", "copy"], ["button", "0", "menu"], ["button", "0", "menu"]], behaviors[6])
        layout(runtime)
        XCTAssertEqual(runtime.value(of: "data"), state, behaviors[7])
        XCTAssertTrue(element(runtime, "r0") === peerId, behaviors[7])
    }

    private static let legacyLocationBehaviors = [
        "The lowercase location title and address retain their measured text frames and regular or profile-colored ink",
        "The thumbnail uses the cached coordinate-specific 640×240 snapshot at zoom 15, then the account snapshot, and shows the centered 25-point pin even while the image is pending",
        "The legacy address supports drag and word selection, Cmd+C and a Copy menu. Loom keeps selection and Cmd+C, and the address has its own link handler so its text menu (Copy for the word under the pointer or the selection) shows anywhere in the address; the host hit test passes secondary clicks over the location row to the Loom text",
        "A row click opens the coordinate preview through the existing open action. Legacy swallowed a plain click on the address glyphs. Selectable Loom text also consumes that click, so the preview opens from the rest of the row",
        "VoiceOver sees one button with the title and address. Press opens the same preview",
        "The row is at least 70 points tall and grows with a wrapped address, preserving the adjacent rows and card separators",
        "Opening the map changes no card data and triggers no validation, confirmation, error or business-data mutation",
        "Without coordinates, the address stays in the existing text-and-label row with no thumbnail or map preview",
    ]

    func testBusinessLocationFramesPaletteAndJoinedRows() throws {
        let behaviors = Self.legacyLocationBehaviors
        for colored in [false, true] {
            let address = colored ? "12 Market Street\nSuite 4\nSan Francisco, CA" : "12 Market Street"
            let addressHeight: Double = colored ? 51 : 17
            let height: Double = colored ? 91 : 70
            let mapY: Double = colored ? 21 : 10
            let titleColor = colored ? "#bdc9e5ff" : "#828282ff"
            let addressColor = colored ? "#ffffffff" : "#161616ff"
            let separator = colored ? "#ffffff26" : "#e0e0e0ff"
            let map = "peerRows:locationMap:map-37.7936--122.3958-640x240-15"
            let pinName = "peerRows:locationPin:#168acdff:#ffffffff"
            let location: Value = .record([
                "id": "r1", "index": 1, "kind": "location", "height": .double(height), "border": .bool(true),
                "title": .record(["text": "location", "size": 13, "color": .string(titleColor), "x": 14, "y": 10, "width": 49, "height": 16]),
                "address": .record(["text": .string(address), "size": 14, "color": .string(addressColor), "x": 14, "y": 30, "width": 158, "height": .double(addressHeight)]),
                "accessibilityLabel": "location", "accessibilityValue": .string(address),
                "map": .string(map), "mapX": 316, "mapY": .double(mapY), "mapW": 50, "mapH": 50,
                "pin": .string(pinName), "pinX": 13, "pinY": 13, "pinSize": 25,
            ])
            let runtime = try runtime([row(0), location, row(2, ["border": .bool(false)])], cardStyle: ["separator": .string(separator)])
            let above = try XCTUnwrap(element(runtime, "r0"))
            let button = try XCTUnwrap(element(runtime, "r1"))
            let below = try XCTUnwrap(element(runtime, "r2"))
            let title = try XCTUnwrap(element(runtime, "title:r1"))
            let addressText = try XCTUnwrap(element(runtime, "address:r1"))
            let mapSlot = try XCTUnwrap(element(runtime, "map:r1"))
            let snapshot = try XCTUnwrap(element(runtime, "snapshot:r1"))
            let pin = try XCTUnwrap(element(runtime, "pin:r1"))
            XCTAssertEqual(title.style.text, "location", behaviors[0])
            XCTAssertEqual(title.style.font.size, 13, behaviors[0])
            XCTAssertEqual(title.style.foreground, ColorRef(string: titleColor), behaviors[0])
            XCTAssertEqual(title.frame, CGRect(x: 14, y: 10, width: 49, height: 16), behaviors[0])
            XCTAssertEqual(addressText.kind, .text, behaviors[0])
            XCTAssertEqual(addressText.style.text, address, behaviors[0])
            XCTAssertEqual(addressText.style.spans, .null, behaviors[0])
            XCTAssertEqual(addressText.style.font.size, 14, behaviors[0])
            XCTAssertEqual(addressText.style.foreground, ColorRef(string: addressColor), behaviors[0])
            XCTAssertEqual(addressText.style.textAlign, .start, behaviors[0])
            XCTAssertEqual(addressText.style.lineLimit, 0, behaviors[0])
            XCTAssertEqual(addressText.frame, CGRect(x: 14, y: 30, width: 158, height: addressHeight), behaviors[0])
            XCTAssertEqual(mapSlot.frame, CGRect(x: 316, y: mapY, width: 50, height: 50), behaviors[1])
            XCTAssertEqual(snapshot.style.image, map, behaviors[1])
            XCTAssertEqual(snapshot.frame, CGRect(x: 0, y: 0, width: 50, height: 50), behaviors[1])
            XCTAssertEqual(snapshot.style.cornerRadius, 4, behaviors[1])
            XCTAssertEqual(snapshot.style.crossfade, 0, behaviors[1])
            XCTAssertEqual(pin.style.image, pinName, behaviors[1])
            XCTAssertEqual(pin.frame, CGRect(x: 13, y: 13, width: 25, height: 25), behaviors[1])
            XCTAssertTrue(addressText.style.selectable, behaviors[2])
            XCTAssertFalse(addressText.style.selectWhole, behaviors[2])
            XCTAssertNil(addressText.style.onMenu, behaviors[2])
            XCTAssertNotNil(addressText.style.onLink, behaviors[2])
            XCTAssertNil(addressText.style.onTap, behaviors[3])
            XCTAssertNil(addressText.style.onChange, behaviors[3])
            for child in [title, mapSlot, snapshot, pin] {
                XCTAssertFalse(child.style.selectable, behaviors[2])
                XCTAssertNil(child.style.onMenu, behaviors[2])
                XCTAssertNil(child.style.onLink, behaviors[2])
                XCTAssertNil(child.style.onTap, behaviors[3])
            }
            XCTAssertEqual(button.style.accessibilityRole, "button", behaviors[4])
            XCTAssertEqual(button.style.accessibilityLabel, "location", behaviors[4])
            XCTAssertEqual(button.style.accessibilityValue, .string(address), behaviors[4])
            XCTAssertEqual(addressText.style.accessibilityRole, "none", behaviors[4])

            XCTAssertEqual(button.frame, CGRect(x: 0, y: 57, width: 380, height: height), behaviors[5])
            XCTAssertEqual(above.frame.maxY, button.frame.minY, behaviors[5])
            XCTAssertEqual(below.frame.minY, button.frame.maxY, behaviors[5])
            let aboveLine = try XCTUnwrap(descendant(above) { $0.kind == .rect })
            let bottomLine = try XCTUnwrap(element(runtime, "separator:r1"))
            XCTAssertEqual(aboveLine.frame, CGRect(x: 14, y: 56, width: 352, height: 1), behaviors[5])
            XCTAssertEqual(bottomLine.frame, CGRect(x: 14, y: height - 1, width: 352, height: 1), behaviors[5])
            XCTAssertNil(descendant(below) { $0.kind == .rect }, behaviors[5])
            for line in [aboveLine, bottomLine] {
                XCTAssertEqual(line.style.background, ColorRef(string: separator), behaviors[5])
            }

            calls.removeAll()
            let state = runtime.value(of: "data")
            let press = try XCTUnwrap(button.style.onTap)
            runtime.perform(action: press, on: button)
            XCTAssertEqual(calls, [["button", "1", "row"]], behaviors[3])
            runtime.perform(action: press, on: button)
            layout(runtime)
            XCTAssertEqual(calls, Array(repeating: ["button", "1", "row"], count: 2), behaviors[4])
            XCTAssertEqual(runtime.value(of: "data"), state, behaviors[6])
            for row in [above, button, below] {
                XCTAssertTrue(element(runtime, row.style.id) === row, behaviors[5])
            }
            XCTAssertTrue(element(runtime, "separator:r1") === bottomLine, behaviors[5])
        }
    }

    func testBusinessLocationWithoutCoordinatesHostsTheCompleteAddressAndSeparateMore() throws {
        let behavior = Self.legacyLocationBehaviors[7]
        let runtime = try runtime([row(0, ["kind": "addressOnly", "height": 90])])
        let host = try XCTUnwrap(element(runtime, "address-only-host:r0"))
        XCTAssertEqual(host.kind, .media, behavior)
        XCTAssertEqual(host.style.image, "peerRows:addressOnly:0", behavior)
        XCTAssertEqual(host.frame.height, 90, behavior)
        XCTAssertNil(element(runtime, "snapshot:r0"), behavior)
        XCTAssertNil(element(runtime, "pin:r0"), behavior)
        XCTAssertNil(element(runtime, "address:r0"), behavior)

        func caption(_ text: String, _ key: String, x: Double, y: Double, width: Double, height: Double) -> Value {
            .record(["spans": .list([.record(["text": .string(text), "host": .string(key), "gen": 1])]),
                     "x": .double(x), "y": .double(y), "width": .double(width), "height": .double(height)])
        }

        let fullAddress = "12 Market Street\nFirst entrance\nFloor two\nCall reception"
        let more = caption("more", "more", x: 323, y: 64, width: 43, height: 17)
        var address: [String: Value] = [
            "title": caption("location", "title", x: 14, y: 10, width: 49, height: 16),
            "value": caption(fullAddress, "value", x: 14, y: 30, width: 292, height: 50),
            "more": more, "fadeX": 266, "fadeY": 61, "fadeWidth": 120, "fadeHeight": 20,
            "width": 380, "height": 90, "colored": false, "separator": .null,
        ]
        runtime.set("addressOnly", .record(address))
        layout(runtime)
        let value = try XCTUnwrap(element(runtime, "addressOnly/value"))
        XCTAssertEqual(LoomSpans.parse(value.style.spans).string, fullAddress, behavior)
        XCTAssertTrue(value.style.selectable, behavior)
        XCTAssertTrue(value.style.selectWhole, behavior)
        XCTAssertEqual(docFrame(value), CGRect(x: 14, y: 30, width: 292, height: 50), behavior)
        XCTAssertNotNil(descendant(runtime.root) { $0.style.image == "addressOnly/fade" }, behavior)
        XCTAssertNil(element(runtime, "addressOnly/more"), behavior)

        runtime.set("addressMore", more)
        layout(runtime)
        let disclosure = try XCTUnwrap(element(runtime, "addressOnly/more"))
        XCTAssertTrue(disclosure.style.selectable, behavior)
        XCTAssertEqual(LoomSpans.parse(disclosure.style.spans).string, "more", behavior)
        XCTAssertNil(element(runtime, "addressOnly/value"), behavior)

        address["value"] = caption(fullAddress, "value", x: 14, y: 30, width: 292, height: 85)
        address["height"] = 125
        address["more"] = .null
        runtime.set("addressMore", .null)
        runtime.set("addressOnly", .record(address))
        layout(runtime)
        XCTAssertEqual(element(runtime, "addressOnly/value")?.frame.height, 85, behavior)
        XCTAssertNil(descendant(runtime.root) { $0.style.image == "addressOnly/fade" }, behavior)
    }

    private static let legacyHoursBehaviors = [
        "The title, Open or Closed status, and today's hours or next opening use the legacy text, fonts, palette and frames",
        "The chevron follows disclosure and uses the profile label tint when present",
        "The time-zone pill appears only when the zones give different displayed hours, and uses the legacy pill metrics and palette",
        "Tapping the pill switches the display zone, forces disclosure and updates the times through the controller",
        "A row tap or VoiceOver press toggles disclosure through the controller, with the legacy button label and value",
        "Six days follow today's date in order, with names at the left and intervals right-aligned with the legacy spacing",
        "The top stays anchored through disclosure, and the following row and separators move with the height using the table timing",
        "The row and pill only change local controller state. There are no validation, confirmation, error, server, async result or navigation actions",
    ]

    func testBusinessHoursSummaryAndProfilePalette() throws {
        let behaviors = Self.legacyHoursBehaviors
        for colored in [false, true] {
            for open in [false, true] {
                let runtime = try runtime([hours(open: open, colored: colored, revealed: false, zone: nil)])
                let title = try XCTUnwrap(element(runtime, "title:r1"))
                let status = try XCTUnwrap(element(runtime, "status:r1"))
                let today = try XCTUnwrap(element(runtime, "today:r1"))
                let arrow = try XCTUnwrap(element(runtime, "arrow:r1"))
                let label = ColorRef(string: colored ? "#bdc9e5ff" : "#828282ff")
                XCTAssertEqual(title.style.text, "business hours", behaviors[0])
                XCTAssertEqual(title.style.font.size, 13, behaviors[0])
                XCTAssertEqual(title.style.foreground, label, behaviors[0])
                XCTAssertEqual(title.frame, CGRect(x: 14, y: 10, width: 88, height: 16), behaviors[0])
                XCTAssertEqual(status.style.text, open ? "Open" : "Closed", behaviors[0])
                XCTAssertEqual(status.style.font.size, 14, behaviors[0])
                XCTAssertEqual(status.style.foreground, ColorRef(string: colored ? (open ? "#ffffffff" : "#bdc9e5ff") : (open ? "#31a859ff" : "#f44336ff")), behaviors[0])
                XCTAssertEqual(status.frame.origin, CGPoint(x: 14, y: 30), behaviors[0])
                XCTAssertEqual(today.style.text, open ? "09:00 - 17:00" : "opens in 25 minutes", behaviors[0])
                XCTAssertEqual(today.style.foreground, label, behaviors[0])
                XCTAssertEqual(today.style.textAlign, .end, behaviors[0])
                XCTAssertEqual(today.frame, CGRect(x: 212, y: 30, width: 138, height: 16), behaviors[0])
                XCTAssertEqual(arrow.style.image, colored ? "peerRows:hoursDown.#bdc9e5ff" : "peerRows:hoursDown.theme", behaviors[1])
                XCTAssertEqual(arrow.frame, CGRect(x: 356, y: 34, width: 10, height: 9), behaviors[1])
                XCTAssertNil(element(runtime, "zone:r1"), behaviors[2])
                XCTAssertEqual(element(runtime, "r1")?.frame.height, 57, behaviors[6])
                XCTAssertEqual(element(runtime, "days:r1")?.frame.height, 0, behaviors[6])
            }
        }
    }

    func testBusinessHoursZoneDisclosureAccessibilityAndJoinedRows() throws {
        let behaviors = Self.legacyHoursBehaviors
        for colored in [false, true] {
            calls.removeAll()
            let separator = colored ? "#ffffff26" : "#e0e0e0ff"
            var revealed = false
            var deviceTime = false
            let runtime = try runtime(hoursCard(colored: colored, revealed: false, deviceTime: false), cardStyle: [
                "separator": .string(separator), "resizeDuration": 0.2,
            ], buttonRows: { [weak self] args in
                if args == [1, "zone"] {
                    deviceTime.toggle()
                    revealed = true
                } else if args == [1, "row"] {
                    revealed.toggle()
                }
                return self?.hoursCard(colored: colored, revealed: revealed, deviceTime: deviceTime)
            })
            let above = try XCTUnwrap(element(runtime, "r0"))
            let hours = try XCTUnwrap(element(runtime, "r1"))
            let below = try XCTUnwrap(element(runtime, "r2"))
            let days = try XCTUnwrap(element(runtime, "days:r1"))
            let zone = try XCTUnwrap(element(runtime, "zone:r1"))
            let bottomLine = try XCTUnwrap(element(runtime, "separator:r1"))
            let aboveLine = try XCTUnwrap(descendant(above) { $0.kind == .rect })
            let initialTop = hours.frame.minY
            let collapsedHeight = hours.frame.height
            let expectedAccent = ColorRef(string: colored ? "#ffffffff" : "#168acdff")
            XCTAssertEqual(zone.frame, CGRect(x: 290, y: 51, width: 60, height: 17), behaviors[2])
            XCTAssertEqual(zone.style.cornerRadius, 8.5, behaviors[2])
            XCTAssertEqual(zone.style.background, ColorRef(string: colored ? "white@0.1" : "accent@0.1"), behaviors[2])
            XCTAssertEqual(zone.style.pressScale, 1.03, accuracy: 0.001, behaviors[2])
            XCTAssertEqual(descendant(zone) { $0.style.text == "my time" }?.style.foreground, expectedAccent, behaviors[2])
            XCTAssertEqual(hours.style.accessibilityRole, "button", behaviors[4])
            XCTAssertEqual(hours.style.accessibilityLabel, "business hours", behaviors[4])
            XCTAssertEqual(hours.style.accessibilityValue, "Open, 09:00 - 17:00", behaviors[4])
            XCTAssertEqual(collapsedHeight, 72, behaviors[6])
            XCTAssertTrue(days.style.clip, behaviors[6])
            XCTAssertEqual(days.frame.height, 0, behaviors[6])
            let press = try XCTUnwrap(hours.style.onTap)

            runtime.perform(action: try XCTUnwrap(zone.style.onTap), on: zone)
            layout(runtime)
            XCTAssertEqual(calls, [["button", "1", "zone"]], behaviors[3])
            XCTAssertEqual(descendant(zone) { $0.style.text == "local time" }?.style.foreground, expectedAccent, behaviors[3])
            XCTAssertEqual(element(runtime, "today:r1")?.style.text, "11:00 - 19:00", behaviors[3])
            XCTAssertEqual(element(runtime, "arrow:r1")?.style.image, colored ? "peerRows:hoursUp.#bdc9e5ff" : "peerRows:hoursUp.theme", behaviors[1])
            XCTAssertEqual(hours.style.accessibilityValue, "Open, 11:00 - 19:00, Monday 11:00 - 13:00, 15:00 - 19:00, Tuesday Closed, Wednesday Closed, Thursday Closed, Friday Closed, Saturday Closed", behaviors[4])

            var dayText: [Element] = []
            days.forEachDescendant { if $0.kind == .text { dayText.append($0) } }
            XCTAssertEqual(dayText.map(\.style.text), ["Monday", "11:00 - 13:00", "15:00 - 19:00", "Tuesday", "Closed", "Wednesday", "Closed", "Thursday", "Closed", "Friday", "Closed", "Saturday", "Closed"], behaviors[5])
            let monday = try XCTUnwrap(dayText.first)
            XCTAssertEqual(monday.frame.origin, CGPoint(x: 14, y: 8), behaviors[5])
            XCTAssertEqual(monday.style.foreground, ColorRef(string: colored ? "#ffffffff" : "#161616ff"), behaviors[5])
            let firstInterval = try XCTUnwrap(dayText.dropFirst().first)
            let secondInterval = try XCTUnwrap(dayText.dropFirst(2).first)
            XCTAssertEqual(firstInterval.style.foreground, ColorRef(string: colored ? "#bdc9e5ff" : "#828282ff"), behaviors[5])
            XCTAssertEqual(firstInterval.frame.maxX, 350, behaviors[5])
            XCTAssertEqual(secondInterval.frame.maxX, 350, behaviors[5])
            XCTAssertEqual(secondInterval.frame.minY - firstInterval.frame.maxY, 4, behaviors[5])
            let tuesday = try XCTUnwrap(dayText.dropFirst(3).first)
            XCTAssertEqual(tuesday.frame.minY - secondInterval.frame.maxY, 8, behaviors[5])

            XCTAssertEqual(days.frame.height, 164, behaviors[6])
            XCTAssertEqual(hours.frame.height, collapsedHeight + 164, behaviors[6])
            XCTAssertEqual(hours.frame.minY, initialTop, behaviors[6])
            XCTAssertEqual(above.frame.maxY, initialTop, behaviors[6])
            XCTAssertEqual(below.frame.minY, hours.frame.maxY, behaviors[6])
            XCTAssertEqual(bottomLine.frame.minY, hours.frame.height - 1, behaviors[6])
            for line in [aboveLine, bottomLine] {
                XCTAssertEqual(line.style.background, ColorRef(string: separator), behaviors[6])
                XCTAssertEqual(line.frame.size, CGSize(width: 352, height: 1), behaviors[6])
            }
            XCTAssertNil(descendant(below) { $0.kind == .rect }, behaviors[6])
            for animated in [hours, days, bottomLine, below] {
                XCTAssertEqual(animated.style.animation, 0.2, behaviors[6])
                XCTAssertEqual(animated.style.animationCurve?.kind, .timing("easeOut"), behaviors[6])
            }

            runtime.perform(action: press, on: hours)
            layout(runtime)
            XCTAssertEqual(hours.frame.height, collapsedHeight, behaviors[4])
            XCTAssertEqual(days.frame.height, 0, behaviors[4])
            XCTAssertEqual(hours.style.accessibilityValue, "Open, 11:00 - 19:00", behaviors[4])
            runtime.perform(action: press, on: hours)
            layout(runtime)
            XCTAssertEqual(days.frame.height, 164, behaviors[4])
            runtime.perform(action: try XCTUnwrap(zone.style.onTap), on: zone)
            layout(runtime)
            XCTAssertEqual(days.frame.height, 164, behaviors[3])
            XCTAssertEqual(element(runtime, "today:r1")?.style.text, "09:00 - 17:00", behaviors[3])
            for row in [above, hours, below] {
                XCTAssertTrue(element(runtime, row.style.id) === row, behaviors[6])
            }
            XCTAssertTrue(element(runtime, "separator:r1") === bottomLine, behaviors[6])
            XCTAssertTrue(descendant(above) { $0.kind == .rect } === aboveLine, behaviors[6])
            XCTAssertNil(hours.style.onMenu, behaviors[7])
            XCTAssertNil(hours.style.onLongPress, behaviors[7])
            XCTAssertNil(hours.style.onLink, behaviors[7])
            XCTAssertEqual(calls, [["button", "1", "zone"], ["button", "1", "row"], ["button", "1", "row"], ["button", "1", "zone"]], behaviors[7])
        }
    }

    private static let legacyNotesBehaviors = [
        "A note with custom emoji shares the info card with the other rows, retaining its frame and separator",
        "The note shows its lowercase label, private description, and full accessibility value",
        "The text retains bold, italic, medium italic, code font and ink, strikethrough, underline, spoiler and quote formatting",
        "Custom emoji retain the embedded glyph slot and file id and use the note's text tint, including white on colored profiles",
        "Notes support whole-text selection and copying",
        "Text links, mentions, hashtags, tap-to-copy code and formatted dates are delivered to their legacy actions",
        "Copy Notes is reached through the legacy row menu, with no inline copy button or ordinary row action",
        "A long note shows three lines with More; expanding reveals the rest in the same row, including its links",
    ]

    private static let legacyFooterBehaviors = [
        "Privacy policy uses the footer's gray and link colors and opens externally through the legacy link handler",
        "Created by shows a gray </> prefix and accent @name, which opens the manager profile",
        "Invited by and Current bot owner use gray text and accent peer titles, which open those profiles",
        "Unavailable is gray and has no link",
        "Footers retain their measured frames, follow the card in legacy sorted order, and leave the card row IDs and separators intact",
        "With a profile gradient, footers keep their original text colors and have no card, separator, menu, selection or row tap",
        "Footer actions only navigate through links and do not change the rows",
    ]

    func testFormattedNotesAndEmojiShareTheInfoCardAndUseTheLegacyMenuAndLinks() throws {
        let behaviors = Self.legacyNotesBehaviors
        let spans: [Value] = [
            .record(["text": "Bold ", "weight": "semibold", "size": 13]),
            .record(["text": "italic ", "italic": .bool(true), "size": 13]),
            .record(["text": "both ", "weight": "medium", "italic": .bool(true), "size": 13]),
            .record(["text": "Code", "mono": .bool(true), "code": .bool(true), "size": 13,
                     "weight": "medium", "color": "#a23c63ff", "link": "0:0"]),
            .record(["text": " old ", "strike": .bool(true)]),
            .record(["text": "underline", "underline": .bool(true)]),
            .record(["text": " secret ", "spoiler": .bool(true)]),
            .record(["text": "🤡", "emoji": "9409", "size": 13]),
            .record(["text": "\nTelegram", "color": "#168acdff", "link": "0:1"]),
            .record(["text": " @lab", "link": "0:2"]),
            .record(["text": " Carol", "link": "0:3"]),
            .record(["text": " #lab", "link": "0:4"]),
            .record(["text": " Dec 1", "color": "#168acdff", "link": "0:5"]),
            .record(["text": "\nQuote", "quote": .record(["id": "1", "color": "#168acdff", "icon": "icon.quote", "space": 4])]),
        ]
        let plain = Value.string(LoomSpans.plainText(.list(spans)))
        for ink in ["#161616ff", "#ffffffff"] {
            calls.removeAll()
            let runtime = try runtime([notes(0, ["spans": .list(spans), "plain": plain, "textColor": .string(ink)]),
                                       row(1, ["label": "username", "border": .bool(false)])])
            let note = try XCTUnwrap(element(runtime, "r0"), behaviors[0])
            let next = try XCTUnwrap(element(runtime, "r1"), behaviors[0])
            XCTAssertEqual(note.frame.size, CGSize(width: 380, height: 93), behaviors[0])
            XCTAssertEqual(note.frame.minX, next.frame.minX, behaviors[0])
            XCTAssertEqual(docFrame(note).maxY, docFrame(next).minY, behaviors[0])
            XCTAssertNotNil(descendant(note) { $0.kind == .rect && $0.style.background == ColorRef(string: "#e0e0e0ff") }, behaviors[0])
            XCTAssertNotNil(descendant(note) { $0.style.text == "notes" }, behaviors[1])
            let description = try XCTUnwrap(descendant(note) { $0.style.text == "only visible to you" }, behaviors[1])
            XCTAssertEqual(description.frame, CGRect(x: 270, y: 12, width: 96, height: 15), behaviors[1])
            let value = try XCTUnwrap(descendant(note) { $0.style.accessibilityLabel == "notes" }, behaviors[1])
            XCTAssertEqual(value.style.accessibilityValue, plain, behaviors[1])
            XCTAssertEqual(value.style.font.size, 13, behaviors[2])

            let rich = LoomSpans.parse(value.style.spans)
            guard rich.runs.count == spans.count else {
                XCTFail(behaviors[2])
                return
            }
            XCTAssertEqual(rich.runs[0].weight, "semibold", behaviors[2])
            XCTAssertTrue(rich.runs[1].italic, behaviors[2])
            XCTAssertEqual(rich.runs[2].weight, "medium", behaviors[2])
            XCTAssertTrue(rich.runs[2].italic, behaviors[2])
            XCTAssertTrue(rich.runs[3].code && rich.runs[3].mono, behaviors[2])
            XCTAssertEqual(rich.runs[3].size, 13, behaviors[2])
            XCTAssertEqual(rich.runs[3].weight, "medium", behaviors[2])
            XCTAssertEqual(rich.runs[3].color, ColorRef(string: "#a23c63ff"), behaviors[2])
            XCTAssertNil(rich.runs[3].background, behaviors[2])
            XCTAssertTrue(rich.runs[4].strike, behaviors[2])
            XCTAssertTrue(rich.runs[5].underline, behaviors[2])
            XCTAssertEqual(rich.spoilers, [rich.runs[6].range], behaviors[2])
            XCTAssertEqual(rich.quotes.first?.quote.icon, "icon.quote", behaviors[2])
            XCTAssertEqual(rich.emojis.map(\.id), ["9409"], behaviors[3])
            XCTAssertEqual((rich.string as NSString).substring(with: rich.runs[7].range), "🤡", behaviors[3])
            XCTAssertEqual(value.style.foreground, ColorRef(string: ink), behaviors[3])
            XCTAssertTrue(value.style.selectable && value.style.selectWhole, behaviors[4])
            XCTAssertNotEqual(runtime.document.meta["acceptsFocus"], .bool(false), behaviors[4])

            let links = rich.links.map(\.target)
            XCTAssertEqual(links, (0..<6).map { "0:\($0)" }, behaviors[5])
            for link in links {
                runtime.perform(action: try XCTUnwrap(value.style.onLink), on: value, arguments: [.string(link)])
            }
            XCTAssertNil(note.style.onTap, behaviors[6])
            XCTAssertNil(element(runtime, "copy:r0"), behaviors[6])
            runtime.perform(action: try XCTUnwrap(note.style.onMenu), on: note)
            runtime.perform(action: try XCTUnwrap(value.style.onMenu), on: value)
            runtime.perform(action: try XCTUnwrap(note.style.onLongPress), on: note)
            XCTAssertEqual(calls, links.map { ["link", $0] } + Array(repeating: ["button", "0", "menu"], count: 3), behaviors[6])
        }
    }

    func testNotesMoreRevealsTheRestInPlace() throws {
        let behavior = Self.legacyNotesBehaviors[7]
        let preview: [Value] = [.record(["text": "First\nSecond\nThird", "italic": .bool(true)])]
        let full = preview + [.record(["text": "\n"]), .record(["text": "Fourth", "link": "0:0"])]
        let plain: Value = "First\nSecond\nThird\nFourth"
        let runtime = try runtime([
            notes(0, ["spans": .list(preview), "plain": plain, "more": .bool(true),
                      "moreSpans": .list([.record(["text": "more", "link": "more:0"])]), "moreW": 40, "moreH": 17]),
            row(1),
        ], expandedRows: [notes(0, ["spans": .list(full), "plain": plain, "height": 111]), row(1)])
        let note = try XCTUnwrap(element(runtime, "r0"), behavior)
        XCTAssertEqual(descendant(note) { $0.style.accessibilityLabel == "notes" }?.style.spans, .list(preview), behavior)
        let more = try XCTUnwrap(element(runtime, "more:r0"), behavior)
        runtime.perform(action: try XCTUnwrap(more.style.onLink), on: more, arguments: ["more:0"])
        _ = runtime.flush()

        XCTAssertTrue(element(runtime, "r0") === note, behavior)
        XCTAssertEqual(note.style.height, 111, behavior)
        XCTAssertNil(element(runtime, "more:r0"), behavior)
        let value = try XCTUnwrap(descendant(note) { $0.style.accessibilityLabel == "notes" }, behavior)
        XCTAssertEqual(value.style.spans, .list(full), behavior)
        runtime.perform(action: try XCTUnwrap(value.style.onLink), on: value, arguments: ["0:0"])
        XCTAssertEqual(calls, [["link", "more:0"], ["link", "0:0"]], behavior)
    }

    func testFootersFollowCardWithOnlyLegacyTextLinks() throws {
        let behaviors = Self.legacyFooterBehaviors
        let gray: Value = "#828282ff"
        let listGray: Value = "#757575ff"
        let accent: Value = "#3985c6ff"
        let link: Value = "#168acdff"
        let profileSeparator = "#ffffff26"
        let footers: [(spans: [Value], fontSize: Double, textWidth: Double, textHeight: Double, rule: String)] = [
            ([
                .record(["text": "By launching this mini app, you agree to the ", "color": listGray]),
                .record(["text": "Telegram Terms of Service Mini Apps.", "color": link, "link": "2:0"]),
            ], 11.5, 320, 28, behaviors[0]),
            ([
                .record(["text": "</> Created by ", "color": gray]),
                .record(["text": "@labmanager", "color": accent, "link": "3:0"]),
            ], 13, 160, 16, behaviors[1]),
            ([
                .record(["text": "Invited by ", "color": gray]),
                .record(["text": "Lab Inviter", "color": accent, "link": "4:0"]),
            ], 13, 120, 16, behaviors[2]),
            ([
                .record(["text": "Current bot owner ", "color": gray]),
                .record(["text": "Lab Owner", "color": accent, "link": "5:0"]),
            ], 13, 180, 16, behaviors[2]),
            ([
                .record(["text": "Invited by Unavailable", "color": gray]),
            ], 13, 135, 16, behaviors[3]),
        ]
        let cardRows = [
            row(0, ["label": "username"]),
            about(1, ["border": .bool(false), "launchTitle": "Open App", "height": .double(107)]),
        ]
        let footerRows: [Value] = footers.enumerated().map { offset, footer in
            let index = offset + cardRows.count
            return .record([
                "id": .string("r\(index)"), "index": .int(index), "kind": "footer",
                "spans": .list(footer.spans), "fontSize": .double(footer.fontSize),
                "textX": .double(14), "textY": .double(9), "textWidth": .double(footer.textWidth),
                "textHeight": .double(footer.textHeight), "height": .double(footer.textHeight + 11),
            ])
        }
        let runtime = try runtime(cardRows + footerRows, cardStyle: [
            "separator": .string(profileSeparator), "fill": "#253855ff", "fillClear": "#25385500", "icon": "white",
        ])
        let username = try XCTUnwrap(element(runtime, "r0"))
        let about = try XCTUnwrap(element(runtime, "r1"))
        XCTAssertEqual(docFrame(username).maxY, docFrame(about).minY, behaviors[4])
        XCTAssertNotNil(descendant(username) { $0.kind == .rect && $0.style.background == ColorRef(string: profileSeparator) }, behaviors[4])
        XCTAssertNil(descendant(about) { $0.kind == .rect }, behaviors[4])
        XCTAssertNotNil(element(runtime, "launch:r1"))

        var top = docFrame(about).maxY
        for (offset, footer) in footers.enumerated() {
            let index = offset + cardRows.count
            let row = try XCTUnwrap(element(runtime, "r\(index)"))
            let text = try XCTUnwrap(descendant(row) { $0.kind == .text })
            XCTAssertEqual(docFrame(row), CGRect(x: 0, y: top, width: 380, height: footer.textHeight + 11), behaviors[4])
            XCTAssertEqual(text.frame, CGRect(x: 14, y: 9, width: footer.textWidth, height: footer.textHeight), behaviors[4])
            XCTAssertEqual(text.style.font.size, footer.fontSize, footer.rule)
            XCTAssertEqual(text.style.spans, .list(footer.spans), footer.rule)
            XCTAssertNil(row.style.background, behaviors[5])
            XCTAssertNil(row.style.onTap, behaviors[5])
            XCTAssertNil(row.style.onMenu, behaviors[5])
            XCTAssertNil(row.style.onLongPress, behaviors[5])
            XCTAssertNil(descendant(row) {
                $0.kind == .rect || $0.style.background != nil || $0.style.selectable ||
                    $0.style.onTap != nil || $0.style.onMenu != nil || $0.style.onLongPress != nil
            }, behaviors[5])

            let links = LoomSpans.parse(text.style.spans).links.map(\.target)
            XCTAssertEqual(links, index == 6 ? [] : ["\(index):0"], footer.rule)
            for link in links {
                runtime.perform(action: try XCTUnwrap(text.style.onLink), on: text, arguments: [.string(link)])
            }
            top = docFrame(row).maxY
        }
        _ = runtime.flush()
        XCTAssertEqual(calls, [["link", "2:0"], ["link", "3:0"], ["link", "4:0"], ["link", "5:0"]], behaviors[6])
        XCTAssertTrue(element(runtime, "r0") === username, behaviors[6])
        XCTAssertTrue(element(runtime, "r1") === about, behaviors[6])
        XCTAssertEqual(element(runtime, "r6").map(docFrame)?.maxY, top, behaviors[6])
    }

    func testAboutLabelSelectableEntitiesAndLinksStayInTheInfoCard() throws {
        let spans: [Value] = [
            .record(["text": "See "]),
            .record(["text": "https://telegram.org", "link": "0:0"]),
            .record(["text": ", "]),
            .record(["text": "@labbot", "link": "0:1"]),
            .record(["text": " and "]),
            .record(["text": "#lab", "link": "0:2"]),
            .record(["text": " or "]),
            .record(["text": "ton://transfer/lab", "link": "0:3"]),
        ]
        let plain: Value = "See https://telegram.org, @labbot and #lab or ton://transfer/lab"
        let runtime = try runtime([
            about(0, ["spans": .list(spans), "plain": plain, "labelColor": "#ddeeffff"]),
            row(1, ["label": "username", "border": .bool(false)]),
        ])
        let about = try XCTUnwrap(element(runtime, "r0"))
        let username = try XCTUnwrap(element(runtime, "r1"))
        let label = try XCTUnwrap(descendant(about) { $0.style.text == "about" })
        let value = try XCTUnwrap(descendant(about) { $0.style.accessibilityLabel == "about" })

        XCTAssertEqual(docFrame(about).maxY, docFrame(username).minY)
        XCTAssertEqual(label.style.foreground, ColorRef(string: "#ddeeffff"))
        XCTAssertEqual(value.style.spans, .list(spans))
        XCTAssertEqual(value.style.accessibilityValue, plain)
        XCTAssertTrue(value.style.selectable)
        XCTAssertNotEqual(runtime.document.meta["acceptsFocus"], .bool(false))
        XCTAssertNil(about.style.onTap)
        XCTAssertNil(element(runtime, "copy:r0"))
        XCTAssertNil(element(runtime, "more:r0"))
        XCTAssertNil(element(runtime, "launch:r0"))
        XCTAssertNotNil(descendant(about) { $0.kind == .rect && $0.style.background == ColorRef(string: "#e0e0e0ff") })
        XCTAssertNil(descendant(username) { $0.kind == .rect })

        for id in ["0:0", "0:1", "0:2", "0:3"] {
            runtime.perform(action: try XCTUnwrap(value.style.onLink), on: value, arguments: [.string(id)])
        }
        XCTAssertEqual(calls, [["link", "0:0"], ["link", "0:1"], ["link", "0:2"], ["link", "0:3"]])
    }

    func testAboutCopyAndTranslateMenuUsesTheLegacyRowMenu() throws {
        let runtime = try runtime([row(0), about(1)])
        let about = try XCTUnwrap(element(runtime, "r1"))
        runtime.perform(action: try XCTUnwrap(about.style.onMenu), on: about)
        runtime.perform(action: try XCTUnwrap(about.style.onLongPress), on: about)
        XCTAssertEqual(calls, [["button", "1", "menu"], ["button", "1", "menu"]])
        XCTAssertNil(element(runtime, "r0")?.style.onLongPress)
    }

    func testAboutMoreRevealsRemainingLinesAndTheirLinksInPlace() throws {
        let preview: Value = "First line\nSecond line\nThird line"
        let full = preview.text + "\nhttps://telegram.org"
        let previewSpans: [Value] = [.record(["text": preview])]
        let fullSpans = previewSpans + [.record(["text": "\n"]), .record(["text": "https://telegram.org", "link": "0:0"])]
        let runtime = try runtime([
            about(0, ["spans": .list(previewSpans), "plain": .string(full), "height": .double(93),
                      "more": .bool(true), "moreSpans": .list([.record(["text": "more", "link": "more:0"])]),
                      "moreW": .double(40), "moreH": .double(17)]),
            row(1),
        ], expandedRows: [
            about(0, ["spans": .list(fullSpans), "plain": .string(full), "height": .double(111)]),
            row(1),
        ])
        let collapsed = try XCTUnwrap(element(runtime, "r0"))
        XCTAssertEqual(descendant(collapsed) { $0.style.accessibilityLabel == "about" }?.style.spans, .list(previewSpans))
        let more = try XCTUnwrap(element(runtime, "more:r0"))
        runtime.perform(action: try XCTUnwrap(more.style.onLink), on: more, arguments: ["more:0"])
        _ = runtime.flush()

        let expanded = try XCTUnwrap(element(runtime, "r0"))
        XCTAssertTrue(expanded === collapsed)
        XCTAssertEqual(expanded.style.height, 111)
        XCTAssertNil(element(runtime, "more:r0"))
        let value = try XCTUnwrap(descendant(expanded) { $0.style.accessibilityLabel == "about" })
        XCTAssertEqual(value.style.spans, .list(fullSpans))
        XCTAssertTrue(value.style.selectable)
        runtime.perform(action: try XCTUnwrap(value.style.onLink), on: value, arguments: ["0:0"])
        XCTAssertEqual(calls, [["link", "more:0"], ["link", "0:0"]])
        XCTAssertNotNil(element(runtime, "r1"))
    }

    func testAboutAppAndAgentSetupButtonsAndEmptyAbout() throws {
        let runtime = try runtime([
            about(0, ["launchTitle": "Open App", "height": .double(107)]),
            about(1, ["launchTitle": "Add API Key", "height": .double(107)]),
            about(2, ["launchTitle": "Open App", "launchOnly": .bool(true), "hasMenu": .bool(false),
                      "selectable": .bool(false), "height": .double(60), "border": .bool(false)]),
        ])
        let launchOnlyRow = try XCTUnwrap(element(runtime, "r2"))
        XCTAssertNil(launchOnlyRow.style.onMenu)
        XCTAssertNil(launchOnlyRow.style.onLongPress)
        XCTAssertNil(descendant(launchOnlyRow) { $0.style.selectable || $0.style.text == "about" })
        for (index, title) in ["Open App", "Add API Key", "Open App"].enumerated() {
            let button = try XCTUnwrap(element(runtime, "launch:r\(index)"))
            XCTAssertEqual(button.style.accessibilityLabel, title)
            XCTAssertEqual(button.frame.size, CGSize(width: 360, height: 40))
            XCTAssertEqual(button.style.backdrop != .null, index == 2)
            runtime.perform(action: try XCTUnwrap(button.style.onTap), on: button)
        }
        XCTAssertEqual(calls, [["button", "0", "launch"], ["button", "1", "launch"], ["button", "2", "launch"]])
    }

    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
            CGSize(width: min(80, maxWidth), height: 17)
        }

        func imageSize(_ element: Element) -> CGSize { CGSize(width: 20, height: 20) }
    }

    private var calls: [[String]] = []

    private func hours(open: Bool, colored: Bool, revealed: Bool, zone: Bool?) -> Value {
        func field(_ text: String, _ color: String, x: Int, y: Int, width: Int, height: Int = 16, size: Int = 13, id: Int = 0) -> Value {
            .record(["id": .int(id), "text": .string(text), "color": .string(color), "size": .int(size),
                     "x": .int(x), "y": .int(y), "width": .int(width), "height": .int(height)])
        }
        let label = colored ? "#bdc9e5ff" : "#828282ff"
        let dayName = colored ? "#ffffffff" : "#161616ff"
        let status = open ? "Open" : "Closed"
        let today = open ? (zone == true ? "11:00 - 19:00" : "09:00 - 17:00") : "opens in 25 minutes"
        let firstDayHours = zone == true ? ["11:00 - 13:00", "15:00 - 19:00"] : ["09:00 - 11:00", "13:00 - 17:00"]
        let names = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
        let pill = zone.map { deviceTime -> Value in
            .record(["label": field(deviceTime ? "local time" : "my time", colored ? "#ffffffff" : "#168acdff", x: 5, y: 2, width: 50, height: 13, size: 11),
                     "background": colored ? "white@0.1" : "accent@0.1", "x": 290, "y": 51, "width": 60, "height": 17])
        }
        let days = names.enumerated().map { index, name -> Value in
            let y = index == 0 ? 8 : 28 + index * 24
            let lines = index == 0
                ? firstDayHours.enumerated().map { field($0.1, label, x: 260, y: y + $0.0 * 20, width: 90, id: $0.0) }
                : [field("Closed", label, x: 308, y: y, width: 42)]
            return .record(["id": .int(index), "name": field(name, dayName, x: 14, y: y, width: 90), "lines": .list(lines)])
        }
        let disclosure = ["Monday " + firstDayHours.joined(separator: ", ")] + names.dropFirst().map { $0 + " Closed" }
        let accessibilityValue = ([status, today] + (revealed ? disclosure : [])).joined(separator: ", ")
        let basicHeight = zone == nil ? 47 : 62
        let daysHeight = revealed ? 164 : 0
        let arrow = "peerRows:hours" + (revealed ? "Up." : "Down.") + (colored ? label : "theme")
        return .record([
            "id": "r1", "index": 1, "kind": "hours",
            "title": field("business hours", label, x: 14, y: 10, width: 88),
            "status": field(status, colored ? (open ? "#ffffffff" : label) : (open ? "#31a859ff" : "#f44336ff"),
                            x: 14, y: 30, width: 52, height: 17, size: 14),
            "today": field(today, label, x: 212, y: 30, width: 138),
            "arrow": .string(arrow), "arrowX": 356, "arrowY": 34, "arrowW": 10, "arrowH": 9,
            "zone": pill ?? .null, "days": .list(days), "daysY": .int(basicHeight), "daysHeight": .int(daysHeight),
            "height": .int(basicHeight + daysHeight + 10), "border": .bool(true),
            "accessibilityLabel": "business hours", "accessibilityValue": .string(accessibilityValue),
        ])
    }

    private func hoursCard(colored: Bool, revealed: Bool, deviceTime: Bool) -> [Value] {
        [row(0), hours(open: true, colored: colored, revealed: revealed, zone: deviceTime),
         row(2, ["label": "location", "border": .bool(false)])]
    }

    private func row(_ index: Int, _ fields: [String: Value] = [:]) -> Value {
        .record([
            "id": .string("r\(index)"), "index": .int(index), "label": "phone", "labelColor": "#999999ff", "labelHeight": .double(16),
            "spans": .list([.record(["text": "+1 555 0105"])]), "textWidth": .double(300), "textHeight": .double(17),
            "height": .double(57), "labelY": .double(10), "textY": .double(30), "border": .bool(true),
            "button": "", "qr": .bool(false), "selectable": .bool(true), "plain": "+1 555 0105",
            "buttonX": .double(350), "buttonY": .double(18), "buttonW": .double(20), "buttonH": .double(20), "buttonLabel": "Copy",
            "qrX": .double(326), "qrY": .double(18), "qrW": .double(20), "qrH": .double(20),
            "more": .bool(false), "moreSpans": .list([]),
            "moreX": .double(0), "moreY": .double(0), "moreW": .double(0), "moreH": .double(0), "shadowX": .double(0), "shadowY": .double(0),
        ].merging(fields) { _, override in override })
    }

    private func about(_ index: Int, _ fields: [String: Value] = [:]) -> Value {
        row(index, ["kind": "about", "label": "about", "hasMenu": .bool(true), "launchTitle": "",
                    "spans": .list([.record(["text": "Lab bot"])]), "plain": "Lab bot"].merging(fields) { _, override in override })
    }

    private func notes(_ index: Int, _ fields: [String: Value]) -> Value {
        row(index, ["kind": "notes", "label": "notes", "hasMenu": .bool(true), "textColor": "#161616ff", "fontSize": 13,
                    "height": 93, "textHeight": 53, "desc": "only visible to you", "descColor": "#828282ff",
                    "descSize": 12, "descX": 270, "descY": 12, "descW": 96, "descH": 15].merging(fields) { _, override in override })
    }

    private func card(_ rows: [Value], _ style: [String: Value]) -> Value {
        .record(["rows": .list(rows), "separator": "#e0e0e0ff", "icon": "", "fill": "#ffffffff", "fillClear": "#ffffff00", "width": .double(380)]
            .merging(style) { _, override in override })
    }

    private func runtime(_ rows: [Value], expandedRows: [Value]? = nil, cardStyle: [String: Value] = [:],
                         buttonRows: (([Value]) -> [Value]?)? = nil) throws -> LoomRuntime {
        let libraries = LoomTelegramLibraries.registry()
        var publish: ((Value) -> Void)?
        libraries.implementSource("peerRows.state") { [weak self] _, _, update in
            if let self { update(self.card(rows, cardStyle)) }
            publish = update
            return { publish = nil }
        }
        libraries.implementAction("peerRows.link") { [weak self] args, _ in
            guard let self else { return }
            self.calls.append(["link"] + args.map(\.text))
            if args == ["more:0"], let expandedRows { publish?(self.card(expandedRows, cardStyle)) }
        }
        libraries.implementAction("peerRows.button") { [weak self] args, _ in
            guard let self else { return }
            self.calls.append(["button"] + args.prefix(2).map(\.text))
            if let rows = buttonRows?(Array(args.prefix(2))) { publish?(self.card(rows, cardStyle)) }
        }
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let url = root.appendingPathComponent("PeerInfoUI/Sources/PeerInfoUI/Loom/peer.info.rows.loom")
        let source = try String(contentsOf: url, encoding: .utf8)
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app,
                                                               modules: LoomModules.fileResolver(root: url.deletingLastPathComponent())).encoded())
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        runtime.activateSources()
        layout(runtime)
        return runtime
    }

    private func layout(_ runtime: LoomRuntime) {
        _ = runtime.flush()
        LayoutEngine(measurer: Measurer()).layout(runtime.root, in: CGSize(width: 380, height: 2_000))
    }

    private func docFrame(_ element: Element) -> CGRect {
        var frame = element.frame
        var parent = element.parent
        while let current = parent {
            frame.origin.x += current.frame.minX
            frame.origin.y += current.frame.minY
            parent = current.parent
        }
        return frame
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        descendant(runtime.root) { $0.style.id == id }
    }

    private func descendant(_ element: Element, matching: (Element) -> Bool) -> Element? {
        var result: Element?
        element.forEachDescendant { if matching($0) { result = $0 } }
        return result
    }

    private static let legacyCardFillBehaviors = [
        "Consecutive card rows sit on one card: the card fill under them, rounded with the legacy 26 pt corners at the top of the first row and the bottom of the last; headers and footers have no card. A card of several rows clips with a path like the legacy partial-corner mask (curve \"path\"), a one-row card with the layer corner radius like the legacy all-corner rounded rect.",
        "A legacy style text row (profileStyle false) rounds its end of the card with 20 pt, as its GeneralRowContainerView does.",
        "With a profile colour the card has no flat fill: every card row has its own gradient in the host's profileCard space, sampled 8 times across the row at its screen position like PeerInfoCardAppearance.updateCard, and drawn through its own path mask (curve \"path\") so it renders in its own pass and dithers like the masked legacy row container; the personal channel gradient is inset and rounded like its card. Footers and headers have none.",
        "An action row is one row group around its thumb, and the host asks for the thumb in the window raster with the @window marker on a plain profile, so the engine dithers it like a legacy row container; an agent icon never asks.",
        "The 120 pt More shadow fades over its first 84 pt. The shadow and link background use the plain card fill or the profile gradient sampled at the link center. The link stays above both.",
        "On a profile colour, pressing an action, hours, location or personal channel row lays legacy's white 10 % overlay over the gradient (GeneralRowContainerView in the highlight state); without one, hours and location keep their plain press.",
        "Notes and info values draw their strikethrough like TGUIKit TextView (strikeStyle legacy).",
    ]

    func testCardRowsShareOneLegacyCardOrSampleTheProfileGradient() throws {
        let behaviors = Self.legacyCardFillBehaviors
        func field(_ corners: Value, _ key: String) -> Value? {
            guard case let .record(fields) = corners else { return nil }
            return fields[key]
        }
        func gradients(_ runtime: LoomRuntime) -> [Element] {
            var found: [Element] = []
            runtime.root.forEachDescendant {
                if case let .record(g) = $0.style.gradient, g["space"]?.asString == "profileCard" { found.append($0) }
            }
            return found
        }
        let rows = [row(0), row(1, ["border": .bool(false), "cardRadius": .double(20)]), botFooter(2, 2, "Only visible to you")]
        let plain = try runtime(rows)
        let first = try XCTUnwrap(element(plain, "r0"))
        let second = try XCTUnwrap(element(plain, "r1"))
        let footer = try XCTUnwrap(element(plain, "r2"))
        let group = try XCTUnwrap(ancestors(first).dropFirst().first { $0.style.clip }, behaviors[0])
        XCTAssertTrue(ancestors(second).contains { $0 === group }, behaviors[0])
        XCTAssertFalse(ancestors(footer).contains { $0.style.clip }, behaviors[0])
        XCTAssertEqual(docFrame(group), CGRect(x: 0, y: 0, width: 380, height: 114), behaviors[0])
        XCTAssertEqual(docFrame(footer).minY, 114, behaviors[0])
        XCTAssertEqual(field(group.style.corners, "topLeading")?.asDouble, 26, behaviors[0])
        XCTAssertEqual(field(group.style.corners, "topTrailing")?.asDouble, 26, behaviors[0])
        XCTAssertEqual(field(group.style.corners, "bottomLeading")?.asDouble, 20, behaviors[1])
        XCTAssertEqual(field(group.style.corners, "bottomTrailing")?.asDouble, 20, behaviors[1])
        XCTAssertEqual(field(group.style.corners, "curve")?.asString, "path", behaviors[0])
        let single = try runtime([row(0, ["border": .bool(false)])])
        let singleGroup = try XCTUnwrap(ancestors(try XCTUnwrap(element(single, "r0"))).dropFirst().first { $0.style.clip }, behaviors[0])
        XCTAssertEqual(field(singleGroup.style.corners, "topLeading")?.asDouble, 26, behaviors[0])
        XCTAssertEqual(field(singleGroup.style.corners, "bottomLeading")?.asDouble, 26, behaviors[0])
        XCTAssertNotEqual(field(singleGroup.style.corners, "curve")?.asString, "path", behaviors[0])
        let fill = try XCTUnwrap(descendant(group) { $0.style.background == ColorRef(string: "#ffffffff") }, behaviors[0])
        XCTAssertTrue(ancestors(first).contains { $0 === fill }, behaviors[0])
        XCTAssertTrue(gradients(plain).isEmpty, behaviors[2])
        XCTAssertNil(descendant(plain.root) { $0.kind == .media }, behaviors[2])

        plain.set("data", card(rows, ["icon": "white", "fill": "#253855ff"]))
        layout(plain)
        let coloured = try XCTUnwrap(ancestors(try XCTUnwrap(element(plain, "r0"))).dropFirst().first { $0.style.clip }, behaviors[2])
        XCTAssertNil(descendant(coloured) { $0.style.background == ColorRef(string: "#253855ff") }, behaviors[2])
        XCTAssertNil(descendant(plain.root) { $0.kind == .media }, behaviors[2])
        let fills = gradients(plain)
        XCTAssertEqual(fills.map(docFrame), [CGRect(x: 0, y: 0, width: 380, height: 57), CGRect(x: 0, y: 57, width: 380, height: 57)], behaviors[2])
        for gradient in fills {
            XCTAssertTrue(ancestors(gradient).contains { $0 === coloured }, behaviors[2])
            guard case let .record(g) = gradient.style.gradient else { return XCTFail(behaviors[2]) }
            XCTAssertNil(g["samples"], behaviors[2])
            XCTAssertNil(gradient.style.onTap, behaviors[2])
            XCTAssertEqual(field(gradient.style.corners, "curve")?.asString, "path", behaviors[2])
            XCTAssertGreaterThan(field(gradient.style.corners, "all")?.asDouble ?? 0, 0, behaviors[2])
            XCTAssertLessThan(field(gradient.style.corners, "all")?.asDouble ?? 1, 0.5, behaviors[2])
        }

        let channel = try runtime([personalChannelRecord(preview: "Field report", date: "Nov 23", colored: true)], cardStyle: ["icon": "white"])
        let channelFill = try XCTUnwrap(gradients(channel).first, behaviors[2])
        XCTAssertEqual(gradients(channel).count, 1, behaviors[2])
        XCTAssertEqual(docFrame(channelFill), CGRect(x: 0, y: 29, width: 380, height: 69), behaviors[2])
        XCTAssertEqual(channelFill.style.cornerRadius, 26, behaviors[2])
    }

    func testActionRowsGroupTheirThumbForTheWindowRaster() throws {
        let behaviors = Self.legacyCardFillBehaviors
        let thumb = botAction(7, 0, "Stars Balance", leadingIcon: "peerRows:action:7:#2481ccff@window")
        let agent = botAction(8, 1, "OpenAI", leadingIcon: "peerRows:agentIcon:0:30:#2481ccff:OpenAI")
        let runtime = try runtime([thumb, agent])
        let row = try XCTUnwrap(element(runtime, "r7"))
        XCTAssertEqual(row.style.mask, .string("row"), behaviors[3])
        XCTAssertEqual(element(runtime, "icon:r7")?.style.mask, .string("thumb"), behaviors[3])
        XCTAssertEqual(element(runtime, "icon:r7")?.style.image, "peerRows:action:7:#2481ccff@window", behaviors[3])
        XCTAssertEqual(element(runtime, "icon:r8")?.style.image, "peerRows:agentIcon:0:30:#2481ccff:OpenAI", behaviors[3])

        let coloured = botAction(7, 0, "Stars Balance", leadingIcon: "peerRows:action:7:#2481ccff")
        runtime.set("data", card([coloured, agent], ["icon": "white"]))
        layout(runtime)
        XCTAssertEqual(element(runtime, "icon:r7")?.style.image, "peerRows:action:7:#2481ccff", behaviors[3])
    }

    func testProfileColourPressesOverlayTheGradientLikeLegacy() throws {
        let behaviors = Self.legacyCardFillBehaviors
        let white = ColorRef(string: "#ffffff1a")
        for colored in [false, true] {
            let press: Value = colored ? "#ffffff1a" : ""
            let location: Value = .record([
                "id": "r5", "index": 5, "kind": "location", "height": 70, "border": .bool(false), "pressColor": press,
                "title": .record(["text": "location", "size": 13, "color": "#828282ff", "x": 14, "y": 10, "width": 49, "height": 16]),
                "address": .record(["text": "12 Market Street", "size": 14, "color": "#161616ff", "x": 14, "y": 30, "width": 158, "height": 17]),
                "accessibilityLabel": "location", "accessibilityValue": "12 Market Street",
                "map": "peerRows:locationMap:map", "mapX": 316, "mapY": 10, "mapW": 50, "mapH": 50,
                "pin": "peerRows:locationPin", "pinX": 13, "pinY": 13, "pinSize": 25,
            ])
            var opening = hours(open: true, colored: colored, revealed: false, zone: nil)
            if case var .record(fields) = opening {
                fields["pressColor"] = press
                opening = .record(fields)
            }
            let runtime = try runtime([opening, location, action(2, "Encryption Key", border: false, pressColor: colored ? "#ffffff1a" : "highlight")],
                                      cardStyle: colored ? ["icon": "white", "fill": "#253855ff"] : [:])
            for id in ["r1", "r5", "r2"] {
                let target = try XCTUnwrap(element(runtime, id), behaviors[5])
                XCTAssertNotNil(target.style.onTap, behaviors[5])
            }
            XCTAssertEqual(element(runtime, "r1")?.style.pressColor, colored ? white : nil, behaviors[5])
            XCTAssertEqual(element(runtime, "r5")?.style.pressColor, colored ? white : nil, behaviors[5])
            XCTAssertEqual(element(runtime, "r2")?.style.pressColor, colored ? white : ColorRef(string: "highlight"), behaviors[5])
        }
    }

    func testNotesAndInfoValuesDrawTheirStrikeLikeLegacy() throws {
        let behaviors = Self.legacyCardFillBehaviors
        let runtime = try runtime([
            notes(0, ["spans": .list([.record(["text": "old", "strike": .bool(true)])]), "plain": "old"]),
            about(1, ["spans": .list([.record(["text": "gone", "strike": .bool(true)])]), "plain": "gone"]),
        ])
        let note = try XCTUnwrap(descendant(try XCTUnwrap(element(runtime, "r0"))) { $0.style.accessibilityLabel == "notes" }, behaviors[6])
        let bio = try XCTUnwrap(descendant(try XCTUnwrap(element(runtime, "r1"))) { $0.style.accessibilityLabel == "about" }, behaviors[6])
        XCTAssertTrue(note.style.legacyStrike, behaviors[6])
        XCTAssertTrue(bio.style.legacyStrike, behaviors[6])
    }

    private func ancestors(_ element: Element) -> [Element] {
        Array(sequence(first: element, next: { $0.parent }))
    }

    func testAboutMoreUsesTheLegacyShadowAndKeepsTheLinkOnTop() throws {
        let behaviors = Self.legacyCardFillBehaviors
        func field(_ value: Value, _ key: String) -> Value? {
            guard case let .record(fields) = value else { return nil }
            return fields[key]
        }
        let rows = [
            about(0, ["spans": .list([.record(["text": "First line\nSecond line\nThird line"])]), "height": .double(93),
                      "more": .bool(true), "moreSpans": .list([.record(["text": "more", "link": "more:0"])]),
                      "moreX": .double(316), "moreY": .double(66), "moreW": .double(40), "moreH": .double(17),
                      "shadowX": .double(266), "shadowY": .double(63)]),
        ]
        for profileColor in ["", "white"] {
            let runtime = try runtime(rows, cardStyle: ["icon": .string(profileColor), "fill": "#253855ff"])
            let shadow = try XCTUnwrap(element(runtime, "more:shadow:r0"))
            let background = try XCTUnwrap(element(runtime, "more:background:r0"))
            let more = try XCTUnwrap(element(runtime, "more:r0"))
            XCTAssertEqual(shadow.frame, CGRect(x: 266, y: 63, width: 120, height: 20), behaviors[4])
            XCTAssertEqual(background.frame, CGRect(x: 316, y: 66, width: 40, height: 17), behaviors[4])
            XCTAssertEqual(more.frame, CGRect(x: 326, y: 66, width: 30, height: 17), behaviors[4])
            XCTAssertNil(shadow.style.onTap, behaviors[4])
            XCTAssertNil(background.style.onTap, behaviors[4])
            XCTAssertNotNil(more.style.onLink, behaviors[4])
            if profileColor.isEmpty {
                XCTAssertEqual(background.style.background, ColorRef(string: "#253855ff"), behaviors[4])
                XCTAssertEqual(field(shadow.style.gradient, "stops"), .list([0, 0.7, 1]), behaviors[4])
            } else {
                XCTAssertTrue(field(shadow.style.gradient, "space") == "profileMore" ||
                    descendant(shadow) { field($0.style.gradient, "space") == "profileMore" } != nil, behaviors[4])
                XCTAssertEqual(field(background.style.gradient, "space"), "profileMore", behaviors[4])
                let mask = try XCTUnwrap(shadow.children.first { $0.style.maskContent }, behaviors[4])
                let ramp = try XCTUnwrap(descendant(mask) { $0.style.gradient != .null }, behaviors[4])
                XCTAssertEqual(field(ramp.style.gradient, "stops"), .list([0, 0.7, 1]), behaviors[4])
            }
        }
    }

    func testNotesCodeHeaderUsesTheOriginalRowAction() throws {
        let runtime = try runtime([
            notes(0, ["spans": .list([.record(["text": "let note = 42"])]),
                      "codeHeaders": .list([.record(["id": 0, "x": 0, "y": 0, "width": 160, "height": 22])])]),
        ])
        let header = try XCTUnwrap(element(runtime, "code:r0:0"))
        XCTAssertEqual(header.frame, CGRect(x: 14, y: 30, width: 160, height: 22))
        XCTAssertEqual(header.style.accessibilityRole, "none")
        let action = try XCTUnwrap(header.style.onTap)
        runtime.perform(action: action, on: header)
        XCTAssertEqual(calls, [["button", "0", "code:0"]])
    }

    func testVerificationCodeHeaderUsesTheCaptionInsetAndOriginalRowAction() throws {
        let footer: Value = .record([
            "id": "r3", "index": 3, "kind": "footer", "hosted": .bool(true), "fontSize": 13,
            "spans": .list([.record(["text": "let fingerprint = 42"])]),
            "textX": 14, "textY": 9, "textWidth": 240, "textHeight": 48, "height": 59,
            "codeHeaders": .list([.record(["id": 0, "x": 4, "y": 5, "width": 220, "height": 22])]),
        ])
        let runtime = try runtime([footer])
        let row = try XCTUnwrap(element(runtime, "r3"))
        let text = try XCTUnwrap(element(runtime, "section-text:3"))
        let header = try XCTUnwrap(element(runtime, "code:r3:0"))
        XCTAssertNil(row.style.onTap)
        XCTAssertFalse(text.style.selectable)
        XCTAssertEqual(header.frame, CGRect(x: 18, y: 14, width: 220, height: 22))
        XCTAssertEqual(header.style.accessibilityRole, "none")
        runtime.perform(action: try XCTUnwrap(header.style.onTap), on: header)
        XCTAssertEqual(calls, [["button", "3", "code:0"]])
    }

    func testRowUpdatesDoNotAnimateUnlessTheHoursRowResizes() throws {
        let still = try runtime([row(0), row(1, ["border": .bool(false)])], cardStyle: ["resizeDuration": .double(0)])
        XCTAssertEqual(try XCTUnwrap(element(still, "r0")).style.animation, 0)
        XCTAssertEqual(try XCTUnwrap(element(still, "r1")).style.animation, 0)
        let resizing = try runtime([row(0)], cardStyle: ["resizeDuration": .double(0.2)])
        XCTAssertEqual(try XCTUnwrap(element(resizing, "r0")).style.animation, 0.2)
    }

    func testValueRowsWithoutLinksSelectTheWholeValueOnDoubleClick() throws {
        let runtime = try runtime([
            row(0, ["selectable": .null, "isTextSelectable": true, "canCopy": true, "selectAll": true]),
            row(1, ["selectable": .null, "isTextSelectable": true, "canCopy": true, "label": "bio", "selectAll": false]),
            row(2, ["selectable": .null, "isTextSelectable": true, "canCopy": false]),
            row(3, ["selectable": .null, "isTextSelectable": false, "canCopy": true, "border": false]),
        ])
        let phone = try XCTUnwrap(descendant(try XCTUnwrap(element(runtime, "r0"))) { $0.style.selectable })
        let bio = try XCTUnwrap(descendant(try XCTUnwrap(element(runtime, "r1"))) { $0.style.selectable })
        XCTAssertTrue(phone.style.selectWhole)
        XCTAssertFalse(bio.style.selectWhole)
        XCTAssertFalse(try XCTUnwrap(element(runtime, "value:r2")).style.selectable)
        XCTAssertFalse(try XCTUnwrap(element(runtime, "value:r3")).style.selectable)
    }

    func testBirthdayKeepsSelectableDateAndSeparateGiftAccessibility() throws {
        let value = "October 14, 1992"
        let base: [String: Value] = [
            "kind": "birthday", "label": "birthday", "accessibilityLabel": "birthday", "plain": .string(value), "textWidth": 108,
            "spans": .list([.record(["text": .string(value)])]), "hasMenu": .bool(true),
        ]
        let withGift = row(0, base.merging(["button": "gift", "buttonLabel": "Gift, birthday"]) { _, new in new })
        let withoutGift = row(0, base)
        let runtime = try runtime([withGift])
        let birthday = try XCTUnwrap(element(runtime, "r0"))
        XCTAssertNil(birthday.style.onTap)
        let date = try XCTUnwrap(descendant(birthday) { $0.style.accessibilityLabel == "birthday" })
        XCTAssertEqual(date.style.accessibilityRole, "button")
        XCTAssertEqual(date.style.accessibilityValue, .string(value))
        XCTAssertEqual(docFrame(date), CGRect(x: 14, y: 30, width: 108, height: 17))
        let selectable = try XCTUnwrap(descendant(date) { $0.style.selectable })
        XCTAssertTrue(selectable.style.selectWhole)
        XCTAssertEqual(selectable.style.accessibilityRole, "none")
        let gift = try XCTUnwrap(element(runtime, "birthday:gift"))
        XCTAssertEqual(gift.style.pressScale, 1.03)
        runtime.perform(action: try XCTUnwrap(gift.style.onLongPress), on: gift)
        XCTAssertTrue(calls.isEmpty)
        XCTAssertEqual(gift.style.accessibilityLabel, "Gift, birthday")
        runtime.perform(action: try XCTUnwrap(date.style.onAccessibilityPress), on: date)
        runtime.perform(action: try XCTUnwrap(gift.style.onTap), on: gift)
        XCTAssertEqual(calls, [["button", "0", "row"], ["button", "0", "gift"]])
        runtime.set("data", card([withoutGift], [:]))
        layout(runtime)
        XCTAssertNil(element(runtime, "birthday:gift"))
        XCTAssertTrue(element(runtime, "r0") === birthday)
        XCTAssertTrue(descendant(birthday) { $0.style.accessibilityLabel == "birthday" } === date)
    }

    func testRowsButtonsLinksAndMore() throws {
        let runtime = try runtime([
            row(0, ["button": "copy"]),
            row(1, ["label": "username", "qr": .bool(true), "spans": .list([.record(["text": "@carolwood", "link": "1:0"])])]),
            row(2, ["label": "bio", "more": .bool(true), "moreSpans": .list([.record(["text": "more", "link": "more:2"])])]),
            row(3, ["label": "birthday", "button": "gift", "border": .bool(false)]),
        ])
        for id in ["r0", "r1", "r2", "r3"] { XCTAssertNotNil(element(runtime, id), id) }
        XCTAssertNil(element(runtime, "copy:r1"))
        XCTAssertNil(element(runtime, "more:r0"))

        let copy = try XCTUnwrap(element(runtime, "copy:r0"))
        runtime.perform(action: try XCTUnwrap(copy.style.onTap), on: copy)
        let qr = try XCTUnwrap(element(runtime, "qr:r1"))
        runtime.perform(action: try XCTUnwrap(qr.style.onTap), on: qr)
        let gift = try XCTUnwrap(element(runtime, "gift:r3"))
        XCTAssertNil(gift.style.onLongPress)
        runtime.perform(action: try XCTUnwrap(gift.style.onTap), on: gift)
        let more = try XCTUnwrap(element(runtime, "more:r2"))
        runtime.perform(action: try XCTUnwrap(more.style.onLink), on: more, arguments: [.string("more:2")])
        _ = runtime.flush()

        XCTAssertEqual(calls, [["button", "0", "copy"], ["button", "1", "qr"], ["button", "3", "gift"], ["link", "more:2"]])
    }

    func testActionRowsRunTheirAction() throws {
        let runtime = try runtime([action(0, "Add Contact", border: true), action(1, "Block User", border: false)])
        for id in ["r0", "r1"] {
            let row = try XCTUnwrap(element(runtime, id), id)
            runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        }
        XCTAssertNil(element(runtime, "copy:r0"))
        XCTAssertEqual(calls, [["button", "0", "row"], ["button", "1", "row"]])
    }

    func testHostedActionCaptionsExposeTheFullValueAndKeepTheRowAction() throws {
        let title: Value = .list([.record(["text": "Discussion", "host": "action-title", "gen": 1])])
        let valueSpans: Value = .list([.record(["text": "International discussion", "host": "action-value", "gen": 2])])
        let value: Value = .record([
            "text": "International discussion", "x": 100.5, "y": 11, "width": 76, "height": 17,
            "spans": valueSpans,
            "background": "peerEditValueBackground:#ffffffff",
        ])
        let runtime = try runtime([botAction(0, 0, "Discussion", details: ["title": title, "value": value])])
        let row = try XCTUnwrap(element(runtime, "r0"))
        let label = try XCTUnwrap(descendant(row) { $0.kind == .text && $0.style.spans == title })
        let context = try XCTUnwrap(element(runtime, "value:r0"))
        let backdrop = try XCTUnwrap(descendant(row) { $0.style.image == "peerEditValueBackground:#ffffffff" })
        XCTAssertEqual(row.style.accessibilityLabel, "Discussion")
        XCTAssertEqual(row.style.accessibilityValue, .string("International discussion"))
        XCTAssertEqual(context.style.spans, valueSpans)
        XCTAssertFalse(label.style.selectable)
        XCTAssertFalse(context.style.selectable)
        XCTAssertEqual(backdrop.style.pressTint, .rgba(0))
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        XCTAssertEqual(calls, [["button", "0", "row"]])
    }

    private func action(_ index: Int, _ title: String, border: Bool, next: Value = .null, pressColor: String = "highlight") -> Value {
        .record(["id": .string("r\(index)"), "index": .int(index), "kind": "action", "title": .list([.record(["text": .string(title)])]),
                 "titleY": 11, "titleW": 90, "titleH": 17, "height": 41, "border": .bool(border), "next": next, "pressColor": .string(pressColor)])
    }

    private func botAction(_ id: Int, _ index: Int, _ title: String, color: String = "#2481ccff", leadingIcon: String? = nil,
                           details: [String: Value] = [:]) -> Value {
        var fields: [String: Value] = [
            "id": .string("r\(id)"), "index": .int(index), "kind": "action",
            "title": .list([.record(["text": .string(title), "color": .string(color), "size": 14])]),
            "titleX": leadingIcon == nil ? 14 : 48, "titleY": 11, "titleW": 180, "titleH": 17,
            "height": 41, "border": .bool(false), "topRadius": 26, "bottomRadius": 26, "pressColor": "highlight",
        ]
        if let leadingIcon {
            fields["leadingIcon"] = .record(["image": .string(leadingIcon), "x": 14, "y": 9, "width": 24, "height": 24])
        }
        return .record(fields.merging(details) { _, detail in detail })
    }

    private func botFooter(_ id: Int, _ index: Int, _ text: String) -> Value {
        .record([
            "id": .string("r\(id)"), "index": .int(index), "kind": "footer",
            "spans": .list([.record(["text": .string(text), "color": "#757575ff"])]), "fontSize": .double(11.5),
            "textX": 14, "textY": 9, "textWidth": 320, "textHeight": 15, "height": 26,
        ])
    }

    private func assertBotAction(_ runtime: LoomRuntime, id: String, title: String, color: String = "#2481ccff",
                                 icon: String? = nil, message: String) throws -> Element {
        let row = try XCTUnwrap(element(runtime, id), message)
        let text = try XCTUnwrap(descendant(row) { $0.kind == .text && $0.style.spans != .null }, message)
        let spans = LoomSpans.parse(text.style.spans)
        XCTAssertEqual(spans.string, title, message)
        XCTAssertEqual(spans.runs.first?.color, ColorRef(string: color), message)
        XCTAssertEqual(spans.runs.first?.size, 14, message)
        XCTAssertEqual(text.frame, CGRect(x: icon == nil ? 14 : 48, y: 11, width: 180, height: 17), message)
        XCTAssertEqual(row.style.accessibilityLabel, title, message)
        XCTAssertEqual(row.style.accessibilityRole, "button", message)
        XCTAssertEqual(row.style.pressColor, ColorRef(string: "highlight"), message)
        if let icon {
            let image = try XCTUnwrap(element(runtime, "icon:" + id), message)
            XCTAssertEqual(image.style.image, icon, message)
            XCTAssertEqual(image.frame, CGRect(x: 14, y: 9, width: 24, height: 24), message)
        } else {
            XCTAssertNil(element(runtime, "icon:" + id), message)
        }
        return row
    }

    private func assertBotFooter(_ runtime: LoomRuntime, id: String, text: String, below row: Element, message: String) throws -> Element {
        let footer = try XCTUnwrap(element(runtime, id), message)
        let label = try XCTUnwrap(descendant(footer) { $0.kind == .text }, message)
        let spans = LoomSpans.parse(label.style.spans)
        XCTAssertEqual(spans.string, text, message)
        XCTAssertTrue(spans.links.isEmpty, message)
        XCTAssertEqual(label.frame, CGRect(x: 14, y: 9, width: 320, height: 15), message)
        XCTAssertEqual(docFrame(footer).minY, docFrame(row).maxY, message)
        XCTAssertFalse(label.style.selectable, message)
        XCTAssertNil(footer.style.onTap, message)
        XCTAssertNil(footer.style.background, message)
        XCTAssertNil(descendant(footer) { $0.kind == .rect }, message)
        return footer
    }
}
