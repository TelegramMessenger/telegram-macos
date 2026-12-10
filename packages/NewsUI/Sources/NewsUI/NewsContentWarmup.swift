import Cocoa
import FoundationUtils
import SwiftSignalKit
import TelegramCore

enum NewsContentWarmup {
    private static let done = Atomic<Bool>(value: false)
    private static let sampled = 24
    private static let queue = DispatchQueue(label: "news.content-warmup", qos: .utility)

    private struct Kind: Hashable {
        let hasText: Bool
        let hasMedia: Bool
        let hasPage: Bool
    }

    static func run(model: NewsFeedModel, arguments: NewsArguments, rowWidth: CGFloat) {
        guard rowWidth > 0, !done.swap(true) else { return }
        let posts: [NewsPost] = model.stateValue.with { state in
            var posts: [NewsPost] = []
            for item in state.forYou?.items ?? [] {
                if case let .post(post) = item {
                    posts.append(post)
                }
                if posts.count >= sampled {
                    break
                }
            }
            return posts + (state.added?.posts.prefix(sampled) ?? [])
        }
        var kinds = Set<Kind>()
        var picked: [NewsPost] = []
        for post in posts {
            let message = post.message
            let kind = Kind(hasText: !message.text.isEmpty, hasMedia: !post.galleryItems.isEmpty, hasPage: message.media.contains { $0 is TelegramMediaWebpage })
            if kinds.insert(kind).inserted {
                picked.append(post)
            }
        }
        guard !picked.isEmpty else {
            _ = done.swap(false)
            return
        }
        let context = model.context
        let cache = arguments.postContentCache
        let column = max(30, min(660, rowWidth - 74))
        queue.async {
            let started = CACurrentMediaTime()
            for source in picked {
                var post = source
                post.displayMode = .expanded
                post.locksDisplayMode = true
                _ = cache.content(context: context, post: post, column: column, fontSize: NewsExpandedPostLayout.readerFontSize)
            }
            NewsFeedTrace.log("content warmup \(picked.count) kinds \(String(format: "%.1f", (CACurrentMediaTime() - started) * 1000)) ms")
        }
    }
}
