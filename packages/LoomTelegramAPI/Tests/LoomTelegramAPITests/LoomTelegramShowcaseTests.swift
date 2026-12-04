import AppKit
import LoomCompiler
import LoomCore
import LoomStore
import LoomTelegram
@testable import LoomTelegramAPI
import LoomTools
@_spi(LoomTools) import LoomUI
import XCTest
import LoomTelegramLab
import LoomGalleryDemos

final class LoomTelegramShowcaseTests: XCTestCase {
    private func makeSeededStore(seed: [String: Value] = TelegramReadMockBackend.defaultStoreSeed) -> (LoomStore, LoomStoreNamespace, LoomLibraries) {
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let namespace = LoomStoreNamespace.document(id: "telegram-showcase", publisher: .content(hash: "demo", scope: "test"))
        let ready = expectation(description: "store ready")
        store.prepare(namespace) { ready.fulfill() }
        wait(for: [ready], timeout: 2.0)
        if !seed.isEmpty {
            let applied = expectation(description: "store seeded")
            store.apply(namespace, seed.map { .set($0.key, $0.value) }) { _, _ in }
            DispatchQueue.main.async { applied.fulfill() }
            wait(for: [applied], timeout: 2.0)
        }
        return (store, namespace, LoomStoreLibrary.make(store.session(namespace)))
    }

    private func makeLibraries(backend: TelegramReadMockBackend, storeLibrary: LoomLibraries? = nil) -> LoomLibraries {
        var libs = LoomTelegramLibraries.registry().merged(with: TelegramReadLibrary.make(backend: backend))
        if let storeLibrary {
            libs = libs.merged(with: storeLibrary)
        }
        return libs
    }

    private func makeMessageFinder(backend: TelegramReadMockBackend) throws -> (Document, LoomLibraries) {
        let page = try XCTUnwrap(LoomGallery.page("game-message-finder"))
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = makeLibraries(backend: backend)
        let previousProfile = LoomHostProfile.current
        LoomHostProfile.current = .telegram
        defer { LoomHostProfile.current = previousProfile }
        let config = LoomGallery.configuration(page, context: context, prelude: LoomPrelude.telegram, completion: LoomCompletionData())
        var warnings: [CompileError] = []
        let document = try LoomCompiler.compile(config.source, prelude: config.prelude, libraries: config.context.libraries,
                                                trust: .app, warnings: { warnings.append($0) })
        XCTAssertTrue(warnings.isEmpty, "\(page.id) warnings: \(warnings.map(\.message))")
        return (document, config.context.libraries)
    }

    func testEveryBoundFunctionAppearsInShowcaseDemosWithZeroDiagnostics() throws {
        let pages = TelegramReadLibrary.galleryPages
        XCTAssertEqual(pages.count, 26)
        XCTAssertEqual(Set(pages.map(\.id)).count, pages.count)
        XCTAssertEqual(pages.first?.source, TelegramReadLibrary.gallerySource)

        let backend = TelegramReadMockBackend(mode: .populated)
        let libraries = makeLibraries(backend: backend)
        var covered = Set<TelegramReadSource>()

        for page in pages {
            var plainWarnings: [CompileError] = []
            let plainDoc = try LoomCompiler.compile(
                page.source,
                prelude: nil,
                libraries: libraries,
                trust: .app,
                warnings: { plainWarnings.append($0) }
            )
            XCTAssertTrue(plainWarnings.isEmpty, "\(page.id) warnings (no prelude): \(plainWarnings.map(\.message))")

            var preludeWarnings: [CompileError] = []
            let preludeDoc = try LoomCompiler.compile(
                page.source,
                prelude: LoomPrelude.telegram,
                libraries: libraries,
                trust: .app,
                warnings: { preludeWarnings.append($0) }
            )
            XCTAssertTrue(preludeWarnings.isEmpty, "\(page.id) warnings (telegram prelude): \(preludeWarnings.map(\.message))")
            XCTAssertFalse(preludeDoc.nodes.isEmpty, "\(page.id) produced no nodes")

            let telegramFunctions = Set(plainDoc.functions.filter { $0.hasPrefix("telegram.") })
            XCTAssertFalse(telegramFunctions.isEmpty, "\(page.id) calls no telegram.* functions")
            XCTAssertLessThanOrEqual(
                telegramFunctions.count,
                TelegramReadLimits().concurrent,
                "\(page.id) uses \(telegramFunctions.count) telegram.* sources which exceeds default concurrent budget"
            )

            for name in telegramFunctions {
                let source = try XCTUnwrap(TelegramReadSource(rawValue: name), "Unknown source \(name) in \(page.id)")
                covered.insert(source)
                XCTAssertTrue(
                    page.source.contains("\"\(name) (\(source.delivery.rawValue))\""),
                    "\(page.id) ApiFooter must list \(name) (\(source.delivery.rawValue))"
                )
            }
        }

        let (finder, _) = try makeMessageFinder(backend: backend)
        covered.formUnion(finder.functions.compactMap(TelegramReadSource.init(rawValue:)))
        let allSources = Set(TelegramReadSource.allCases)
        let missing = allSources.subtracting(covered).map(\.rawValue).sorted()
        XCTAssertTrue(missing.isEmpty, "Uncovered TelegramReadSource bindings (\(missing.count)): \(missing.joined(separator: ", "))")
        XCTAssertEqual(covered.count, allSources.count)
    }

    func testEveryShowcasePageRendersPopulatedEmptyLoadingAndErrorStates() throws {
        let (_, _, storeLibrary) = makeSeededStore()
        var populatedInvoked = Set<TelegramReadSource>()
        for mode in TelegramReadMockBackend.Mode.allCases {
            for page in TelegramReadLibrary.galleryPages {
                let backend = TelegramReadMockBackend(mode: mode)
                let libraries = makeLibraries(backend: backend, storeLibrary: storeLibrary)
                let doc = try LoomCompiler.compile(page.source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
                var context = LoomUIContext(theme: .light, localize: { $0 })
                context.libraries = libraries
                let view = LoomView(document: doc, context: context, frame: NSRect(x: 0, y: 0, width: 520, height: 820), trust: .app)
                view.updateNow()
                _ = view.runtime.flush()
                view.updateNow()

                let elements = view.elements(where: { _ in true }, limit: 4096)
                XCTAssertGreaterThan(elements.count, 5, "\(page.id) in mode \(mode.rawValue) rendered too few elements")
                let footer = view.elements(where: { $0.style.id == "api-footer" })
                XCTAssertEqual(footer.count, 1, "\(page.id) missing api-footer in mode \(mode.rawValue)")
                if mode == .populated {
                    let pageExpected = Set(doc.functions.compactMap { TelegramReadSource(rawValue: $0) })
                    let pageInvoked = Set(backend.requests.map(\.source))
                    let uninvoked = pageExpected.subtracting(pageInvoked).map(\.rawValue).sorted()
                    XCTAssertTrue(uninvoked.isEmpty, "\(page.id) failed to invoke sources at runtime: \(uninvoked.joined(separator: ", "))")
                    populatedInvoked.formUnion(pageInvoked)
                }
                view.runtime.stopSources()
            }
        }
        let backend = TelegramReadMockBackend()
        let (finder, libraries) = try makeMessageFinder(backend: backend)
        let runtime = LoomRuntime(document: finder, libraries: libraries, trust: .app)
        runtime.activateSources()
        XCTAssertFalse(runtime.value(of: "recent")?.asList?.isEmpty ?? true)
        populatedInvoked.formUnion(backend.requests.map(\.source))
        runtime.stopSources()
        let allSources = Set(TelegramReadSource.allCases)
        let missingRuntime = allSources.subtracting(populatedInvoked).map(\.rawValue).sorted()
        XCTAssertTrue(missingRuntime.isEmpty, "Sources never invoked at runtime (\(missingRuntime.count)): \(missingRuntime.joined(separator: ", "))")
        XCTAssertEqual(populatedInvoked.count, allSources.count)
    }

    func testStoreRemembersLastPickedChatAcrossShowcasePages() throws {
        let (store, namespace, storeLibrary) = makeSeededStore(seed: [:])
        let backend = TelegramReadMockBackend(mode: .populated)
        let libraries = makeLibraries(backend: backend, storeLibrary: storeLibrary)

        let livePage = try XCTUnwrap(TelegramReadLibrary.galleryPage("telegram-data"))
        let liveDoc = try LoomCompiler.compile(livePage.source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let liveView = LoomView(document: liveDoc, context: context, frame: NSRect(x: 0, y: 0, width: 520, height: 820), trust: .app)
        liveView.updateNow()

        let releaseRow = try XCTUnwrap(liveView.elements(where: { $0.style.id == "peer:2:88" }).first)
        XCTAssertTrue(liveView.automationTap(releaseRow))
        liveView.updateNow()

        let stored = expectation(description: "store updated")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { stored.fulfill() }
        wait(for: [stored], timeout: 1.0)
        XCTAssertEqual(store.get(namespace, "telegram.demo.peerId"), .string("peer:2:88"))
        liveView.runtime.stopSources()

        for pageId in ["telegram-day-calendar", "telegram-date-range-stats", "telegram-profile-members", "telegram-media-gallery", "telegram-admin-stats"] {
            let page = try XCTUnwrap(TelegramReadLibrary.galleryPage(pageId))
            let doc = try LoomCompiler.compile(page.source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
            let rt = LoomRuntime(document: doc, libraries: libraries, trust: .app)
            rt.activateSources()
            _ = rt.flush()
            let slotName = pageId == "telegram-admin-stats" ? "selectedPeer" : "selected"
            XCTAssertEqual(rt.value(of: slotName), .string("peer:2:88"), "\(pageId) did not restore remembered peer from store")
            rt.stopSources()
        }
    }

    func testLiveChatPushUpdatesAndPaginationOnShowcasePages() throws {
        let (_, _, storeLibrary) = makeSeededStore()
        let backend = TelegramReadMockBackend(mode: .populated)
        let libraries = makeLibraries(backend: backend, storeLibrary: storeLibrary)

        let livePage = try XCTUnwrap(TelegramReadLibrary.galleryPage("telegram-data"))
        let liveDoc = try LoomCompiler.compile(livePage.source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        let rt = LoomRuntime(document: liveDoc, libraries: libraries, trust: .app)
        rt.activateSources()
        _ = rt.flush()

        XCTAssertEqual(rt.value(of: "selected"), .string("peer:2:42"))
        let liveMessage = TelegramReadRecords.message(
            id: "message:2:42:0:99", peerId: "peer:2:42", text: "Pushed live event!",
            timestamp: 1795392500, isIncoming: true, isRead: false
        )
        backend.pushLiveUpdate(.chatsLastMessages, value: .list([liveMessage]))
        backend.pushLiveUpdate(.chatsUnreadSummary, value: .record(["unreadMessages": .int(15), "unreadChats": .int(4), "totalUnreadMessages": .int(29), "totalUnreadChats": .int(7)]))
        _ = rt.flush()
        XCTAssertEqual(rt.value(of: "messages"), .list([liveMessage]))
        if case let .record(summary) = rt.value(of: "unreadSummary") {
            XCTAssertEqual(summary["unreadMessages"], .int(15))
        } else {
            XCTFail("Expected unread summary record")
        }
        rt.stopSources()

        let searchPage = try XCTUnwrap(TelegramReadLibrary.galleryPage("telegram-search"))
        let searchDoc = try LoomCompiler.compile(searchPage.source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let searchView = LoomView(document: searchDoc, context: context, frame: NSRect(x: 0, y: 0, width: 520, height: 820), trust: .app)
        searchView.updateNow()
        let loadMore = try XCTUnwrap(searchView.elements(where: { $0.style.id == "search-load-more" }).first)
        XCTAssertTrue(searchView.automationTap(loadMore))
        searchView.updateNow()
        XCTAssertEqual(searchView.runtime.value(of: "searchCursor"), .string("s:1"))
        let searches = backend.requests.filter { $0.source == .searchMessages }.count
        let searchInput = try XCTUnwrap(searchView.elements(where: { $0.style.id == "search-input" }).first)
        searchView.runtime.writeBinding(searchInput, "")
        _ = searchView.runtime.flush()
        searchView.updateNow()
        XCTAssertEqual(searchView.runtime.value(of: "searchCursor"), .null)
        XCTAssertEqual(backend.requests.filter { $0.source == .searchMessages }.count, searches)
        XCTAssertEqual(searchView.elements(where: { $0.style.id == "search-prompt" }).count, 1)
        searchView.runtime.stopSources()
    }
    func testUnreadPagingPatternLoadsEveryPageOnceThroughLoadMore() throws {
        let backend = TelegramReadMockBackend(mode: .populated)
        let libraries = makeLibraries(backend: backend)
        let page = try XCTUnwrap(TelegramReadLibrary.galleryPage("telegram-unread-paging"))
        var warnings: [CompileError] = []
        let doc = try LoomCompiler.compile(page.source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user,
                                           warnings: { warnings.append($0) })
        XCTAssertTrue(warnings.isEmpty, "warnings: \(warnings.map(\.message))")
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()

        func rows(_ slot: String) -> [Value] { runtime.value(of: slot)?.asList ?? [] }
        func ids(_ slot: String) -> [String] {
            rows(slot).compactMap { row -> String? in
                guard case let .record(fields) = row else { return nil }
                return fields["id"]?.asString
            }
        }

        XCTAssertEqual(rows("unreadRows").count, 20)
        XCTAssertEqual(runtime.value(of: "selected"), .string("peer:2:42"))
        var pages = 1
        while case let .record(current)? = runtime.value(of: "unreadPage"), current["nextCursor"] != .null, pages < 10 {
            XCTAssertEqual(current["hasEarlier"], .bool(true))
            XCTAssertTrue(runtime.handle("loadMore", [.string("unread")]))
            _ = runtime.flush()
            pages += 1
        }
        XCTAssertEqual(pages, 3)
        let unreadIds = ids("unreadRows")
        XCTAssertEqual(unreadIds.count, 45)
        XCTAssertEqual(Set(unreadIds).count, 45)
        let expectedOrder = TelegramReadMockBackend.unreadFixture.compactMap { message -> String? in
            guard case let .record(fields) = message.value else { return nil }
            return fields["id"]?.asString
        }
        XCTAssertEqual(unreadIds, expectedOrder)
        for row in rows("unreadRows") {
            guard case let .record(fields) = row else { return XCTFail("message record expected") }
            XCTAssertEqual(fields["isIncoming"], .bool(true))
            XCTAssertEqual(fields["isRead"], .bool(false))
        }
        if case let .record(last)? = runtime.value(of: "unreadPage") {
            XCTAssertEqual(last["nextCursor"], .null)
            XCTAssertEqual(last["hasEarlier"], .bool(false))
        } else {
            XCTFail("expected the last unread page")
        }
        let finalCursor = runtime.value(of: "unreadCursor")
        XCTAssertTrue(runtime.handle("loadMore", [.string("unread")]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "unreadCursor"), finalCursor)

        let reloads = backend.requests.filter { $0.source == .messagesUnread }.count
        XCTAssertEqual(reloads, 3)

        XCTAssertEqual(rows("historyRows").count, 15)
        XCTAssertEqual(ids("historyRows").first, expectedOrder.first)
        XCTAssertEqual(rows("contactRows").count, 2)

        let live = TelegramReadRecords.page(items: .list([TelegramReadMockBackend.unreadFixture[44].value]), hasEarlier: false, hasLater: true)
        backend.pushLiveUpdate(.messagesUnread, value: live)
        _ = runtime.flush()
        XCTAssertEqual(rows("unreadRows").count, 45)
        runtime.stopSources()
    }

    func testPagedSourcesShareOneResultShape() throws {
        let backend = TelegramReadMockBackend(mode: .populated)
        let libraries = TelegramReadLibrary.make(backend: backend)
        let paged = TelegramReadSource.allCases.filter(\.isPaged)
        XCTAssertTrue(paged.contains(.messagesUnread))
        XCTAssertTrue(paged.contains(.chatsList))
        XCTAssertTrue(paged.contains(.chatsMembers))
        XCTAssertTrue(paged.contains(.contactsPage))
        XCTAssertTrue(paged.contains(.searchMessages))
        for source in paged {
            XCTAssertEqual(source.parameters.first { $0.name == "cursor" }?.omittable, true, source.rawValue)
            if source != .searchGifs {
                XCTAssertNotNil(source.parameters.first { $0.name == "count" || $0.name == "limit" }, source.rawValue)
            }
        }
        for mode in [TelegramReadMockBackend.Mode.populated, .empty] {
            let modeBackend = TelegramReadMockBackend(mode: mode)
            for source in paged {
                var values: [Value] = []
                for parameter in source.parameters {
                    if parameter.omittable { break }
                    switch parameter.kind {
                    case .peerId: values.append(.string("peer:2:42"))
                    case .messageId: values.append(.string("message:2:42:0:7"))
                    case .dayDate: values.append(.string("2026-11-23"))
                    case .int32: values.append(.int(parameter.name == "to" ? 1795392000 : 1795000000))
                    case .int64: values.append(.string("99"))
                    default: values.append(.string("release"))
                    }
                }
                var result: Value?
                TelegramReadLibrary.fetchOnce(source, values: values, backend: modeBackend) { result = $0 }
                guard case let .record(fields)? = result else {
                    XCTFail("\(source.rawValue) in \(mode.rawValue) returned \(String(describing: result))")
                    continue
                }
                XCTAssertNotNil(fields["items"]?.asList, "\(source.rawValue) items")
                XCTAssertNotNil(fields["nextCursor"], "\(source.rawValue) nextCursor")
                XCTAssertNotNil(fields["hasEarlier"], "\(source.rawValue) hasEarlier")
                XCTAssertNotNil(fields["hasLater"], "\(source.rawValue) hasLater")
                if case let .string(cursor)? = fields["nextCursor"] {
                    XCTAssertEqual(fields["hasEarlier"], .bool(true), source.rawValue)
                    XCTAssertLessThanOrEqual(cursor.utf8.count, 128, source.rawValue)
                }
            }
        }
        _ = libraries
    }
}
