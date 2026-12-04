import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class PeerInfoEditFlowTests: XCTestCase {
    private let colouredContactBehaviours = [
        "Coloured contact edit uses white text, the appearance label for placeholders, footer and emoji, and the appearance separator.",
        "The 255-character counter uses the appearance label and turns white above 255. The rich notes counter keeps its legacy presentation gray and red.",
        "The transparent page leaves the gradient visible at each field row, with the same field, separator, gap and footer geometry as plain edit.",
        "Plain edit keeps presentation text and separator, secondary placeholder and notes footer, listGray info footer, and the existing note emoji tint.",
    ]
    private let legacyBehaviours = [
        "Contact First Name and Last Name or editable bot First Name and Description share one card and one inset separator.",
        "The 255-character counter appears at 170, hides at 255 and goes red over 255. The native field shakes at its hard limit.",
        "Edit seeds both names. New drafts only seed on a new edit session.",
        "Typing either field updates the current draft, keeping the other field and the contact note.",
        "Return uses the controller's send preference and Done path. Escape dismisses the draft and returns to Normal.",
        "An empty first name refuses Done and stays in Edit. Q1 shakes the first input instead of legacy row 101.",
        "Changed contact names and notes save under progress. Editable bots save changed name and about without progress.",
        "An unchanged or successfully saved draft clears. A failed save keeps the draft, clears savingData and restores Done for Q3.",
        "The contact note shows Add Notes, enables transformations and the emoji picker, and uses a 128 UTF-16 unit counter limit.",
        "The multiline counter follows the legacy rule in the native field: shown from limit / 3 * 2 = 84 UTF-16 units, hidden at exactly 128, red and negative above 128; the document always asks for it.",
        "Text and entities seed once per edit session. Edits report both to peerEdit.input and same-session pushes retain them.",
        "A profile section gap separates the name and note cards. The gray markdown footer sits below the note and its link remains inert for Q5.",
        "The note contributes to the current contact draft. The controller owns saving and cancellation.",
        "The legacy row offers inline emoji replacement suggestions. RichInputRow has no hook for those suggestions.",
    ]
    private let infoBehaviours = [
        "Basic groups and supergroups show Group Name and Description with the group footer. Broadcasts show Channel Name and Description with the channel footer; changeInfo gates both fields and scam or fake status hides Description.",
        "The plain fields grow with their text. Both use a 255 UTF-16 unit counter, visible from 170, hidden at 255 and red above 255. The native safety limit is 10000 for counter fields.",
        "Edit seeds the group title from editingName or displayTitle, the channel title from the seeded editingName, and the description from the draft. Repeated pushes preserve live input until the next edit session.",
        "Typing reports title and about independently. The group and channel draft writers retain the other field and record changeTitle or changeDescription.",
        "Only two adjacent fields get an inset separator. The footer stays below the visible fields and has no action.",
        "Return hands off to the controller. An empty changed title stays in Edit and the refusal shakes title. Escape cancels the draft.",
        "The existing controller sends changed title and description under progress, sends nil for a cleared description, and clears the draft on completion. Unchanged drafts clear without a write. Save errors stay swallowed for Q4, with no alert or restore.",
    ]
    private let notesFooter = "[only visible to you](note-privacy)"

    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { CGSize(width: min(maxWidth, 20), height: 13) }
        func imageSize(_ element: Element) -> CGSize { .zero }
        func measureControl(_ element: Element, maxWidth: CGFloat) -> CGSize? {
            element.kind == .textField ? CGSize(width: maxWidth, height: 16) : nil
        }
    }

    private final class Events: LoomRuntimeDelegate {
        var names: [String] = []
        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) { names.append(name) }
        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
    }

    private var calls: [[Value]] = []
    private var push: ((Value) -> Void)?

    private func record(session: Int = 0, first: String = "Alice", last: String = "Cooper", bot: Bool = false,
                        note: String? = nil, noteEntities: Value = [], coloured: Bool = false) -> Value {
        var cards: [Value] = [.record(["id": 0, "kind": "names", "fields": [
            .record(["id": "firstName", "placeholder": "First Name", "text": .string(first), "limit": 255, "separator": .bool(true)]),
            .record(["id": "lastName", "placeholder": bot ? "Description" : "Last Name", "text": .string(last), "limit": 255, "separator": .bool(false)]),
        ]])]
        if let note {
            cards.append(.record(["id": 1, "kind": "notes", "gapHeight": 16, "footer": .string(notesFooter), "fields": [
                .record(["id": "note", "placeholder": "Add Notes", "text": .string(note), "entities": noteEntities, "limit": 128]),
            ]]))
        }
        return .record([
            "session": .int(session),
            "cards": .list(cards),
            "shakeId": "firstName",
            "fill": coloured ? "clear" : "#ffffffff", "fieldBackground": coloured ? "#00000000" : "card",
            "separator": coloured ? "#ffffff26" : "#e0e0e0ff",
            "text": coloured ? "#ffffffff" : "text",
            "placeholder": coloured ? "#abcdefff" : "secondary",
            "footerColor": coloured ? "#abcdefff" : "secondary",
            "emojiTint": coloured ? "#abcdefff" : "#8e8e93ff",
            "counterOverflow": coloured ? "#ffffffff" : "red",
            "cornerRadius": 26,
        ])
    }

    private func infoRecord(session: Int = 0, title: String? = "Lab Title", about: String? = "Lab description",
                            channel: Bool = false) -> Value {
        var fields: [Value] = []
        if let title {
            fields.append(.record(["id": "title", "placeholder": channel ? "Channel Name" : "Group Name",
                                   "text": .string(title), "limit": 255, "separator": .bool(about != nil)]))
        }
        if let about {
            fields.append(.record(["id": "about", "placeholder": "Description", "text": .string(about), "limit": 255, "separator": .bool(false)]))
        }
        let footer = "You can provide an optional description for your \(channel ? "channel" : "group")."
        return .record([
            "session": .int(session),
            "cards": [.record(["id": 1, "kind": "info", "footer": .string(footer), "fields": .list(fields)])],
            "shakeId": "title", "separator": "#e0e0e0ff", "text": "text",
            "placeholder": "secondary", "footerColor": "listGray", "counterOverflow": "red",
        ])
    }

    private func runtime(_ initial: Value) throws -> LoomRuntime {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("peerEdit.input") { [weak self] args, _ in self?.calls.append(["input"] + args) }
        libraries.implementAction("ui.shake") { [weak self] args, _ in self?.calls.append(["shake"] + args) }
        return try PeerInfoEditPageHarness.runtime(initial, width: 380, libraries: libraries) { [weak self] push in self?.push = push }
    }

    private func element(_ id: String, in runtime: LoomRuntime) throws -> Element {
        try XCTUnwrap(findElement(id, in: runtime), id)
    }

    private func findElement(_ id: String, in runtime: LoomRuntime) -> Element? {
        var found: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { found = $0 } }
        return found
    }

    func testStandaloneEditFieldsSeedAndPublishWithoutExtraRows() throws {
        for (id, kind) in [("firstName", "names"), ("lastName", "names"), ("title", "info"), ("about", "info")] {
            let field: Value = .record(["id": .string(id), "text": "Original", "limit": 255, "placeholder": "Edit"])
            let card: Value = .record(["id": 0, "kind": .string(kind), "fields": .list([field])])
            let runtime = try runtime(.record(["session": 1, "cards": .list([card])]))
            XCTAssertEqual(try element(id, in: runtime).style.text, "Original", id)
            XCTAssertNil(findElement("infoFooter", in: runtime), id)
            for other in ["firstName", "lastName", "title", "about"] where other != id {
                XCTAssertNil(findElement(other, in: runtime), id)
            }
            runtime.writeBinding(try element(id, in: runtime), .string("Changed"))
            _ = runtime.flush()
            XCTAssertEqual(calls.last, ["input", .string(id), "Changed", []], id)
        }
    }

    private func frame(of element: Element, in card: Element) -> CGRect {
        var frame = element.frame
        var parent = element.layoutParent
        while let ancestor = parent, ancestor !== card {
            frame = frame.offsetBy(dx: ancestor.frame.minX, dy: ancestor.frame.minY)
            parent = ancestor.layoutParent
        }
        XCTAssertTrue(parent === card)
        return frame
    }

    func testColouredContactAppliesColoursWithoutChangingCardGeometry() throws {
        let plain = try runtime(record(note: ""))
        let coloured = try runtime(record(note: "", coloured: true))
        for (runtime, usesColour) in [(plain, false), (coloured, true)] {
            let text = ColorRef(usesColour ? "#ffffffff" : "text")
            let label = ColorRef(usesColour ? "#abcdefff" : "secondary")
            for id in ["firstName", "lastName", "note"] {
                let field = try element(id, in: runtime)
                XCTAssertEqual(field.effectiveForeground, text, colouredContactBehaviours[0])
                XCTAssertEqual(field.style.tint, label, colouredContactBehaviours[0])
            }
            let separator = try element("namesSeparator", in: runtime)
            XCTAssertEqual(separator.effectiveForeground, ColorRef(usesColour ? "#ffffff26" : "#e0e0e0ff"), colouredContactBehaviours[0])
            XCTAssertEqual(try element("notesFooter", in: runtime).effectiveForeground, label, colouredContactBehaviours[0])
            let note = try element("note", in: runtime)
            guard case let .record(options) = note.style.rich else { return XCTFail(colouredContactBehaviours[0]) }
            XCTAssertEqual(options["emojiTint"], usesColour ? "#abcdefff" : "#8e8e93ff", colouredContactBehaviours[0])
            XCTAssertEqual(options["counter"], .bool(true), colouredContactBehaviours[1])
            XCTAssertEqual(try element("firstName", in: runtime).style.background, usesColour ? ColorRef("#00000000") : ColorRef("card"), colouredContactBehaviours[2])
            XCTAssertEqual(try element("note", in: runtime).style.background, usesColour ? ColorRef("#00000000") : ColorRef("card"), colouredContactBehaviours[2])
            XCTAssertEqual(runtime.document.meta["background"], "clear", colouredContactBehaviours[2])
            LayoutEngine(measurer: Measurer()).layout(runtime.root, in: CGSize(width: 380, height: 400))
        }
        for id in ["row:firstName", "row:lastName", "row:note", "namesSeparator", "notesGap", "notesFooter"] {
            XCTAssertEqual(try element(id, in: coloured).frame, try element(id, in: plain).frame, colouredContactBehaviours[2])
        }
    }

    func testContactAndBotCardGeometryAndFieldLimits() throws {
        for bot in [false, true] {
            let runtime = try runtime(record(first: bot ? "Lab Bot" : "Alice", last: "", bot: bot))
            LayoutEngine(measurer: Measurer()).layout(runtime.root, in: CGSize(width: 380, height: 400))
            let card = try element("names", in: runtime)
            let first = try element("firstName", in: runtime)
            let last = try element("lastName", in: runtime)
            let separator = try element("namesSeparator", in: runtime)
            XCTAssertEqual(first.style.placeholder, "First Name", legacyBehaviours[0])
            XCTAssertEqual(last.style.placeholder, bot ? "Description" : "Last Name", legacyBehaviours[0])
            XCTAssertEqual(first.style.limit, 0, legacyBehaviours[1])
            XCTAssertEqual(last.style.limit, 0, legacyBehaviours[1])
            let data = try XCTUnwrap(PeerInfoEditPageHarness.edit(runtime))
            if case let .record(record) = data, let cards = record["cards"]?.asList, case let .record(names) = cards.first,
               let fields = names["fields"]?.asList {
                XCTAssertEqual(fields.compactMap { field -> Int? in
                    guard case let .record(values) = field else { return nil }
                    return values["limit"]?.asInt
                }, [255, 255], legacyBehaviours[1])
            } else {
                XCTFail(legacyBehaviours[1])
            }
            XCTAssertEqual(try element("row:firstName", in: runtime).frame.height, 40)
            XCTAssertEqual(try element("row:lastName", in: runtime).frame.height, 40)
            XCTAssertEqual(card.frame.height, 80)
            XCTAssertEqual(try element("body", in: runtime).frame.height, 80)
            XCTAssertEqual(frame(of: first, in: card).minX, 14)
            XCTAssertEqual(frame(of: first, in: card).minY, 12)
            XCTAssertEqual(first.frame.width, 332)
            XCTAssertEqual(frame(of: last, in: card).minY, 52)
            XCTAssertEqual(frame(of: separator, in: card).minX, 14)
            XCTAssertEqual(frame(of: separator, in: card).maxY, 40)
            XCTAssertEqual(separator.frame.width, 352)
            XCTAssertEqual(separator.frame.height, 1)
        }
    }

    func testInputBindingAndSessionSeeding() throws {
        let runtime = try runtime(record())
        let first = try element("firstName", in: runtime)
        let last = try element("lastName", in: runtime)
        XCTAssertEqual(first.style.text, "Alice", legacyBehaviours[2])
        XCTAssertEqual(last.style.text, "Cooper", legacyBehaviours[2])
        runtime.writeBinding(first, "Alicia")
        runtime.writeBinding(last, "Cooper-Smith")
        _ = runtime.flush()
        XCTAssertEqual(calls, [["input", "firstName", "Alicia", []], ["input", "lastName", "Cooper-Smith", []]], legacyBehaviours[3])

        push?(record(first: "Other", last: "Record"))
        _ = runtime.flush()
        XCTAssertEqual(try element("firstName", in: runtime).style.text, "Alicia")
        XCTAssertEqual(try element("lastName", in: runtime).style.text, "Cooper-Smith")

        push?(record(session: 1, first: "Lab Bot", last: "New description", bot: true))
        _ = runtime.flush()
        XCTAssertEqual(try element("firstName", in: runtime).style.text, "Lab Bot")
        XCTAssertEqual(try element("lastName", in: runtime).style.text, "New description")
        XCTAssertEqual(calls.count, 2)
    }

    func testCounterTracksLiveText() throws {
        for coloured in [false, true] {
            let runtime = try runtime(record(first: String(repeating: "a", count: 169), coloured: coloured))
            func counter(_ value: String) -> Element? {
                var counter: Element?
                runtime.root.forEachDescendant { if $0.kind == .text && $0.style.text == value { counter = $0 } }
                return counter
            }
            XCTAssertNil(counter("86"), legacyBehaviours[1])
            runtime.writeBinding(try element("firstName", in: runtime), .string(String(repeating: "a", count: 170)))
            _ = runtime.flush()
            XCTAssertEqual(counter("85")?.effectiveForeground, ColorRef(coloured ? "#abcdefff" : "secondary"), colouredContactBehaviours[1])
            runtime.writeBinding(try element("firstName", in: runtime), .string(String(repeating: "a", count: 255)))
            _ = runtime.flush()
            XCTAssertNil(counter("0"), legacyBehaviours[1])
            runtime.writeBinding(try element("firstName", in: runtime), .string(String(repeating: "a", count: 256)))
            _ = runtime.flush()
            XCTAssertEqual(counter("-1")?.effectiveForeground, ColorRef(coloured ? "#ffffffff" : "red"), colouredContactBehaviours[1])
        }
    }

    func testNotesCardGapFooterAndRichFieldOptions() throws {
        let runtime = try runtime(record(note: ""))
        LayoutEngine(measurer: Measurer()).layout(runtime.root, in: CGSize(width: 380, height: 400))
        let field = try element("note", in: runtime)
        XCTAssertEqual(field.style.placeholder, "Add Notes", legacyBehaviours[8])
        XCTAssertEqual(field.style.limit, 128, legacyBehaviours[8])
        guard case let .record(options) = field.style.rich else { return XCTFail(legacyBehaviours[8]) }
        XCTAssertEqual(options["emoji"], .bool(true), legacyBehaviours[8])
        XCTAssertEqual(options["transforms"], .bool(true), legacyBehaviours[8])

        let names = try element("names", in: runtime)
        let notes = try element("row:note", in: runtime)
        let gap = try element("notesGap", in: runtime)
        let footer = try element("notesFooter", in: runtime)
        XCTAssertEqual(gap.frame.height, 16, legacyBehaviours[11])
        XCTAssertEqual(gap.frame.minY, names.frame.maxY)
        XCTAssertEqual(notes.frame.minY, gap.frame.maxY)
        XCTAssertEqual(frame(of: field, in: notes).origin, CGPoint(x: 14, y: 12))
        XCTAssertEqual(field.frame.width, 324)
        XCTAssertEqual(footer.frame.minY, notes.frame.maxY)
        XCTAssertEqual(footer.style.text, notesFooter, legacyBehaviours[11])
        XCTAssertEqual(footer.effectiveForeground, .token("secondary"))
        XCTAssertEqual(footer.effectiveFont.size, 11.5)
        XCTAssertEqual(footer.style.padding.leading, 14)
        XCTAssertEqual(footer.style.padding.trailing, 0)
        XCTAssertEqual(footer.style.padding.top, 9)
        XCTAssertEqual(footer.style.padding.bottom, 2)
        let events = Events()
        runtime.delegate = events
        runtime.perform(action: try XCTUnwrap(footer.style.onLink), on: footer, arguments: ["note-privacy"])
        runtime.perform(action: try XCTUnwrap(field.style.onTap), on: field)
        _ = runtime.flush()
        XCTAssertTrue(calls.isEmpty, legacyBehaviours[11])
        XCTAssertTrue(events.names.isEmpty, legacyBehaviours[12])
    }

    func testNotesCounterUsesUTF16AndKeepsOverLimitDraft() throws {
        let runtime = try runtime(record(note: ""))
        for length in [84, 85, 86, 127, 128, 129] {
            let text = "🙂\n" + String(repeating: "a", count: length - 3)
            runtime.writeBinding(try element("note", in: runtime), .string(text))
            _ = runtime.flush()
            let field = try element("note", in: runtime)
            guard case let .record(options) = field.style.rich else { return XCTFail(legacyBehaviours[9]) }
            XCTAssertEqual(options["counter"], .bool(true), "\(length): \(legacyBehaviours[9])")
            XCTAssertEqual(field.style.text, text)
            XCTAssertEqual(calls.last, ["input", "note", .string(text), []])
        }
    }

    func testLateNoteSeedsIndependentlyOfNames() throws {
        let bold: Value = [.record(["type": "bold", "offset": 0, "length": 4])]
        let runtime = try runtime(record())
        runtime.writeBinding(try element("firstName", in: runtime), "Alicia")
        runtime.writeBinding(try element("lastName", in: runtime), "Cooper-Smith")
        _ = runtime.flush()

        push?(record(note: "Note", noteEntities: bold))
        _ = runtime.flush()
        XCTAssertEqual(try element("firstName", in: runtime).style.text, "Alicia")
        XCTAssertEqual(try element("lastName", in: runtime).style.text, "Cooper-Smith")
        XCTAssertEqual(try element("note", in: runtime).style.text, "Note")
        XCTAssertEqual(runtime.value(of: "noteEntities"), bold)

        runtime.writeBinding(try element("note", in: runtime), "Draft")
        _ = runtime.flush()
        push?(record())
        _ = runtime.flush()
        push?(record(note: "Stale", noteEntities: bold))
        _ = runtime.flush()
        XCTAssertEqual(try element("note", in: runtime).style.text, "Draft")
    }

    func testNoteEntitiesAndTextSurviveSameSessionUpdatesAndReseedTogether() throws {
        let bold: Value = [.record(["type": "bold", "offset": 0, "length": 4])]
        let italic: Value = [.record(["type": "italic", "offset": 0, "length": 4])]
        let runtime = try runtime(record(note: "Note", noteEntities: bold))
        func checkField(text: String, entities: Value) throws {
            let field = try element("note", in: runtime)
            XCTAssertEqual(field.style.text, text, legacyBehaviours[10])
            guard case let .record(options) = field.style.rich else { return XCTFail(legacyBehaviours[10]) }
            XCTAssertEqual(options["entities"], entities, legacyBehaviours[10])
        }
        try checkField(text: "Note", entities: bold)
        let seededField = try element("note", in: runtime)
        runtime.writeBinding(seededField, "Note", newValue: .record(["text": "Note", "entities": italic]))
        _ = runtime.flush()
        try checkField(text: "Note", entities: italic)
        let edited = "Note for Alice"
        runtime.writeBinding(try element("note", in: runtime), .string(edited), newValue: .record(["text": .string(edited), "entities": italic]))
        _ = runtime.flush()
        XCTAssertEqual(calls, [["input", "note", "Note", italic], ["input", "note", .string(edited), italic]], legacyBehaviours[10])

        push?(record(note: "Stale", noteEntities: bold))
        _ = runtime.flush()
        try checkField(text: edited, entities: italic)
        XCTAssertTrue(try element("note", in: runtime) === seededField)
        push?(record(session: 1, note: "Fresh", noteEntities: bold))
        _ = runtime.flush()
        try checkField(text: "Fresh", entities: bold)

        push?(record(session: 2, bot: true))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "note"), "")
        XCTAssertEqual(runtime.value(of: "noteEntities"), [])
        XCTAssertEqual(calls.count, 2)
    }

    func testSubmitLeavesSavingWithControllerAndRefusedSaveShakesFirstName() throws {
        let runtime = try runtime(record(first: ""))
        let events = Events()
        runtime.delegate = events
        for id in ["firstName", "lastName"] {
            let field = try element(id, in: runtime)
            runtime.perform(action: try XCTUnwrap(field.style.onTap), on: field)
        }
        _ = runtime.flush()
        XCTAssertTrue(calls.isEmpty, legacyBehaviours[4])
        XCTAssertTrue(events.names.isEmpty, legacyBehaviours[4])
        XCTAssertTrue(runtime.handle("shake", ["firstName"]))
        XCTAssertEqual(calls, [["shake", "firstName"]], legacyBehaviours[5])
    }

    func testInfoCardPlaceholdersFooterAndSeparator() throws {
        for (channel, title, about) in [(false, "Basic group", "About"), (false, "Supergroup", "About"),
                                        (false, "Group", nil), (false, nil, "About"),
                                        (true, "Channel", "About"), (true, "Channel", nil), (true, nil, "About")] {
            let runtime = try runtime(infoRecord(title: title, about: about, channel: channel))
            LayoutEngine(measurer: Measurer()).layout(runtime.root, in: CGSize(width: 380, height: 400))
            XCTAssertEqual(findElement("title", in: runtime)?.style.placeholder,
                           title.map { _ in channel ? "Channel Name" : "Group Name" }, infoBehaviours[0])
            XCTAssertEqual(findElement("about", in: runtime)?.style.placeholder, about.map { _ in "Description" }, infoBehaviours[0])
            for id in ["title", "about"] {
                if let field = findElement(id, in: runtime) {
                    XCTAssertEqual(field.effectiveForeground, .token("text"), colouredContactBehaviours[3])
                    XCTAssertEqual(field.style.tint, .token("secondary"), colouredContactBehaviours[3])
                }
            }
            let card = try element("info", in: runtime)
            let footer = try element("infoFooter", in: runtime)
            XCTAssertEqual(footer.style.text, "You can provide an optional description for your \(channel ? "channel" : "group").", infoBehaviours[0])
            XCTAssertEqual(footer.effectiveForeground, .token("listGray"))
            XCTAssertEqual(footer.effectiveFont.size, 11.5)
            XCTAssertEqual(footer.style.padding.leading, 14)
            XCTAssertEqual(footer.style.padding.top, 5)
            XCTAssertEqual(footer.style.padding.bottom, 0)
            XCTAssertEqual(footer.style.padding.trailing, 0)
            XCTAssertNil(footer.style.onTap, infoBehaviours[4])
            XCTAssertNil(footer.style.onLink, infoBehaviours[4])
            let lastRow = try element(about == nil ? "row:title" : "row:about", in: runtime)
            XCTAssertEqual(frame(of: footer, in: card).minY, frame(of: lastRow, in: card).maxY)
            if title != nil && about != nil {
                let separator = try element("infoSeparator", in: runtime)
                XCTAssertEqual(frame(of: separator, in: card), CGRect(x: 14, y: 39, width: 352, height: 1), infoBehaviours[4])
            } else {
                XCTAssertNil(findElement("infoSeparator", in: runtime), infoBehaviours[4])
            }
        }
    }

    func testInfoInputAndSessionSeeding() throws {
        let runtime = try runtime(infoRecord(title: "Peer display title", about: nil))
        XCTAssertEqual(try element("title", in: runtime).style.text, "Peer display title", infoBehaviours[2])
        runtime.writeBinding(try element("title", in: runtime), "Typed title")
        push?(infoRecord(title: "Stale title", about: "Newly visible about"))
        _ = runtime.flush()
        XCTAssertEqual(try element("title", in: runtime).style.text, "Typed title", infoBehaviours[2])
        XCTAssertEqual(try element("about", in: runtime).style.text, "Newly visible about", infoBehaviours[2])

        runtime.writeBinding(try element("about", in: runtime), "First line\nSecond line\nThird line")
        push?(infoRecord(title: "Stale title", about: "Stale about"))
        _ = runtime.flush()
        XCTAssertEqual(try element("about", in: runtime).style.text, "First line\nSecond line\nThird line", infoBehaviours[2])
        XCTAssertEqual(calls, [["input", "title", "Typed title", []], ["input", "about", "First line\nSecond line\nThird line", []]], infoBehaviours[3])

        push?(infoRecord(session: 1, title: "New draft title", about: "New draft about"))
        _ = runtime.flush()
        XCTAssertEqual(try element("title", in: runtime).style.text, "New draft title", infoBehaviours[2])
        XCTAssertEqual(try element("about", in: runtime).style.text, "New draft about", infoBehaviours[2])
        XCTAssertEqual(calls.count, 2)
    }

    func testBothInfoFieldsUse255UTF16UnitCounters() throws {
        for id in ["title", "about"] {
            let runtime = try runtime(infoRecord())
            let field = try element(id, in: runtime)
            XCTAssertEqual(field.style.limit, 0, infoBehaviours[1])
            for length in [169, 170, 255, 256] {
                runtime.writeBinding(field, .string("🙂" + String(repeating: "a", count: length - 2)))
                _ = runtime.flush()
                let remaining = String(255 - length)
                var counter: Element?
                runtime.root.forEachDescendant { if $0.kind == .text && $0.style.text == remaining { counter = $0 } }
                if length == 169 || length == 255 {
                    XCTAssertNil(counter, infoBehaviours[1])
                } else {
                    XCTAssertEqual(counter?.effectiveForeground, .token(length == 170 ? "secondary" : "red"), infoBehaviours[1])
                }
            }
        }
    }

    func testInfoSubmitLeavesSavingWithControllerAndRefusalShakesTitle() throws {
        let runtime = try runtime(infoRecord(title: ""))
        let events = Events()
        runtime.delegate = events
        for id in ["title", "about"] {
            let field = try element(id, in: runtime)
            runtime.perform(action: try XCTUnwrap(field.style.onTap), on: field)
        }
        _ = runtime.flush()
        XCTAssertTrue(calls.isEmpty, infoBehaviours[5])
        XCTAssertTrue(events.names.isEmpty, infoBehaviours[6])
        XCTAssertTrue(runtime.handle("shake", ["title"]))
        XCTAssertEqual(calls, [["shake", "title"]], infoBehaviours[5])
    }
}
