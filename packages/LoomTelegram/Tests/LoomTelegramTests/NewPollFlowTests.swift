import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class NewPollFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("PollResultsUI/Sources/PollResultsUI/Loom/poll.new.loom"), encoding: .utf8)
    }

    private func record(_ value: Value?) -> LoomRecord? {
        guard case let .record(fields)? = value else { return nil }
        return fields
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

    private func allTexts(_ runtime: LoomRuntime) -> [String] {
        elements(runtime, { $0.kind == .text }).map(\.style.text)
    }

    private func rowTexts(_ runtime: LoomRuntime, _ id: String) -> [String] {
        guard let el = byId(runtime, id) else { return [] }
        var out: [String] = []
        func visit(_ e: Element) { if e.kind == .text { out.append(e.style.text) }; e.children.forEach(visit) }
        visit(el)
        return out
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let el = try XCTUnwrap(byId(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(el.style.onTap, id), on: el)
        _ = runtime.flush()
    }

    private func menu(_ runtime: LoomRuntime, _ id: String) throws {
        let el = try XCTUnwrap(byId(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(el.style.onMenu, id), on: el)
        _ = runtime.flush()
    }

    private func editField(_ runtime: LoomRuntime, _ id: String, text: String, entities: [Value] = []) throws {
        let el = try XCTUnwrap(byId(runtime, id), id)
        let payload: Value = .record(["text": .string(text), "entities": .list(entities)])
        runtime.perform(action: try XCTUnwrap(el.style.onChange, id), on: el, arguments: [payload])
        _ = runtime.flush()
    }

    private func submitField(_ runtime: LoomRuntime, _ id: String) throws {
        let el = try XCTUnwrap(byId(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(el.style.onTap, id), on: el)
        _ = runtime.flush()
    }

    private final class Calls {
        var actions: [String] = []
        var sentDraft: Value?
        var addedOption: Value?
        var lastMenuItems: [Value] = []
        var lastMenuEvent: String = ""
        var focusedOptionReply: String = ""
        var updateAttachments: ((Value) -> Void)?
        var updatePremium: ((Value) -> Void)?
    }

    private func filterText(_ kind: String, _ raw: String, _ entities: Value) -> Value {
        var text = raw
        if kind == "singleLine" {
            text = text.replacingOccurrences(of: "\n", with: "").replacingOccurrences(of: "\r", with: "")
        } else if kind == "question" {
            while text.contains("\n\n\n") {
                text = text.replacingOccurrences(of: "\n\n\n", with: "\n\n")
            }
            while text.hasPrefix("\n") {
                text.removeFirst()
            }
        }
        return .record(["text": .string(text), "entities": entities])
    }

    private func stubs(_ calls: Calls, isQuiz: Bool?, isChannel: Bool, isPremium: Bool, attachments: Value = .record([:])) -> LoomLibraries {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("newPoll.preset") { _, _, update in
            update(.record(["isChannel": .bool(isChannel), "isQuiz": isQuiz.map(Value.bool) ?? .null]))
            return {}
        }
        libraries.implementSource("account.isPremium") { _, _, update in
            calls.updatePremium = update
            update(.bool(isPremium))
            return {}
        }
        libraries.implementSource("newPoll.attachments") { _, _, update in
            calls.updateAttachments = update
            update(attachments)
            return {}
        }
        libraries.implement("newPoll.filterText") { args in
            self.filterText(args[0].text, args[1].text, args.count > 2 ? args[2] : .list([]))
        }
        libraries.implement("newPoll.formatDeadline") { args in
            guard args.count == 2, let seconds = args[0].asDouble, let pattern = args[1].asString else { return .null }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = pattern
            return .string(formatter.string(from: Date(timeIntervalSince1970: seconds)))
        }
        libraries.implementAction("newPoll.pickMedia") { args, _ in
            calls.actions.append("pickMedia:\(args[0].text):\(args[1].text):\(args[2].text)")
        }
        libraries.implementAction("newPoll.removeMedia") { args, _ in
            calls.actions.append("removeMedia:\(args[0].text)")
        }
        libraries.implementAction("newPoll.pickEmoji") { args, _ in
            calls.actions.append("pickEmoji:\(args[0].text):\(args[1].text):\(args[2].text)")
        }
        libraries.implementAction("newPoll.pickCountries") { args, _ in
            let ids = (args[1].asList ?? []).map(\.text).joined(separator: ",")
            calls.actions.append("pickCountries:\(args[0].text):\(ids)")
        }
        libraries.implementAction("newPoll.quizTooltip") { args, _ in
            let anchors = (args[0].asList ?? []).map(\.text).joined(separator: ",")
            calls.actions.append("quizTooltip:\(anchors):\(args[1].text)")
        }
        libraries.implement("newPoll.focusedOption") { args in
            let ids = (args.first?.asList ?? []).map(\.text)
            calls.actions.append("focusedOption:\(ids.joined(separator: ","))")
            let match = ids.contains(calls.focusedOptionReply) ? calls.focusedOptionReply : ""
            return .string(match)
        }
        libraries.implementAction("newPoll.send") { args, _ in
            calls.sentDraft = args[1]
            calls.actions.append("send:\(args[0].text)")
        }
        libraries.implementAction("newPoll.addOption") { args, _ in
            calls.addedOption = args[0]
            calls.actions.append("addOption:\(self.record(args[0])?["text"]?.asString ?? "")")
        }
        libraries.implementAction("newPoll.cancelRewrite") { _, _ in
            calls.actions.append("cancelRewrite")
        }
        libraries.implementAction("ui.menu") { args, _ in
            calls.lastMenuEvent = args[0].text
            calls.lastMenuItems = args[1].asList ?? []
            let ids = calls.lastMenuItems.map { item -> String in
                if self.record(item)?["separator"]?.isTruthy == true { return "---" }
                return self.record(item)?["id"]?.text ?? ""
            }
            calls.actions.append("menu:\(args[0].text):\(ids.joined(separator: ","))")
        }
        libraries.implementAction("ui.pickDate") { args, _ in
            calls.actions.append("pickDate:\(args[0].text):\(args[2].text):\(args[3].text):\(args[4].asInt ?? 0)")
        }
        libraries.implementAction("ui.confirm") { args, _ in
            calls.actions.append("confirm:\(args[0].text):\(args[1].text)")
        }
        libraries.implementAction("ui.toast") { args, _ in
            calls.actions.append("toast:\(args[0].text)")
        }
        libraries.implementAction("ui.shake") { args, _ in
            calls.actions.append("shake:\(args[0].text)")
        }
        libraries.implementAction("ui.focus") { args, _ in
            calls.actions.append("focus:\(args[0].text)")
        }
        libraries.implementAction("ui.reveal") { args, _ in
            calls.actions.append("reveal:\(args[0].text)")
        }
        libraries.implementAction("ui.pass") { _, _ in
            calls.actions.append("pass")
        }
        libraries.implementAction("ui.done") { _, _ in
            calls.actions.append("done")
        }
        return libraries
    }

    private func screen(_ calls: Calls, initialState: [String: Value] = [:], isQuiz: Bool? = nil, isChannel: Bool = false, isPremium: Bool = true, attachments: Value = .record([:])) throws -> LoomRuntime {
        let libraries = stubs(calls, isQuiz: isQuiz, isChannel: isChannel, isPremium: isPremium, attachments: attachments)
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["closeButton"], .bool(true))
        XCTAssertEqual(doc.meta["width"], .int(340))
        XCTAssertEqual(doc.meta["analytics"], .string("chat.poll_create"))
        let runtime = LoomRuntime(document: doc, initialState: initialState, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func optionIds(_ runtime: LoomRuntime) -> [String] {
        (runtime.value(of: "options")?.asList ?? []).compactMap { record($0)?["id"]?.asString }
    }

    private func buttonEnabled(_ runtime: LoomRuntime) -> Bool {
        record(runtime.value(of: "button"))?["enabled"]?.isTruthy ?? false
    }

    func testInitialPollLayoutHeaderLimitAndFiltering() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertFalse(buttonEnabled(runtime))
        XCTAssertTrue(allTexts(runtime).contains("NewPoll.QuestionHeader"))
        XCTAssertNotNil(byId(runtime, "question"))
        XCTAssertNotNil(byId(runtime, "description"))
        XCTAssertNotNil(byId(runtime, "opt_1"))
        XCTAssertNotNil(byId(runtime, "opt_2"))
        XCTAssertNotNil(byId(runtime, "showWhoVoted"))
        XCTAssertNotNil(byId(runtime, "multipleChoice"))
        XCTAssertNotNil(byId(runtime, "quiz"))
        XCTAssertNil(byId(runtime, "restrictToSubscribers"))
        XCTAssertNil(byId(runtime, "explanation"))

        try editField(runtime, "question", text: "\n\nHello\n\n\nWorld")
        XCTAssertEqual(runtime.value(of: "question"), .string("Hello\n\nWorld"))
        XCTAssertFalse(buttonEnabled(runtime))

        try editField(runtime, "opt_1", text: "First\nLine")
        XCTAssertEqual(record(runtime.value(of: "options")?.asList?.first)?["text"], .string("FirstLine"))
        XCTAssertTrue(buttonEnabled(runtime))

        let longQuestion = String(repeating: "a", count: 171)
        try editField(runtime, "question", text: longQuestion)
        XCTAssertTrue(allTexts(runtime).contains("NewPoll.QuestionHeaderLimit"))
        XCTAssertFalse(allTexts(runtime).contains("NewPoll.QuestionHeader"))
    }

    func testOptionsAddLimitFooterReorderAndDeleteKey() throws {
        let calls = Calls()
        let runtime = try screen(calls, initialState: ["optionsLimit": .int(4)])
        XCTAssertEqual(optionIds(runtime), ["opt_1", "opt_2"])
        XCTAssertTrue(allTexts(runtime).contains("NewPoll.OptionsDescription_other"))

        try tap(runtime, "addOption")
        XCTAssertEqual(optionIds(runtime), ["opt_1", "opt_2", "opt_3"])
        XCTAssertEqual(calls.actions, ["reveal:opt_3", "focus:opt_3"])

        calls.actions.removeAll()
        try tap(runtime, "addOption")
        XCTAssertEqual(optionIds(runtime), ["opt_1", "opt_2", "opt_3", "opt_4"])
        XCTAssertNil(byId(runtime, "addOption"))
        XCTAssertTrue(allTexts(runtime).contains("NewPoll.OptionsDescriptionLimitReached"))

        let loops = elements(runtime, { $0.style.onMove != nil })
        XCTAssertEqual(loops.count, 1)
        let loop = try XCTUnwrap(loops.first)
        runtime.performMove(loop, from: 0, to: 2)
        _ = runtime.flush()
        XCTAssertEqual(optionIds(runtime), ["opt_2", "opt_3", "opt_1", "opt_4"])

        runtime.performMove(loop, from: 3, to: 1)
        _ = runtime.flush()
        XCTAssertEqual(optionIds(runtime), ["opt_2", "opt_4", "opt_3", "opt_1"])

        calls.actions.removeAll()
        calls.focusedOptionReply = "opt_3"
        runtime.handle("key", [.string("delete")])
        _ = runtime.flush()
        XCTAssertEqual(optionIds(runtime), ["opt_2", "opt_4", "opt_1"])
        XCTAssertEqual(calls.actions, ["focusedOption:opt_2,opt_4,opt_3,opt_1", "removeMedia:opt_3", "focus:opt_4"])
        XCTAssertNotNil(byId(runtime, "addOption"))

        calls.actions.removeAll()
        calls.focusedOptionReply = "opt_2"
        runtime.handle("key", [.string("delete")])
        _ = runtime.flush()
        XCTAssertEqual(optionIds(runtime), ["opt_4", "opt_1"])
        XCTAssertEqual(calls.actions, ["focusedOption:opt_2,opt_4,opt_1", "removeMedia:opt_2", "focus:opt_4"])

        calls.actions.removeAll()
        calls.focusedOptionReply = "question"
        runtime.handle("key", [.string("delete")])
        _ = runtime.flush()
        XCTAssertEqual(optionIds(runtime), ["opt_4", "opt_1"])
        XCTAssertEqual(calls.actions, ["focusedOption:opt_4,opt_1", "pass"])

        calls.actions.removeAll()
        calls.focusedOptionReply = "opt_4"
        runtime.handle("key", [.string("delete")])
        _ = runtime.flush()
        XCTAssertEqual(optionIds(runtime), ["opt_1"])
        XCTAssertTrue(allTexts(runtime).contains("NewPoll.OptionsDescriptionMinimum_other"))

        calls.actions.removeAll()
        runtime.handle("key", [.string("delete")])
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["pass"])
        XCTAssertEqual(optionIds(runtime), ["opt_1"])

        try tap(runtime, "addOption")
        try editField(runtime, "opt_1", text: "One")
        try editField(runtime, "opt_5", text: "Two")
        calls.actions.removeAll()
        runtime.handle("key", [.string("delete")])
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["pass"])

        calls.actions.removeAll()
        runtime.handle("key", [.string("escape")])
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["pass"])
    }

    func testAnonymousAndAllowAddingOptionsCrossToggleInvariant() throws {
        let runtime = try screen(Calls())
        XCTAssertEqual(runtime.value(of: "isAnonymous"), .bool(true))
        XCTAssertEqual(runtime.value(of: "allowAddingOptions"), .bool(false))

        try tap(runtime, "allowAddingOptions")
        XCTAssertEqual(runtime.value(of: "isAnonymous"), .bool(false))
        XCTAssertEqual(runtime.value(of: "allowAddingOptions"), .bool(true))

        try tap(runtime, "showWhoVoted")
        XCTAssertEqual(runtime.value(of: "isAnonymous"), .bool(true))
        XCTAssertEqual(runtime.value(of: "allowAddingOptions"), .bool(false))

        try tap(runtime, "showWhoVoted")
        XCTAssertEqual(runtime.value(of: "isAnonymous"), .bool(false))
        XCTAssertEqual(runtime.value(of: "allowAddingOptions"), .bool(false))

        try tap(runtime, "allowAddingOptions")
        try tap(runtime, "allowAddingOptions")
        XCTAssertEqual(runtime.value(of: "isAnonymous"), .bool(false))
        XCTAssertEqual(runtime.value(of: "allowAddingOptions"), .bool(false))

        try tap(runtime, "allowAddingOptions")
        try tap(runtime, "multipleChoice")
        XCTAssertEqual(runtime.value(of: "mode"), .string("multiple"))
        XCTAssertEqual(runtime.value(of: "allowAddingOptions"), .bool(true))
        try tap(runtime, "quiz")
        XCTAssertEqual(runtime.value(of: "mode"), .string("quiz"))
        XCTAssertEqual(runtime.value(of: "allowAddingOptions"), .bool(true))
    }

    func testQuizModeSelectionTooltipExplanationAndForcedQuiz() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        try editField(runtime, "question", text: "Capital of France?")
        try editField(runtime, "opt_1", text: "Paris")

        try tap(runtime, "quiz")
        XCTAssertEqual(runtime.value(of: "mode"), .string("quiz"))
        XCTAssertEqual(calls.actions, ["quizTooltip:opt_1,opt_2:NewPoll.QuizTooltip"])
        XCTAssertNotNil(byId(runtime, "explanation"))
        XCTAssertNotNil(byId(runtime, "inputRow.opt_1"))
        XCTAssertNotNil(byId(runtime, "quiz.opt_1"))

        calls.actions.removeAll()
        runtime.handle("primary", [])
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["quizTooltip:opt_1,opt_2:NewPoll.QuizTooltip"])
        XCTAssertNil(calls.sentDraft)

        try tap(runtime, "quiz.opt_2")
        XCTAssertFalse(buttonEnabled(runtime))

        try tap(runtime, "quiz.opt_1")
        XCTAssertTrue(buttonEnabled(runtime))

        try editField(runtime, "explanation", text: "Located in\nFrance")
        XCTAssertEqual(runtime.value(of: "explanation"), .string("Located inFrance"))

        calls.actions.removeAll()
        runtime.handle("primary", [])
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["send:sent"])
        let draft = try XCTUnwrap(record(calls.sentDraft))
        XCTAssertEqual(draft["mode"], .string("quiz"))
        XCTAssertEqual(draft["question"], .string("Capital of France?"))
        XCTAssertEqual(draft["explanation"], .string("Located inFrance"))
        XCTAssertEqual(record(draft["options"]?.asList?.first)?["selected"], .bool(true))

        calls.actions.removeAll()
        runtime.handle("sent", [])
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["done"])

        let forcedQuiz = try screen(Calls(), isQuiz: true)
        XCTAssertEqual(forcedQuiz.value(of: "titleKey"), .string("NewPoll.Title.Quiz"))
        XCTAssertNil(byId(forcedQuiz, "multipleChoice"))
        XCTAssertNil(byId(forcedQuiz, "quiz"))
        XCTAssertNotNil(byId(forcedQuiz, "explanation"))
    }

    func testDurationDeadlineMenuCustomPickerAndHideResults() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        runtime.environment = DefaultEnvironment(strings: ["NewPoll.DateFormat": "yyyy/MM/dd 'at' HH:mm"])
        XCTAssertNil(byId(runtime, "deadline"))
        XCTAssertNil(byId(runtime, "hideResults"))

        try tap(runtime, "limitDuration")
        XCTAssertEqual(runtime.value(of: "limitDuration"), .bool(true))
        XCTAssertEqual(runtime.value(of: "deadlineTimeout"), .int(86400))
        XCTAssertNotNil(byId(runtime, "deadline"))
        XCTAssertNotNil(byId(runtime, "hideResults"))
        XCTAssertEqual(rowTexts(runtime, "deadline"), ["NewPoll.Duration", "NewPoll.Duration.24Hours"])
        XCTAssertTrue(allTexts(runtime).contains("NewPoll.HideResultsDesc"))

        try tap(runtime, "deadline")
        XCTAssertEqual(calls.actions, ["menu:deadlinePicked:3600,10800,28800,86400,259200,custom"])

        calls.actions.removeAll()
        try menu(runtime, "deadline")
        XCTAssertEqual(calls.actions, ["menu:deadlinePicked:3600,10800,28800,86400,259200,custom"])

        runtime.handle("deadlinePicked", [.int(10800)])
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "deadlineTimeout"), .int(10800))
        XCTAssertEqual(runtime.value(of: "deadlineDate"), .null)
        XCTAssertEqual(rowTexts(runtime, "deadline"), ["NewPoll.Duration", "NewPoll.Duration.3Hours"])

        calls.actions.removeAll()
        runtime.handle("deadlinePicked", [.string("custom")])
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["pickDate:customDeadlinePicked:NewPoll.Deadline:NewPoll.SetDeadline:86400"])

        runtime.handle("customDeadlinePicked", [.double(1_900_000_000)])
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "deadlineDate"), .double(1_900_000_000))
        XCTAssertEqual(runtime.value(of: "deadlineTimeout"), .null)
        XCTAssertEqual(rowTexts(runtime, "deadline"), ["NewPoll.PollEnds", "2030/03/17 at 17:46"])

        try tap(runtime, "hideResults")
        XCTAssertEqual(runtime.value(of: "hideResults"), .bool(true))
    }

    func testChannelModeRestrictToSubscribersAndCountries() throws {
        let calls = Calls()
        let runtime = try screen(calls, isChannel: true)
        XCTAssertNil(byId(runtime, "showWhoVoted"))
        XCTAssertNotNil(byId(runtime, "restrictToSubscribers"))
        XCTAssertNotNil(byId(runtime, "limitByCountry"))
        XCTAssertNil(byId(runtime, "allowedCountries"))

        try tap(runtime, "restrictToSubscribers")
        XCTAssertEqual(runtime.value(of: "restrictToSubscribers"), .bool(true))

        try tap(runtime, "limitByCountry")
        XCTAssertNotNil(byId(runtime, "allowedCountries"))
        XCTAssertEqual(rowTexts(runtime, "allowedCountries"), ["NewPoll.AllowedCountries", "NewPoll.CountriesNone"])

        try tap(runtime, "allowedCountries")
        XCTAssertEqual(calls.actions, ["pickCountries:countriesPicked:"])

        runtime.handle("countriesPicked", [.list([.record(["id": .string("FR"), "name": .string("France")])])])
        _ = runtime.flush()
        XCTAssertEqual(rowTexts(runtime, "allowedCountries"), ["NewPoll.AllowedCountries", "France"])

        calls.actions.removeAll()
        try tap(runtime, "allowedCountries")
        XCTAssertEqual(calls.actions, ["pickCountries:countriesPicked:FR"])

        runtime.handle("countriesPicked", [.list([
            .record(["id": .string("FR"), "name": .string("France")]),
            .record(["id": .string("DE"), "name": .string("Germany")]),
        ])])
        _ = runtime.flush()
        XCTAssertEqual(rowTexts(runtime, "allowedCountries"), ["NewPoll.AllowedCountries", "NewPoll.CountriesCount_other"])

        try tap(runtime, "limitByCountry")
        XCTAssertNil(byId(runtime, "allowedCountries"))
        XCTAssertEqual(runtime.value(of: "countries"), .list([]))
    }

    func testAttachmentsMenuUploadingGuardAndEmojiInsertion() throws {
        let calls = Calls()
        let runtime = try screen(calls, isPremium: false)
        XCTAssertNil(byId(runtime, "emoji.question"))

        calls.updatePremium?(.bool(true))
        _ = runtime.flush()
        XCTAssertNotNil(byId(runtime, "emoji.question"))
        XCTAssertNotNil(byId(runtime, "emoji.description"))
        XCTAssertNotNil(byId(runtime, "emoji.opt_1"))

        try tap(runtime, "emoji.question")
        XCTAssertEqual(calls.actions, ["pickEmoji:emojiPicked:question:emoji.question"])

        calls.actions.removeAll()
        runtime.handle("emojiPicked", [.string("question"), .string("Hi "), .null])
        runtime.handle("emojiPicked", [.string("question"), .string("😀"), .string("555")])
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "question"), .string("Hi 😀"))
        let qEntities = try XCTUnwrap(runtime.value(of: "questionEntities")?.asList)
        XCTAssertEqual(qEntities.count, 1)
        let qEntity = try XCTUnwrap(record(qEntities[0]))
        XCTAssertEqual(qEntity["type"], .string("customEmoji"))
        XCTAssertEqual(qEntity["offset"], .int(3))
        XCTAssertEqual(qEntity["length"], .int(2))
        XCTAssertEqual(qEntity["fileId"], .string("555"))
        XCTAssertEqual(calls.actions, ["focus:question", "focus:question"])

        calls.actions.removeAll()
        try tap(runtime, "attach.description")
        XCTAssertEqual(calls.actions, ["menu:attachPicked:photoVideo,file,location"])

        calls.actions.removeAll()
        runtime.handle("attachPicked", [.string("file")])
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["pickMedia:description:file:"])

        calls.actions.removeAll()
        try tap(runtime, "attach.opt_1")
        XCTAssertEqual(calls.actions, ["menu:attachPicked:photoVideo,sticker,location"])

        calls.actions.removeAll()
        runtime.handle("attachPicked", [.string("sticker")])
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["pickMedia:opt_1:sticker:attach.opt_1"])

        calls.updateAttachments?(.record([
            "opt_1": .record(["type": .string("other"), "image": .string("media:opt_1_1"), "uploading": .bool(true), "progress": .double(0.4)]),
        ]))
        _ = runtime.flush()

        calls.actions.removeAll()
        try tap(runtime, "attach.opt_1")
        XCTAssertEqual(calls.actions, ["menu:attachPicked:photoVideo,sticker,location,---,delete"])
        XCTAssertEqual(record(calls.lastMenuItems.last)?["destructive"], .bool(true))

        try editField(runtime, "opt_1", text: "Answer")
        calls.actions.removeAll()
        runtime.handle("primary", [])
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["toast:NewPoll.MediaUploading"])
        XCTAssertNil(calls.sentDraft)

        calls.actions.removeAll()
        runtime.handle("attachPicked", [.string("delete")])
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["removeMedia:opt_1"])

        calls.updateAttachments?(.record([:]))
        _ = runtime.flush()
        calls.actions.removeAll()
        try tap(runtime, "attach.opt_1")
        XCTAssertEqual(calls.actions, ["menu:attachPicked:photoVideo,sticker,location"])
    }

    func testSubmitValidationAndDiscardCloseConfirmation() throws {
        let calls = Calls()
        let runtime = try screen(calls)

        runtime.handle("close", [])
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["cancelRewrite", "done"])

        calls.actions.removeAll()
        try submitField(runtime, "question")
        XCTAssertEqual(calls.actions, ["shake:question", "shake:opt_1", "shake:opt_2", "focus:question"])

        try editField(runtime, "question", text: "Favorite color?")
        calls.actions.removeAll()
        runtime.handle("returnPressed", [])
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["shake:opt_1", "shake:opt_2", "focus:opt_1"])

        calls.actions.removeAll()
        runtime.handle("close", [])
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["cancelRewrite", "confirm:discardConfirmed:NewPoll.DisacardConfirmHeader"])

        calls.actions.removeAll()
        runtime.handle("discardConfirmed", [])
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["done"])

        try editField(runtime, "opt_1", text: "Blue")
        calls.actions.removeAll()
        runtime.handle("returnPressed", [])
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["send:sent"])
    }

    func testAddOptionMode() throws {
        let calls = Calls()
        let runtime = try screen(calls, initialState: [
            "existingOptions": .list([.string("Alpha"), .string("Beta")]),
        ])
        XCTAssertEqual(runtime.value(of: "titleKey"), .string("NewPoll.AddOptionTitle"))
        XCTAssertEqual(optionIds(runtime), ["opt_1"])
        XCTAssertEqual(runtime.value(of: "nextOptionId"), .int(2))
        XCTAssertNil(byId(runtime, "question"))
        XCTAssertNil(byId(runtime, "showWhoVoted"))
        XCTAssertNil(byId(runtime, "addOption"))
        XCTAssertEqual(rowTexts(runtime, "existing.0"), ["Alpha"])
        XCTAssertEqual(rowTexts(runtime, "existing.1"), ["Beta"])
        XCTAssertFalse(buttonEnabled(runtime))

        runtime.handle("key", [.string("delete")])
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["pass"])

        calls.actions.removeAll()
        runtime.handle("returnPressed", [])
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["shake:opt_1", "focus:opt_1"])

        try editField(runtime, "opt_1", text: "Gamma")
        XCTAssertTrue(buttonEnabled(runtime))
        runtime.suspendSources()
        runtime.activateSources()
        _ = runtime.flush()
        XCTAssertTrue(buttonEnabled(runtime))

        calls.actions.removeAll()
        runtime.handle("returnPressed", [])
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["addOption:Gamma", "done"])
        XCTAssertEqual(record(calls.addedOption)?["text"], .string("Gamma"))
    }
}
