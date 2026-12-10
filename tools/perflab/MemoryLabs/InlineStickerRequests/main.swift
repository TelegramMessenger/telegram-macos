import Foundation
import SwiftSignalKit

public final class Postbox {}
public final class TelegramMediaFile {}

public enum StickerPackReference: Equatable {
    case id(Int64, Int64)
    case iconStatusEmoji
}

public final class TelegramEngine {
    let stickers = Resolver()
}

final class Resolver {
    private var pending = [Int: Subscriber<[Int64: TelegramMediaFile], NoError>]()
    private(set) var starts = 0
    var count: Int { pending.count }

    func reply(to token: Int, id: Int64, file: TelegramMediaFile) {
        pending[token]?.putNext([id: file])
        pending[token]?.putCompletion()
    }

    func finishPending() {
        for subscriber in Array(pending.values) {
            subscriber.putNext([:])
            subscriber.putCompletion()
        }
    }

    func resolveInlineStickers(fileIds: [Int64]) -> Signal<[Int64: TelegramMediaFile], NoError> {
        precondition(fileIds.count == 1)
        return Signal { subscriber in
            self.starts += 1
            let token = self.starts
            self.pending[token] = subscriber
            return ActionDisposable { self.pending.removeValue(forKey: token) }
        }
    }
}

func heapKiB() -> Int {
    var stats = malloc_statistics_t()
    malloc_zone_statistics(nil, &stats)
    return Int(stats.size_in_use / 1024)
}

func cycle(context: InlineStickersContext, engine: TelegramEngine, openerLeavesFirst: Bool, scroll: Bool) {
    var firstOpen = 0
    var firstClose = 0
    let pageSize = CommandLine.arguments.contains("--wide") ? 256 : 64
    for cycle in 0 ..< 20 {
        var openers = [Disposable]()
        var joiners = [Disposable]()
        for index in 0 ..< pageSize {
            let id = Int64((scroll ? cycle * pageSize : 0) + index)
            openers.append(context.load(fileId: id).start())
            joiners.append(context.load(fileId: id).start())
        }
        let open = engine.stickers.count
        for subscription in openerLeavesFirst ? openers : joiners { subscription.dispose() }
        precondition(engine.stickers.count == open)
        for subscription in openerLeavesFirst ? joiners : openers { subscription.dispose() }
        if cycle == 0 {
            firstOpen = open
            firstClose = engine.stickers.count
        }
    }
    print("openerLeavesFirst=\(openerLeavesFirst) firstOpen=\(firstOpen) firstClose=\(firstClose) lastClose=\(engine.stickers.count) starts=\(engine.stickers.starts)", terminator: " ")
}

func exercise(openerLeavesFirst: Bool, check: Bool) {
    let engine = TelegramEngine()
    let baseline = heapKiB()
    var context: InlineStickersContext? = InlineStickersContext(postbox: Postbox(), engine: engine)
    weak let observed = context
    let scroll = CommandLine.arguments.contains("--scroll")
    cycle(context: context!, engine: engine, openerLeavesFirst: openerLeavesFirst, scroll: scroll)
    if scroll { print("accountHeapGrowthKiB=\(heapKiB() - baseline)", terminator: " ") }
    context = nil
    let closed = heapKiB()
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
    if check { precondition(engine.stickers.count == 0 && observed == nil) }
    print("retainedContext=\(observed != nil) closeGrowthKiB=\(closed - baseline) idleGrowthKiB=\(heapKiB() - baseline)")
    engine.stickers.finishPending()
    precondition(engine.stickers.count == 0 && observed == nil)
}

func cacheHits() {
    let engine = TelegramEngine()
    let context = InlineStickersContext(postbox: Postbox(), engine: engine)
    let file = TelegramMediaFile()
    let first = context.load(fileId: 7).start()
    engine.stickers.reply(to: 1, id: 7, file: file)
    first.dispose()
    var hits = 0
    for _ in 0 ..< 100_000 {
        let request = context.load(fileId: 7).start(next: { result in
            if result === file { hits += 1 }
        })
        request.dispose()
    }
    precondition(hits == 100_000 && engine.stickers.starts == 1)
    print("hits=\(hits) starts=\(engine.stickers.starts)")
}

func checkSharedResults() {
    let engine = TelegramEngine()
    let resolver = engine.stickers
    let context = InlineStickersContext(postbox: Postbox(), engine: engine)
    let file = TelegramMediaFile()
    var received = [TelegramMediaFile]()
    let first = context.load(fileId: 7).start(next: { _ in preconditionFailure() })
    let second = context.load(fileId: 7).start(next: { received.append($0!) })
    precondition(resolver.starts == 1)
    first.dispose()
    resolver.reply(to: 1, id: 7, file: file)
    precondition(received.count == 1 && received[0] === file)
    second.dispose()
    let cached = context.load(fileId: 7).start(next: { received.append($0!) })
    precondition(received.count == 2 && received[1] === file && resolver.starts == 1)
    cached.dispose()

    let status = context.load(fileId: 7, checkStatus: true).start()
    let joined = context.load(fileId: 7, checkStatus: true).start()
    status.dispose()
    joined.dispose()
    precondition(resolver.count == 0)
    let retry = context.load(fileId: 7, checkStatus: true).start(next: { received.append($0!) })
    precondition(resolver.starts == 3 && resolver.count == 1)
    resolver.reply(to: 2, id: 7, file: TelegramMediaFile())
    resolver.reply(to: 3, id: 7, file: file)
    precondition(received.count == 3 && received[2] === file)
    retry.dispose()
}

func checkCancelledPagesKeepResolvedFiles() {
    let engine = TelegramEngine()
    let context = InlineStickersContext(postbox: Postbox(), engine: engine, unusedLimit: 2)
    let file = TelegramMediaFile()
    let loaded = context.load(fileId: 1).start()
    engine.stickers.reply(to: 1, id: 1, file: file)
    loaded.dispose()
    for id in 2 ... 100 {
        let waiting = context.load(fileId: Int64(id)).start()
        waiting.dispose()
    }
    let starts = engine.stickers.starts
    var cached: TelegramMediaFile?
    let existing = context.load(fileId: 1).start(next: { cached = $0 })
    precondition(cached === file && engine.stickers.starts == starts && engine.stickers.count == 0)
    existing.dispose()
}

let check = CommandLine.arguments.contains("--check")
if CommandLine.arguments.contains("--hits") {
    cacheHits()
} else {
    if check {
        checkSharedResults()
        checkCancelledPagesKeepResolvedFiles()
    }
    exercise(openerLeavesFirst: false, check: check)
    exercise(openerLeavesFirst: true, check: check)
}
