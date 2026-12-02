import Foundation
import XCTest
@testable import LoomCompiler
import LoomCore
import LoomTelegram

final class AutocompleteAndDocsTests: XCTestCase {

    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
    func testCompletionIndexIsLazySharedAndReleasedWithLastSession() {
        let data = LoomCompletionData(localizationKeys: ["Settings.Title"])
        var first: LoomCompletionSession? = LoomCompletionSession()
        var second: LoomCompletionSession? = LoomCompletionSession()
        XCTAssertNil(LoomCompletionIndex.cachedIndex)

        let source = "Text(l10n(\"Settings.Ti"
        XCTAssertEqual(LoomCompletion.complete(source, cursor: source.utf16.count, data: data).items.first?.label, "Settings.Title")
        weak let index = LoomCompletionIndex.cachedIndex
        XCTAssertNotNil(index)
        XCTAssertTrue(index === LoomCompletionIndex.shared(for: data))

        withExtendedLifetime(first) {}
        first = nil
        XCTAssertNotNil(index)
        withExtendedLifetime(second) {}
        second = nil
        XCTAssertNil(index)
    }

    func testCompletionIndexEvictsOnPressureAndVocabularyChanges() {
        let session = LoomCompletionSession()
        let original = LoomCompletionData(localizationKeys: ["Settings.Title"])
        let changed = LoomCompletionData(localizationKeys: ["Settings.NewTitle"])
        weak let oldIndex = LoomCompletionIndex.shared(for: original)
        XCTAssertNotNil(oldIndex)
        weak let newIndex = LoomCompletionIndex.shared(for: changed)
        XCTAssertNil(oldIndex)
        XCTAssertNotNil(newIndex)

        LoomCompletionIndex.purge()
        XCTAssertNil(newIndex)
        let source = "Text(l10n(\"Settings."
        XCTAssertEqual(LoomCompletion.complete(source, cursor: source.utf16.count, data: changed).items.first?.label, "Settings.NewTitle")
        XCTAssertNotNil(LoomCompletionIndex.cachedIndex)
        withExtendedLifetime(session) {}
    }

    func testCompletionWithoutAnEditorLeavesNoCachedIndex() {
        let source = "Text(l10n(\"A"
        let data = LoomCompletionData(localizationKeys: ["Archive.Title"])
        XCTAssertEqual(LoomCompletion.complete(source, cursor: source.utf16.count, data: data).items.first?.label, "Archive.Title")
        XCTAssertNil(LoomCompletionIndex.cachedIndex)
    }

    func testCapabilityDocsLoadLibrariesOnlyForTheLibraryTopic() {
        let session = LoomCompletionSession()
        defer { withExtendedLifetime(session) {} }
        var loads = 0
        func loadLibraries() -> LoomLibraries {
            loads += 1
            return LoomLibraries()
        }

        XCTAssertNotNil(LoomDocs.text("language", libraries: loadLibraries()))
        XCTAssertNotNil(LoomDocs.text("reference", libraries: loadLibraries()))
        XCTAssertEqual(loads, 0)
        XCTAssertNotNil(LoomDocs.text("libraries", libraries: loadLibraries()))
        XCTAssertEqual(loads, 1)
        XCTAssertNil(LoomCompletionIndex.cachedIndex)
    }

    private static func makeAsyncTestLibrary() -> LoomLibrary {
        LoomLibrary(
            name: "api",
            summary: "Async demo API for testing await completion and trust filtering.",
            functions: [
                LoomFunction(
                    "fetchProfile",
                    ["userId", "includeBio"],
                    parameterTypes: ["Int", "Bool"],
                    optional: 1,
                    kind: .async,
                    access: .user,
                    returnType: "Record",
                    permission: "profile.read",
                    example: "let p = await api.fetchProfile(42)",
                    summary: "Fetch a user profile asynchronously."
                ),
                LoomFunction(
                    "uploadAvatar",
                    ["path"],
                    parameterTypes: ["String"],
                    kind: .async,
                    access: .app,
                    returnType: "Bool",
                    example: "let ok = await api.uploadAvatar(path)",
                    summary: "Upload a new avatar file."
                ),
                LoomFunction(
                    "cachedName",
                    ["userId"],
                    parameterTypes: ["Int"],
                    kind: .pure,
                    access: .public,
                    returnType: "String",
                    summary: "Return the locally cached display name."
                ),
                LoomFunction(
                    "invalidate",
                    ["userId"],
                    parameterTypes: ["Int"],
                    kind: .action,
                    access: .user,
                    returnType: "Void",
                    summary: "Drop the cached entry for a user."
                ),
                LoomFunction(
                    "status",
                    [],
                    parameterTypes: [],
                    kind: .source,
                    access: .public,
                    returnType: "Source<Record>",
                    summary: "Stream current API connectivity status."
                ),
            ]
        )
    }

    private static func makeTelegramSampleLibrary(sourceCount: Int = 6) -> LoomLibrary {
        var fns: [LoomFunction] = [
            LoomFunction(
                "chats.list",
                ["limit", "folder"],
                parameterTypes: ["Int", "Int"],
                optional: 2,
                kind: .source,
                access: .user,
                returnType: "EngineChatList",
                permission: "chats.read",
                example: "state chats = nil from telegram.chats.list(limit: 40)",
                summary: "Live list of chats ordered by most recent message."
            ),
            LoomFunction(
                "chats.chat",
                ["id"],
                parameterTypes: ["String"],
                kind: .source,
                access: .user,
                returnType: "ChatSummary?",
                permission: "chats.read",
                summary: "Live metadata for a single chat by id."
            ),
            LoomFunction(
                "chats.unread",
                ["folder"],
                parameterTypes: ["Int"],
                optional: 1,
                kind: .source,
                access: .user,
                returnType: "Int",
                permission: "chats.read",
                summary: "Total unread count across chats."
            ),
            LoomFunction(
                "messages.list",
                ["chat", "limit"],
                parameterTypes: ["String", "Int"],
                optional: 1,
                kind: .source,
                access: .user,
                returnType: "[MessageSummary]",
                permission: "messages.read",
                summary: "Live message history for a chat."
            ),
            LoomFunction(
                "contacts.list",
                ["query"],
                parameterTypes: ["String"],
                optional: 1,
                kind: .source,
                access: .user,
                returnType: "[ContactSummary]",
                permission: "contacts.read",
                summary: "Live list of contacts."
            ),
            LoomFunction(
                "account.me",
                [],
                parameterTypes: [],
                kind: .source,
                access: .user,
                returnType: "UserSummary",
                permission: "profile.read",
                summary: "Current signed-in user profile."
            ),
        ]
        if sourceCount > fns.count {
            let groups = ["bots", "calls", "channels", "chats", "contacts", "folders", "gifts", "messages", "profile", "search", "stars", "stickers", "stories"]
            for i in fns.count..<sourceCount {
                let g = groups[i % groups.count]
                fns.append(LoomFunction(
                    "\(g).item\(i)",
                    ["id", "limit"],
                    parameterTypes: ["String", "Int"],
                    optional: 1,
                    kind: .source,
                    access: .user,
                    returnType: "Record",
                    permission: "\(g).read",
                    summary: "Read \(g) resource #\(i)."
                ))
            }
        }
        return LoomLibrary(name: "telegram", summary: "Read-only live TelegramEngine data sources.", functions: fns)
    }

    private func makeData(trust: LoomTrust = .app, permissions: Set<String>? = nil, extraLibraries: [LoomLibrary] = []) -> LoomCompletionData {
        var libs = LoomTelegramLibraries.registry().libraries.values.sorted { $0.name < $1.name }
        libs.append(Self.makeTelegramSampleLibrary())
        libs.append(Self.makeAsyncTestLibrary())
        libs.append(contentsOf: extraLibraries)
        return LoomCompletionData(
            prelude: LoomPrelude.telegram,
            colorTokens: ["accent", "background", "text", "secondary"],
            fontStyles: ["title", "body", "caption"],
            images: ["next", "settings.privacy", "icon.star"],
            localizationKeys: ["Common.Cancel", "Common.Done", "Settings.Privacy.Title"],
            libraries: libs,
            trust: trust,
            grantedPermissions: permissions
        )
    }

    private func complete(_ marked: String, data: LoomCompletionData) -> (range: NSRange, items: [LoomCompletionItem]) {
        let marker = marked.range(of: "|")!
        let cursor = marked.utf16.distance(from: marked.startIndex, to: marker.lowerBound)
        let source = marked.replacingOccurrences(of: "|", with: "")
        return LoomCompletion.complete(source, cursor: cursor, data: data)
    }

    func testImportedLibraryAndGroupedTelegramCompletion() {
        let data = makeData(trust: .app)

        let unimported = complete("VStack { Text(format.|) }", data: data)
        XCTAssertTrue(unimported.items.isEmpty)

        let importedFormat = complete("import format\nVStack { Text(format.|) }", data: data)
        let formatLabels = importedFormat.items.map(\.label)
        XCTAssertTrue(formatLabels.contains("percent"))
        XCTAssertTrue(formatLabels.contains("bytes"))
        let percentItem = importedFormat.items.first { $0.label == "percent" }
        XCTAssertEqual(percentItem?.kind, .pure)
        XCTAssertEqual(percentItem?.access, .public)
        XCTAssertFalse(percentItem?.summary.isEmpty ?? true)
        XCTAssertNotNil(percentItem?.doc)

        let tgGroups = complete("import telegram\nstate c = nil from telegram.|", data: data)
        let groupLabels = tgGroups.items.map(\.label)
        XCTAssertTrue(groupLabels.contains("chats"))
        XCTAssertTrue(groupLabels.contains("messages"))
        XCTAssertTrue(groupLabels.contains("contacts"))
        let chatsGroup = tgGroups.items.first { $0.label == "chats" }
        XCTAssertEqual(chatsGroup?.kind, .library)
        XCTAssertEqual(chatsGroup?.retriggerCompletion, true)
        XCTAssertEqual(chatsGroup?.insert, "chats.")

        let tgChats = complete("import telegram\nstate c = telegram.chats.|", data: data)
        let chatLabels = tgChats.items.map(\.label)
        XCTAssertEqual(Set(chatLabels), Set(["list", "chat", "unread"]))
        let listItem = tgChats.items.first { $0.label == "list" }
        XCTAssertEqual(listItem?.kind, .source)
        XCTAssertEqual(listItem?.permission, "chats.read")
        XCTAssertEqual(listItem?.access, .user)
        XCTAssertTrue(listItem?.signature.contains("limit?: Int") ?? false)
        XCTAssertEqual(listItem?.doc?.returnType, "EngineChatList")

        let storeRes = complete("import store\nstate v = store.|", data: data)
        let storeLabels = storeRes.items.map(\.label)
        XCTAssertTrue(storeLabels.contains("watch"))
        XCTAssertTrue(storeLabels.contains("get"))
        XCTAssertFalse(storeLabels.contains("set"))

        let storeViewRes = complete("import store\nVStack { Text(store.|) }", data: data)
        let storeViewLabels = storeViewRes.items.map(\.label)
        XCTAssertTrue(storeViewLabels.contains("get"))
        XCTAssertFalse(storeViewLabels.contains("watch"))
        XCTAssertFalse(storeViewLabels.contains("set"))

        let storeActionRes = complete("import store\nButton(\"Save\") { store.| }", data: data)
        let storeActionLabels = storeActionRes.items.map(\.label)
        XCTAssertTrue(storeActionLabels.contains("set"))
        XCTAssertTrue(storeActionLabels.contains("remove"))
        XCTAssertTrue(storeActionLabels.contains("clear"))
        XCTAssertEqual(storeActionRes.items.first { $0.label == "set" }?.kind, .action)
    }

    func testAwaitContextAndAsyncFiltering() {
        let data = makeData(trust: .app)

        let inActionAll = complete("import api\nButton(\"Go\") { await | }", data: data)
        XCTAssertTrue(inActionAll.items.allSatisfy { $0.kind == .async })
        let allAsyncLabels = inActionAll.items.map(\.label)
        XCTAssertTrue(allAsyncLabels.contains("api.fetchProfile"))
        XCTAssertTrue(allAsyncLabels.contains("api.uploadAvatar"))
        XCTAssertFalse(allAsyncLabels.contains("api.cachedName"))
        XCTAssertFalse(allAsyncLabels.contains("api.invalidate"))

        let inActionMember = complete("import api\nButton(\"Go\") { await api.| }", data: data)
        XCTAssertEqual(Set(inActionMember.items.map(\.label)), Set(["fetchProfile", "uploadAvatar"]))
        XCTAssertTrue(inActionMember.items.allSatisfy { $0.kind == .async })

        let outsideAction = complete("import api\nVStack { Text(await api.|) }", data: data)
        XCTAssertTrue(outsideAction.items.isEmpty)

        let insidePureFunc = complete("import api\nfunc load() {\n    return await api.|\n}\nText(\"ok\")", data: data)
        XCTAssertTrue(insidePureFunc.items.isEmpty)

        let userTrustAwait = complete("import api\nButton(\"Go\") { await api.| }", data: makeData(trust: .user))
        XCTAssertEqual(userTrustAwait.items.map(\.label), ["fetchProfile"])
    }

    func testAwaitInsideTypedAsyncHelperAndOverloadDocumentation() {
        let data = LoomCompletionData(libraries: Array(LoomTelegramLibraries.registry().libraries.values))
        let helper = "import time\nasync func pause(ms: number) -> bool { return await time.| }"
        XCTAssertEqual(complete(helper, data: data).items.map(\.label), ["sleep"])
        let invoke = "async func pause() {}\non save() { await pa| }"
        XCTAssertEqual(complete(invoke, data: data).items.first?.doc?.kind, .async)

        for (prefix, kind, firstParameter) in [("await(timeout: 3) ", LoomDocEntry.Kind.async, "title"), ("", .action, "event")] {
            let source = "import ui\non save() { \(prefix)ui.confirm("
            let signature = LoomCompletion.signatureHelp(source, cursor: source.utf16.count, data: data)
            XCTAssertEqual(signature?.doc?.kind, kind)
            XCTAssertEqual(signature?.parameters.first?.name, firstParameter)
            let name = (source as NSString).range(of: "confirm")
            XCTAssertEqual(LoomCompletion.documentation(source, at: name.location, data: data)?.doc.kind, kind)
        }
    }

    func testTrustAndPermissionFiltering() {
        let untrusted = makeData(trust: .untrusted)
        let untrustedImports = complete("import |", data: untrusted).items.map(\.label)
        XCTAssertTrue(untrustedImports.contains("format"))
        XCTAssertTrue(untrustedImports.contains("store"))
        XCTAssertFalse(untrustedImports.contains("telegram"))
        XCTAssertFalse(untrustedImports.contains("account"))
        XCTAssertFalse(untrustedImports.contains("navigate"))

        let user = makeData(trust: .user)
        let userImports = complete("import |", data: user).items.map(\.label)
        XCTAssertTrue(userImports.contains("format"))
        XCTAssertTrue(userImports.contains("store"))
        XCTAssertTrue(userImports.contains("telegram"))
        XCTAssertTrue(userImports.contains("account"))
        XCTAssertFalse(userImports.contains("mainShell"))

        let userAccountCall = complete("import account\nstate me = nil from account.|", data: user)
        XCTAssertEqual(userAccountCall.items.map(\.label), ["isPremium"])
        let userAccountAction = complete("import account\nButton(\"Out\") { account.| }", data: user)
        XCTAssertTrue(userAccountAction.items.isEmpty)

        let userUiCall = complete("import ui\nButton(\"M\") { ui.| }", data: user)
        XCTAssertTrue(userUiCall.items.map(\.label).contains("menu"))
        XCTAssertFalse(userUiCall.items.map(\.label).contains("push"))

        let app = makeData(trust: .app)
        let appImports = complete("import |", data: app).items.map(\.label)
        XCTAssertTrue(appImports.contains("account"))
        XCTAssertTrue(appImports.contains("mainShell"))
        XCTAssertTrue(appImports.contains("ui"))

        let appUiCall = complete("import ui\nButton(\"M\") { ui.| }", data: app)
        XCTAssertTrue(appUiCall.items.map(\.label).contains("push"))
        XCTAssertEqual(appUiCall.items.first { $0.label == "push" }?.access, .app)

        let scopedPerm = makeData(trust: .user, permissions: ["chats.read"])
        let scopedGroups = complete("import telegram\nstate c = nil from telegram.|", data: scopedPerm).items.map(\.label)
        XCTAssertEqual(scopedGroups, ["chats"])
        let scopedContacts = complete("import telegram\nstate c = nil from telegram.contacts.|", data: scopedPerm).items
        XCTAssertTrue(scopedContacts.isEmpty)
    }

    func testModifiersStdlibPreludeTimersTokensAndStrings() {
        let data = makeData(trust: .app)

        let viewMods = complete("VStack { Text(\"Hi\").pa| }", data: data).items
        XCTAssertEqual(viewMods.first?.label, "padding")
        XCTAssertEqual(viewMods.first?.kind, .modifier)
        XCTAssertFalse(viewMods.first?.summary.isEmpty ?? true)

        let spanMods = complete("VStack { Text([Span(\"Hi\").bo|]) }", data: data).items
        XCTAssertTrue(spanMods.map(\.label).contains("bold"))
        XCTAssertFalse(spanMods.map(\.label).contains("padding"))

        let scene3dMods = complete("Scene3D { Box().mat| }", data: data).items
        XCTAssertTrue(scene3dMods.map(\.label).contains("material"))

        let stdlib = complete("state x = formatCur|", data: data).items
        XCTAssertTrue(stdlib.map(\.label).contains("formatCurrency"))
        XCTAssertEqual(stdlib.first { $0.label == "formatCurrency" }?.kind, .function)

        let prelude = complete("VStack { SwitchR| }", data: data).items
        XCTAssertEqual(prelude.first?.label, "SwitchRow")
        XCTAssertEqual(prelude.first?.kind, .component)
        XCTAssertEqual(prelude.first?.insert, "SwitchRow(title: , on: , id: , enabled: , controlled: )")
        XCTAssertNotNil(prelude.first?.doc?.sourceLocation)

        let timers = complete("Button(\"Run\") { deb| }", data: data).items
        XCTAssertEqual(timers.first?.label, "debounce")
        XCTAssertEqual(timers.first?.kind, .timer)

        let timerCancel = complete("state handle = nil\nButton(\"Stop\") {\n    handle = after(100) { emit(\"done\") }\n    handle.can|\n}", data: data).items
        XCTAssertEqual(timerCancel.first?.label, "cancel")
        XCTAssertEqual(timerCancel.first?.kind, .timer)

        let types = complete("state total: in|", data: data).items
        XCTAssertTrue(types.map(\.label).contains("int"))
        XCTAssertEqual(types.first { $0.label == "int" }?.kind, .type)

        let colors = complete("Text(\"a\").color(.ac|)", data: data).items
        XCTAssertEqual(colors.first?.label, "accent")

        let l10n = complete("Text(l10n(\"Common.|\"))", data: data).items
        XCTAssertEqual(Set(l10n.map(\.label)), Set(["Common.Cancel", "Common.Done"]))

        let imgs = complete("Image(\"icon.|\")", data: data).items
        XCTAssertEqual(imgs.map(\.label), ["icon.star"])

        let interp = complete("state count = 3\nText(\"Count: \\(cou|)\")", data: data).items
        XCTAssertEqual(interp.first?.label, "count")
    }

    func testSignatureHelpTracksActiveParameterAndNestedCalls() {
        let data = makeData(trust: .app)

        let pos = "import format\nText(format.currency(1200, "
        let help1 = LoomCompletion.signatureHelp(pos, cursor: (pos as NSString).length, data: data)
        XCTAssertEqual(help1?.name, "format.currency")
        XCTAssertEqual(help1?.activeParameter, 1)
        XCTAssertEqual(help1?.parameters.map(\.name), ["amount", "currency"])

        let labelled = "SwitchRow(title: \"Dark\", id: \""
        let help2 = LoomCompletion.signatureHelp(labelled, cursor: (labelled as NSString).length, data: data)
        XCTAssertEqual(help2?.name, "SwitchRow")
        XCTAssertEqual(help2?.parameters[help2?.activeParameter ?? -1].name, "id")

        let nested = "import format\nText(format.percent(0.42, "
        let help3 = LoomCompletion.signatureHelp(nested, cursor: (nested as NSString).length, data: data)
        XCTAssertEqual(help3?.name, "format.percent")
        XCTAssertEqual(help3?.activeParameter, 1)

        let tg = "import telegram\nstate c = telegram.chats.list(limit: 20, "
        let help4 = LoomCompletion.signatureHelp(tg, cursor: (tg as NSString).length, data: data)
        XCTAssertEqual(help4?.name, "telegram.chats.list")
        XCTAssertEqual(help4?.activeParameter, 1)
    }

    func testDocumentationLookupAndRendering() {
        let data = makeData(trust: .app)
        let source = """
        import telegram
        import store
        import api
        state query = ""
        component Badge(label) {
            Text(label)
        }
        state chats = telegram.chats.list(limit: 25)
        VStack {
            Badge(label: formatCurrency(100, "USD"))
            SwitchRow(title: "Sync", on: $query, id: "sync")
            Button("Fetch") {
                let p = await api.fetchProfile(1)
                store.set("last", p)
                after(500) { emit("done") }
            }.padding(8)
        }
        """

        func docFor(_ needle: String) -> LoomDocEntry? {
            let r = (source as NSString).range(of: needle)
            XCTAssertNotEqual(r.location, NSNotFound, needle)
            return LoomCompletion.documentation(source, at: r.location + max(0, r.length - 1), data: data)?.1
        }

        let tgDoc = docFor("telegram.chats.list")
        XCTAssertEqual(tgDoc?.qualifiedName, "telegram.chats.list")
        XCTAssertEqual(tgDoc?.kind, .source)
        XCTAssertEqual(tgDoc?.permission, "chats.read")
        XCTAssertNotNil(tgDoc?.returnShape)
        XCTAssertTrue(tgDoc?.formattedDocumentation.contains("chats.read") ?? false)
        XCTAssertTrue(tgDoc?.formattedDocumentation.contains("Parameters:") ?? false)

        let asyncDoc = docFor("api.fetchProfile")
        XCTAssertEqual(asyncDoc?.qualifiedName, "api.fetchProfile")
        XCTAssertEqual(asyncDoc?.kind, .async)
        XCTAssertEqual(asyncDoc?.example, "let p = await api.fetchProfile(42)")

        let storeDoc = docFor("store.set")
        XCTAssertEqual(storeDoc?.qualifiedName, "store.set")
        XCTAssertEqual(storeDoc?.kind, .action)
        XCTAssertFalse(storeDoc?.summary.isEmpty ?? true)

        let preludeDoc = docFor("SwitchRow")
        XCTAssertEqual(preludeDoc?.kind, .component)
        if case .prelude? = preludeDoc?.sourceLocation {} else { XCTFail("expected prelude sourceLocation") }

        let badgeOffset = (source as NSString).range(of: "Badge(label:").location + 2
        let resolvedBadge = LoomCompletion.documentation(source, at: badgeOffset, data: data)?.1
        XCTAssertEqual(resolvedBadge?.name, "Badge")
        XCTAssertEqual(resolvedBadge?.kind, .component)
        if case .document? = resolvedBadge?.sourceLocation {} else { XCTFail("expected document sourceLocation") }

        let stdlibDoc = docFor("formatCurrency")
        XCTAssertEqual(stdlibDoc?.kind, .stdlib)
        XCTAssertFalse(stdlibDoc?.summary.isEmpty ?? true)

        let timerDoc = docFor("after")
        XCTAssertEqual(timerDoc?.kind, .timer)

        let modDoc = docFor("padding")
        XCTAssertEqual(modDoc?.kind, .modifier)
        XCTAssertFalse(modDoc?.summary.isEmpty ?? true)
    }

    func testBrowserSectionsGroupingAndFiltering() {
        let data = makeData(trust: .user)
        let source = "import store\nVStack { Text(\"Hi\") }"

        let all = LoomCompletion.browserSections(source: source, data: data, query: "", filter: .all)
        XCTAssertTrue(all.contains { $0.libraryName == "store" && $0.imported })
        XCTAssertTrue(all.contains { $0.libraryName == "telegram" && !$0.imported })
        XCTAssertFalse(all.contains { $0.libraryName == "mainShell" })

        let searched = LoomCompletion.browserSections(source: source, data: data, query: "chats.list", filter: .all)
        XCTAssertTrue(searched.flatMap(\.items).contains { $0.qualifiedName == "telegram.chats.list" })

        let preludeOnly = LoomCompletion.browserSections(source: source, data: data, query: "", filter: .prelude)
        XCTAssertEqual(preludeOnly.count, 1)
        XCTAssertTrue(preludeOnly[0].items.contains { $0.name == "SwitchRow" })
    }

    func testLargeIndexCompletionStaysUnder16ms() {
        let session = LoomCompletionSession()
        defer { withExtendedLifetime(session) {} }
        var libs = LoomTelegramLibraries.registry().libraries.values.sorted { $0.name < $1.name }
        libs.append(Self.makeTelegramSampleLibrary(sourceCount: 128))
        libs.append(Self.makeAsyncTestLibrary())
        let l10n = (0..<3000).map { "Screen.Section\($0 / 50).Item\($0)" }
        let images = (0..<300).map { "icon.asset.\($0)" }
        let data = LoomCompletionData(
            prelude: LoomPrelude.telegram,
            colorTokens: ["accent", "background", "text", "secondary", "border", "danger", "listBackground"],
            fontStyles: ["title", "header", "body", "caption", "footnote", "mono"],
            images: images,
            localizationKeys: l10n,
            libraries: libs,
            trust: .app
        )

        let totalIndexed = libs.reduce(0) { $0 + $1.functions.count } + l10n.count + images.count
        XCTAssertGreaterThan(totalIndexed, 5500)

        let queries: [String] = [
            "import telegram\nimport store\nimport ui\nVStack {\n    Sw|\n}",
            "import telegram\nstate c = telegram.|",
            "import telegram\nstate c = telegram.chats.|",
            "import ui\nButton(\"x\") { ui.| }",
            "import api\nButton(\"x\") { await | }",
            "VStack { Text(\"a\").pa| }",
            "Text(l10n(\"Screen.Section12.|\"))",
            "Image(\"icon.asset.|\")",
            "import |",
            "state v = format|",
        ]

        _ = complete(queries[0], data: data)

        var maxMs = 0.0
        var totalMs = 0.0
        for q in queries {
            var dt = Double.infinity
            for _ in 0..<3 {
                let t0 = CFAbsoluteTimeGetCurrent()
                let result = complete(q, data: data)
                dt = min(dt, (CFAbsoluteTimeGetCurrent() - t0) * 1000.0)
                XCTAssertFalse(result.items.isEmpty, q)
            }
            maxMs = max(maxMs, dt)
            totalMs += dt
        }
        let avgMs = totalMs / Double(queries.count)
        XCTAssertLessThan(avgMs, 16.0, "Average warm completion latency \(avgMs) ms exceeded 16 ms budget")
        XCTAssertLessThan(maxMs, 16.0, "Max warm completion latency \(maxMs) ms exceeded 16 ms budget")
    }
}
