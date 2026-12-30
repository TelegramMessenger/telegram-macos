import SwiftSignalKit
import TelegramCore

final class PanelFeaturedPacks {
    private struct Summary {
        let items: [FeaturedStickerPackItem]
        let hasUnread: Bool
        let isLoaded: Bool
    }

    let snapshot = Promise<(items: [FeaturedStickerPackItem], isLoaded: Bool)>()
    let hasUnread = Promise<Bool>()

    private let summary = Promise<Summary>()

    func start(_ source: Signal<[FeaturedStickerPackItem], NoError>, onStage: Signal<Bool, NoError>, firstLoadDelay: Double? = nil, queue: Queue = .concurrentDefaultQueue()) {
        let summarized = source |> map { items in
            Summary(items: Array(items.prefix(1)), hasUnread: items.contains(where: \.unread), isLoaded: true)
        }
        let didLoad = Atomic<Bool>(value: false)
        summary.set(onStage |> distinctUntilChanged |> mapToSignal { onStage -> Signal<Summary, NoError> in
            guard onStage else { return .never() }
            if let firstLoadDelay, !didLoad.swap(true) {
                return .single(Summary(items: [], hasUnread: false, isLoaded: false)) |> then(.complete() |> delay(firstLoadDelay, queue: queue)) |> then(summarized)
            }
            return summarized
        } |> distinctUntilChanged(isEqual: { $0.items.first?.info.id == $1.items.first?.info.id && $0.hasUnread == $1.hasUnread && $0.isLoaded == $1.isLoaded }))
        snapshot.set(summary.get() |> map { (items: $0.items, isLoaded: $0.isLoaded) })
        hasUnread.set(summary.get() |> map { $0.hasUnread } |> distinctUntilChanged)
    }

    func stop() {
        hasUnread.set(.never())
        snapshot.set(.never())
        summary.set(.never())
    }
}
