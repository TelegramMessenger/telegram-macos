import Foundation
import SwiftSignalKit

final class PanelFeaturedPacks<Item> {
    private struct Summary {
        let items: [Item]
        let ids: [AnyHashable]
        let hasUnread: Bool
        let isLoaded: Bool
    }

    let items = Promise<[Item]>()
    let snapshot = Promise<(items: [Item], isLoaded: Bool)>()
    let hasUnread = Promise<Bool>()

    private let summary = Promise<Summary>()
    private let isUnread: (Item) -> Bool
    private let id: (Item) -> AnyHashable

    private(set) var isStarted: Bool = false

    init(isUnread: @escaping (Item) -> Bool, id: @escaping (Item) -> AnyHashable) {
        self.isUnread = isUnread
        self.id = id
    }

    func start(_ source: Signal<[Item], NoError>, onStage: Signal<Bool, NoError>, firstLoadDelay: Double? = nil, queue: Queue = .concurrentDefaultQueue()) {
        let isUnread = self.isUnread
        let id = self.id
        self.isStarted = true
        let summarized = source |> map { items -> Summary in
            let head = Array(items.prefix(1))
            return Summary(items: head, ids: head.map(id), hasUnread: items.contains(where: isUnread), isLoaded: true)
        }
        let didLoad = Atomic<Bool>(value: false)
        self.summary.set(onStage |> distinctUntilChanged |> mapToSignal { onStage -> Signal<Summary, NoError> in
            guard onStage else {
                return .never()
            }
            if let firstLoadDelay, !didLoad.swap(true) {
                return .single(Summary(items: [], ids: [], hasUnread: false, isLoaded: false)) |> then(.complete() |> delay(firstLoadDelay, queue: queue)) |> then(summarized)
            }
            return summarized
        } |> distinctUntilChanged(isEqual: { lhs, rhs in
            return lhs.ids == rhs.ids && lhs.hasUnread == rhs.hasUnread && lhs.isLoaded == rhs.isLoaded
        }))
        self.items.set(self.summary.get() |> map { $0.items })
        self.snapshot.set(self.summary.get() |> map { (items: $0.items, isLoaded: $0.isLoaded) })
        self.hasUnread.set(self.summary.get() |> map { $0.hasUnread } |> distinctUntilChanged)
    }

    func stop() {
        self.isStarted = false
        self.hasUnread.set(.never())
        self.items.set(.never())
        self.snapshot.set(.never())
        self.summary.set(.never())
    }
}

struct PanelPrefixSection {
    let rowIds: [AnyHashable]
    let count: Int
    let isPrefixed: Bool

    static func keeps(row: AnyHashable, sections: [PanelPrefixSection], limit: Int) -> Bool {
        var total = 0
        for section in sections {
            if section.isPrefixed {
                total += section.count
            }
            if section.rowIds.contains(row) {
                return section.isPrefixed && total <= limit
            }
        }
        return true
    }
}

struct PanelScrollAnchor: Equatable {
    let stableId: AnyHashable
    let offset: CGFloat

    static func topVisible(rows: [(stableId: AnyHashable, minY: CGFloat)], documentOffset: CGFloat, accept: (AnyHashable) -> Bool) -> PanelScrollAnchor? {
        guard documentOffset > 1 else {
            return nil
        }
        for row in rows where accept(row.stableId) {
            return PanelScrollAnchor(stableId: row.stableId, offset: documentOffset - row.minY)
        }
        return nil
    }

    static func atContentTop(rows: [(stableId: AnyHashable, minY: CGFloat, maxY: CGFloat)], documentOffset: CGFloat, topInset: CGFloat, accept: (AnyHashable) -> Bool = { _ in true }) -> PanelScrollAnchor? {
        let top = documentOffset + topInset
        let visible = rows.filter { $0.maxY > top }.map { (stableId: $0.stableId, minY: $0.minY) }
        return topVisible(rows: visible, documentOffset: top, accept: accept)
    }

    static func restoredDocumentOffset(rowMinY: CGFloat, anchor: PanelScrollAnchor, topInset: CGFloat) -> CGFloat {
        return rowMinY + anchor.offset - topInset
    }
}

final class PanelPendingScrollRestore {
    private(set) var anchor: PanelScrollAnchor?

    func set(_ anchor: PanelScrollAnchor?) {
        self.anchor = anchor
    }

    func cancel() {
        self.anchor = nil
    }

    func take(contentArrived: Bool, contains: (AnyHashable) -> Bool) -> PanelScrollAnchor? {
        guard let anchor = self.anchor, contentArrived else {
            return nil
        }
        self.anchor = nil
        return contains(anchor.stableId) ? anchor : nil
    }

    func take(fits: (PanelScrollAnchor) -> Bool) -> PanelScrollAnchor? {
        guard let anchor = self.anchor else {
            return nil
        }
        self.anchor = nil
        return fits(anchor) ? anchor : nil
    }
}
