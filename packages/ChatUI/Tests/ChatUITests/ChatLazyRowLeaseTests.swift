import Foundation
import InlineStickerLayer
import XCTest
import ChatHistoryModel
import ColorPalette
import LoomCore
import LoomUI
import Postbox
import TelegramTheme
import HostedRows
import Colors; import FoundationUtils
#if canImport(AppKit)
import LoomAppKit
#endif
import InputView
@testable import ChatDrawnRows
@testable import ChatUI
import LoomCompiler

// Waits for the Loom change that lets a replaced document end the row leases of the old one (portable-reload-ends-row-leases), and for a surface that drops rows far from the viewport; moved here as it was.
extension ChatLoomTextBubbleTests {
    func testIdleEvictionDocumentReplacementAndPublishedRowStaging() throws {
        let scope = ChatLoomDrawnRows(textOffset: 0, options: .init(measures: true))
        let candidate = bubble(text("A realized row"), mask: try image()), document = try drawnDocument()
        var theme = LoomTheme.light; theme.images = { [weak images = scope.images] in images?.image($0) }
        let key = 35
        var lifetimes: [LoomLazyRowLifetime] = []
        let observe: (LoomLazyRowLifetime) -> Void = { if $0.key == .int(key) { lifetimes.append($0) } }
        let view = try boundView(document, scope: scope, theme: theme, frame: CGRect(x: 0, y: 0, width: 240, height: 180), began: observe) { _ in .bubble(candidate) }
        view.lazyMargin = 0; view.lazyKeep = 1
        #if canImport(AppKit)
        view.lazyRefill = 0
        #endif
        publish((1 ... 120).map { ($0, 1) }, in: view)
        let lazy = try XCTUnwrap(view.runtime.lazyForEaches.first)
        XCTAssertNil(scope.token(for: key))
        XCTAssertNotNil(view.runtime.realize(lazy, row: key - 1))
        let old = try XCTUnwrap(scope.registration(for: key)), oldToken = try XCTUnwrap(scope.token(for: key))
        view.updateNow()
        let deadline = Date().addingTimeInterval(2)
        while scope.token(for: key) != nil && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(scope.token(for: key) == nil && old.registrations.allSatisfy { scope.registry.entry($0.id) == nil })

        XCTAssertTrue(view.reveal(id: "m\(key)", animated: false, flash: false))
        let next = try XCTUnwrap(scope.registration(for: key)), newToken = try XCTUnwrap(scope.token(for: key))
        XCTAssertTrue(newToken != oldToken && scope.starts[key] == 2 && Set(old.registrations.map(\.id)).isDisjoint(with: next.registrations.map(\.id)))
        let viewRow = try XCTUnwrap(view.element(id: "m\(key)"))
        let prevIDs = scope.registered.values.flatMap { $0.registrations.map(\.id) }, retired = scope.retiredIDs
        var replacement = document; replacement.title = "Replacement"
        var ctx = LoomUIContext(theme: theme, localize: { $0 }); ctx.libraries = ctx.libraries.merged(with: LoomLibraries.rowData(scope))
        var rebound = false
        let bindAgain: (LoomView) -> Void = { newView in
            XCTAssertTrue(newView === view && scope.registry.count == 0 && scope.retiredIDs == retired + prevIDs.count && viewRow.renderObject == nil)
            XCTAssertTrue(prevIDs.allSatisfy { scope.registry.entry($0) == nil })
            do { try self.bind(newView, scope: scope, palette: theme.identity, began: observe) { _ in .bubble(candidate) }; rebound = true }
            catch { XCTFail("Rebind failed: \(error)") }
        }
        #if canImport(AppKit)
        view.update(context: ctx, document: replacement, bindLazyRowResources: bindAgain)
        #else
        view.reload(context: ctx, document: replacement, bindLazyRowResources: bindAgain)
        #endif
        XCTAssertTrue(rebound && view.reveal(id: "m\(key)", animated: false, flash: false))
        XCTAssertTrue(scope.token(for: key) != newToken && Set(lifetimes).count == lifetimes.count && lifetimes.count >= 3)

        let owner = ChatLoomDrawnRows(textOffset: 0, shape: .direct, options: .init(measures: true))
        var listCtx = LoomUIContext(theme: .light, localize: { $0 }); listCtx.libraries = listCtx.libraries.merged(with: LoomLibraries.rowData(owner))
        let listView = LoomView(document: document, context: listCtx, initialState: ["rows": .list([])], frame: CGRect(x: 0, y: 0, width: 320, height: 120), trust: .app, startsSources: false, rendersInitially: false, hostTextRegistry: owner.registry)
        let list = ChatLoomHistoryList(attaching: listView, presentation: TelegramTheme.theme, owner: owner, context: nil)
        XCTAssertTrue(list.bindAttached()); listView.startSources()
        let base = owner.rowItem
        var leased: [(key: Int, item: HostedRowItem?)] = []
        owner.rowItem = { let item = base?($0); leased.append(($0, item)); return item }
        let peerId = PeerId(namespace: PeerId.Namespace._internalFromInt32Value(0), id: ._internalFromInt64Value(1))
        let entry = ChatHistoryEntry.UnreadEntry(MessageIndex(id: MessageId(peerId: peerId, namespace: 0, id: 10), timestamp: 100), .bubble, TelegramTheme.theme, .init(nil, .init()))
        let item1 = try XCTUnwrap(ChatLoomUnreadRowItem(NSMakeSize(320, 32), entry: entry, presentation: TelegramTheme.theme, text: "Unread 1"))
        let item2 = try XCTUnwrap(ChatLoomUnreadRowItem(NSMakeSize(320, 32), entry: entry, presentation: TelegramTheme.theme, text: "Unread 2"))
        let item3 = try XCTUnwrap(ChatLoomUnreadRowItem(NSMakeSize(320, 32), entry: entry, presentation: TelegramTheme.theme, text: "Unread 3"))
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
