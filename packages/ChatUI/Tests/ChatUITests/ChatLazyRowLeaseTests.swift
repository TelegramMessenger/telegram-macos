import Foundation
import XCTest
import ChatHistoryModel
import LoomCore
@testable import LoomUI
import TelegramCore
import TelegramTheme
import HostedRows
@testable import ChatUI

extension ChatLoomTextBubbleTests {
    func testIdleEvictionDocumentReplacementAndPublishedRowStaging() throws {
        let scope = ChatLoomDrawnRows(options: .init(measures: true))
        let candidate = bubble(text("A realized row"), mask: try image()), document = try ChatLiveRowsScene.document()
        var palette = LoomTheme.light; palette.images = { [weak images = scope.images] in images?.image($0) }
        let key = 35
        var lifetimes: [LoomLazyRowLifetime] = []
        let observe: (LoomLazyRowLifetime) -> Void = { if $0.key == .int(key) { lifetimes.append($0) } }
        var ctx = LoomUIContext(theme: palette, localize: { $0 })
        ctx.libraries = ctx.libraries.merged(with: LoomLibraries.rowData(scope))
        let page = LoomApplicationPage(id: "chat.history.list.drawn", document: document, context: ctx, initialState: ["rows": .list([])], frame: CGRect(x: 0, y: 0, width: 240, height: 180), trust: .app, hostTextRegistry: scope.registry)
        let view = try XCTUnwrap(page.platformView)
        try bind(view, scope: scope, palette: palette.identity, began: observe) { _ in .bubble(candidate) }
        page.startSources()
        view.configureTable(from: document, margin: 0, keep: 1)
        publish((1 ... 120).map { ($0, 1) }, in: view)
        XCTAssertNil(scope.token(for: key))
        XCTAssertTrue(view.reveal(id: "m\(key)", animated: false, flash: false))
        XCTAssertNotNil(view.element(withId: "m\(key)"))
        let old = try XCTUnwrap(scope.registration(for: key)), oldToken = try XCTUnwrap(scope.token(for: key))
        XCTAssertTrue(view.reveal(id: "m1", animated: false, flash: false)); view.updateNow()
        let deadline = Date().addingTimeInterval(2)
        while scope.token(for: key) != nil && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(scope.token(for: key) == nil && old.registrations.allSatisfy { scope.registry.entry($0.id) == nil })

        XCTAssertTrue(view.reveal(id: "m\(key)", animated: false, flash: false))
        let next = try XCTUnwrap(scope.registration(for: key)), newToken = try XCTUnwrap(scope.token(for: key))
        XCTAssertTrue(newToken != oldToken && scope.starts[key] == 2 && Set(old.registrations.map(\.id)).isDisjoint(with: next.registrations.map(\.id)))
        let viewRow = try XCTUnwrap(view.element(withId: "m\(key)"))
        #if canImport(AppKit)
        let host = try XCTUnwrap(view as? LoomMacPageView)
        let ref = try XCTUnwrap(viewRow.renderObject as? LoomRowReference)
        XCTAssertFalse(try XCTUnwrap(host.namedLayers(target: .list(ref.handle))).isEmpty)
        #endif
        let prevIDs = scope.registered.values.flatMap { $0.registrations.map(\.id) }, retired = scope.retiredIDs
        var replacement = document; replacement.title = "Replacement"
        var rebound = false
        let bindAgain: (any LoomPageView) -> Void = { newView in
            XCTAssertTrue(newView === view && scope.registry.count == 0 && scope.retiredIDs == retired + prevIDs.count)
            #if canImport(AppKit)
            XCTAssertNil(host.namedLayers(target: .list(ref.handle)))
            #else
            XCTAssertNil(viewRow.renderObject)
            #endif
            XCTAssertTrue(prevIDs.allSatisfy { scope.registry.entry($0) == nil })
            do { try self.bind(newView, scope: scope, palette: palette.identity, began: observe) { _ in .bubble(candidate) }; rebound = true }
            catch { XCTFail("Rebind failed: \(error)") }
        }
        page.reload(context: ctx, document: replacement, bindLazyRowResources: bindAgain)
        XCTAssertTrue(rebound && view.reveal(id: "m\(key)", animated: false, flash: false))
        XCTAssertTrue(scope.token(for: key) != newToken && Set(lifetimes).count == lifetimes.count && lifetimes.count >= 3)

        let owner = ChatLoomDrawnRows(shape: .direct, options: .init(measures: true))
        var listCtx = LoomUIContext(theme: .light, localize: { $0 }); listCtx.libraries = listCtx.libraries.merged(with: LoomLibraries.rowData(owner))
        let listView = LoomPlatformView.openPage(document: document, context: listCtx, initialState: ["rows": .list([])], frame: CGRect(x: 0, y: 0, width: 320, height: 120), hostTextRegistry: owner.registry, startsSources: false, rendersInitially: false)
        let list = ChatLoomHistoryList(attaching: listView, presentation: theme, owner: owner, context: nil)
        XCTAssertTrue(list.bindAttached()); listView.runtime.activateSources()
        let base = owner.rowItem
        var leased: [(key: Int, item: HostedRowItem?)] = []
        owner.rowItem = { let item = base?($0); leased.append(($0, item)); return item }
        let peerId = EnginePeer.Id(namespace: EnginePeer.Id.Namespace._internalFromInt32Value(0), id: ._internalFromInt64Value(1))
        let entry = ChatHistoryEntry.UnreadEntry(EngineMessage.Index(id: EngineMessage.Id(peerId: peerId, namespace: 0, id: 10), timestamp: 100), .bubble, theme, .init(nil, .init()))
        let item1 = try XCTUnwrap(ChatLoomUnreadRowItem(NSMakeSize(320, 32), entry: entry, presentation: theme, text: "Unread 1"))
        let item2 = try XCTUnwrap(ChatLoomUnreadRowItem(NSMakeSize(320, 32), entry: entry, presentation: theme, text: "Unread 2"))
        let item3 = try XCTUnwrap(ChatLoomUnreadRowItem(NSMakeSize(320, 32), entry: entry, presentation: theme, text: "Unread 3"))
        let inserted = HostedRowItem(NSMakeSize(320, 32), stableId: AnyHashable("inserted"))
        let width = ChatLoomHistoryList.DrawnWidth(points: 320, epoch: 1, isSettled: true)
        list.set(newestFirst: [item1], animated: false, drawnWidth: width)
        let k = list.key(for: item1)
        XCTAssertTrue(owner.token(for: k) != nil && leased.last?.item === item1)
        leased.removeAll(); list.set(newestFirst: [item2], animated: false, drawnWidth: width)
        XCTAssertTrue(owner.stagedAttempts == 1 && !leased.isEmpty && leased.allSatisfy { $0.key == k && $0.item === item2 })
        leased.removeAll(); list.set(newestFirst: [inserted, item3], animated: false, drawnWidth: width)
        XCTAssertTrue(owner.stagedAttempts == 2 && leased.filter { $0.key == k }.allSatisfy { $0.item === item3 })
        list.set(newestFirst: [inserted], animated: false, drawnWidth: width)
        XCTAssertNil(owner.token(for: k))
    }
}
