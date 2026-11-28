import AppKit
import SwiftSignalKit

private func testPublicCatalogsAndCleanup() {
    let tracker = PayloadTracker()
    let box = MediaBox()
    let engine = TelegramEngine()
    let dice = (0..<21).map { index -> StickerPackItem in
        let id = "dice-\(index)"
        box.resources[id] = ResourceFixture(count: 256 * 1024, byte: UInt8(index), available: true, tracker: tracker)
        return StickerPackItem(file: TelegramMediaFile(id: id), symbol: String(index))
    }
    let effects = (0..<4).map { index -> StickerPackItem in
        let id = "effect-\(index)"
        box.resources[id] = ResourceFixture(count: 64 * 1024, byte: UInt8(index), available: index != 3, tracker: tracker)
        return StickerPackItem(file: TelegramMediaFile(id: id), symbol: "❤️")
    }
    engine.stickers.packs[.dice("🎲")] = .single(.result(0, dice, false))
    engine.stickers.packs[.animatedEmojiAnimations] = .single(.result(0, effects, false))
    engine.stickers.packs[.animatedEmoji] = .single(.result(0, [effects[0]], false))
    var owner: DiceCache? = DiceCache(postbox: Postbox(mediaBox: box), engine: engine)
    weak var ownerReference: DiceCache?
    ownerReference = owner
    var lastIndex: AnimatedEmojiIndex?
    let metadataSubscription = owner!.animatedEmojiIndex.start(next: { index in
        lastIndex = index
    })
    precondition(lastIndex?.keys == ["❤"])
    resourcesQueue.sync {
        precondition(box.resources.values.allSatisfy { $0.reads == 0 && $0.fetches == 1 })
        precondition(tracker.bytes == 0)
    }

    var diceEmissions = 0
    let diceSubscription = owner!.interactiveSymbolData(baseSymbol: "🎲", synchronous: true).start(next: { values in
        diceEmissions += 1
        precondition(values.map { $0.0 } == (0..<21).map(String.init))
        precondition(values.allSatisfy { $0.1?.count == 256 * 1024 })
        for (index, value) in values.enumerated() {
            precondition(value.1?.first == UInt8(index))
        }
    })
    resourcesQueue.sync {
        precondition(diceEmissions == 1)
        precondition(box.resources["effect-0"]!.reads == 0)
        precondition(tracker.bytes <= 4 * 1024 * 1024)
    }

    var effectEmissions = 0
    let effectSubscription = owner!.animationEffect(for: "❤️").start(next: { values in
        effectEmissions += 1
        precondition(values.count == 4)
        precondition(values.prefix(3).allSatisfy { $0.1?.count == 64 * 1024 })
        precondition(values[3].1 == nil)
    })
    resourcesQueue.sync {
        precondition(effectEmissions == 1)
        precondition(box.resources["effect-3"]!.activeFetches > 0)
    }
    owner!.cleanup()
    resourcesQueue.sync {
        precondition(diceEmissions == 1 && effectEmissions == 1)
        precondition(box.resources.values.allSatisfy { $0.activeFetches == 0 && $0.subscribers.isEmpty })
        precondition(tracker.bytes == 0)
        box.complete("effect-3")
        precondition(effectEmissions == 1)
    }
    owner = nil
    precondition(ownerReference == nil)
    metadataSubscription.dispose()
    diceSubscription.dispose()
    effectSubscription.dispose()
    print("PASS: full DiceCache catalogs warm with zero reads; public dice/effect delivery, order, cleanup silence, fetch cancellation and owner release")
}

private func testSynchronousWarmDelivery() {
    let tracker = PayloadTracker()
    let box = MediaBox()
    let engine = TelegramEngine()
    let slots = (0..<21).map { index -> StickerPackItem in
        let id = "slot-\(index)"
        box.resources[id] = ResourceFixture(count: 32 * 1024, byte: UInt8(index), available: true, tracker: tracker)
        return StickerPackItem(file: TelegramMediaFile(id: id), symbol: String(index))
    }
    engine.stickers.packs[.dice("🎲")] = .single(.result(0, slots, false))
    let owner = DiceCache(postbox: Postbox(mediaBox: box), engine: engine)
    let warm = owner.interactiveSymbolData(baseSymbol: "🎲", synchronous: false).start()
    resourcesQueue.sync {}
    warm.dispose()

    var emissions = 0
    let subscription = owner.interactiveSymbolData(baseSymbol: "🎲", synchronous: true).start(next: { values in
        emissions += 1
        precondition(values.map { $0.0 } == (0..<21).map(String.init))
        precondition(values.allSatisfy { $0.1?.count == 32 * 1024 })
    })
    precondition(emissions == 1)
    resourcesQueue.sync {
        precondition(emissions == 1)
    }
    subscription.dispose()

    var asyncEmissions = 0
    let asyncSubscription = owner.interactiveSymbolData(baseSymbol: "🎲", synchronous: false).start(next: { _ in
        asyncEmissions += 1
    })
    resourcesQueue.sync {
        precondition(asyncEmissions == 1)
    }
    asyncSubscription.dispose()

    owner.cleanup()
    var cleanedEmissions = 0
    let cleaned = owner.interactiveSymbolData(baseSymbol: "🎲", synchronous: true).start(next: { _ in
        cleanedEmissions += 1
    })
    resourcesQueue.sync {
        precondition(cleanedEmissions == 0)
    }
    cleaned.dispose()
    print("PASS: synchronous subscribers get a warm pack once on the calling thread; nothing after cleanup")
}

private func animojiItems(_ count: Int, prefix: String = "animoji") -> ([String], [StickerPackItem]) {
    let symbols = (0..<count).map { index -> String in
        String(UnicodeScalar(0x1F300 + index)!) + (index % 3 == 0 ? "\u{FE0F}" : "")
    }
    let items = symbols.enumerated().map { index, symbol in
        StickerPackItem(file: TelegramMediaFile(id: "\(prefix)-\(index)"), symbol: symbol)
    }
    return (symbols, items)
}

private let animojiCollection = ItemCollectionId(namespace: Namespaces.ItemCollection.CloudAnimatedEmoji, id: 0)

private func fileId(_ item: StickerPackItem?) -> String? {
    return item?.file.resource.id.stringRepresentation
}

private func testAnimatedEmojiFirstOpenIsOneRead() {
    let postbox = Postbox(mediaBox: MediaBox())
    let engine = TelegramEngine()
    let (symbols, items) = animojiItems(760)
    postbox.localPacks[animojiCollection] = items
    postbox.localHashes[animojiCollection] = 7
    engine.stickers.packs[.animatedEmoji] = .single(.fetching)
    let owner = DiceCache(postbox: postbox, engine: engine)

    var generations: [Int] = []
    let generation = owner.animatedEmojiPackGeneration.start(next: { generations.append($0) })
    precondition(generations == [0])
    precondition(postbox.packReads == 0)

    var first: [String: StickerPackItem] = [:]
    _ = owner.animatedEmojies(forMessageKeys: [symbols[0].withoutColorizer, symbols[1], "x", "hi🙂"]).start(next: { first = $0 })
    precondition(postbox.packReads == 1)
    precondition(first.count == 2)
    precondition(fileId(first[symbols[0].withoutColorizer]) == "animoji-0")
    precondition(fileId(first[symbols[1]]) == "animoji-1")

    var index: AnimatedEmojiIndex?
    let indexSubscription = owner.animatedEmojiIndex.start(next: { index = $0 })
    precondition(index?.keys.count == 760)
    precondition(postbox.packReads == 1)

    var second: [String: StickerPackItem] = [:]
    _ = owner.animatedEmojies(forMessageKeys: [symbols[1], symbols[0].withoutColorizer, "x"]).start(next: { second = $0 })
    precondition(second.count == 2)
    precondition(postbox.packReads == 1)

    var keyed: [String: StickerPackItem] = [:]
    _ = owner.animatedEmojies(for: [symbols[2]]).start(next: { keyed = $0 })
    precondition(keyed.count == 1 && postbox.packReads == 2)
    _ = owner.animatedEmojies(for: [symbols[2]], in: index!).start(next: { keyed = $0 })
    precondition(keyed.count == 1 && postbox.packReads == 2)

    var many: [String: StickerPackItem] = [:]
    _ = owner.animatedEmojies(forMessageKeys: Set(symbols.prefix(128).map { $0.withoutColorizer })).start(next: { many = $0 })
    precondition(many.count == 128 && postbox.packReads == 3)
    _ = owner.animatedEmojies(forMessageKeys: Set(symbols.prefix(128).map { $0.withoutColorizer })).start(next: { many = $0 })
    precondition(many.count == 128 && postbox.packReads == 3)

    var full: [String: StickerPackItem] = [:]
    _ = owner.animatedEmojies.start(next: { full = $0 })
    precondition(full.count == 760)
    precondition(generations == [0])

    indexSubscription.dispose()
    generation.dispose()
    owner.cleanup()
    print("PASS: first chat open reads the pack once (index + items), later lookups and 128 cached items read nothing, unknown keys skip Postbox")
}

private func testAnimatedEmojiStaleIndexAndNegativeCache() {
    let postbox = Postbox(mediaBox: MediaBox())
    let engine = TelegramEngine()
    let (symbols, items) = animojiItems(100)
    postbox.localPacks[animojiCollection] = items
    postbox.localHashes[animojiCollection] = 1
    let owner = DiceCache(postbox: postbox, engine: engine)
    var generations: [Int] = []
    let generation = owner.animatedEmojiPackGeneration.start(next: { generations.append($0) })

    var index: AnimatedEmojiIndex?
    let indexSubscription = owner.animatedEmojiIndex.start(next: { index = $0 })
    precondition(index?.keys.count == 100 && postbox.packReads == 1)

    postbox.withheldItems = [symbols[5].withoutColorizer]
    var result: [String: StickerPackItem]?
    _ = owner.animatedEmojies(forMessageKeys: [symbols[5].withoutColorizer]).start(next: { result = $0 })
    precondition(result?.isEmpty == true && postbox.packReads == 2)
    _ = owner.animatedEmojies(forMessageKeys: [symbols[5].withoutColorizer]).start(next: { result = $0 })
    precondition(result?.isEmpty == true && postbox.packReads == 2)
    postbox.withheldItems = []

    postbox.localPacks[animojiCollection] = Array(items.dropFirst(10))
    postbox.localHashes[animojiCollection] = 2
    _ = owner.animatedEmojies(forMessageKeys: [symbols[4]]).start(next: { result = $0 })
    precondition(result?.isEmpty == true && postbox.packReads == 3)
    precondition(generations == [0, 1])
    precondition(index?.keys.count == 90)
    _ = owner.animatedEmojies(forMessageKeys: [symbols[4]]).start(next: { result = $0 })
    precondition(postbox.packReads == 3)

    let (added, addedItems) = animojiItems(110, prefix: "v3")
    postbox.localPacks[animojiCollection] = addedItems
    postbox.localHashes[animojiCollection] = 3
    let interval = AnimatedEmojiStore.validationInterval
    AnimatedEmojiStore.validationInterval = 0
    let hashReads = postbox.hashReads
    let second = owner.animatedEmojiPackGeneration.start()
    precondition(postbox.hashReads == hashReads + 1)
    precondition(generations == [0, 1, 2])
    precondition(index?.keys.count == 110)
    _ = owner.animatedEmojies(forMessageKeys: [added[104]]).start(next: { result = $0 })
    precondition(fileId(result?[added[104]]) == "v3-104")
    let readsBefore = postbox.packReads
    let third = owner.animatedEmojiPackGeneration.start()
    precondition(postbox.packReads == readsBefore)
    precondition(generations == [0, 1, 2])
    AnimatedEmojiStore.validationInterval = interval

    third.dispose()
    second.dispose()
    indexSubscription.dispose()
    generation.dispose()
    owner.cleanup()
    print("PASS: a key the pack lacks is read once, a changed pack rebuilds the index (generation bump) from a lookup or from the hash check, an unchanged hash costs no pack read")
}

private func testAnimatedEmojiRemotePlaceholder() {
    let postbox = Postbox(mediaBox: MediaBox())
    let engine = TelegramEngine()
    let remote = Promise<LoadedStickerPack>()
    remote.set(.single(.fetching))
    engine.stickers.packs[.animatedEmoji] = remote.get()
    let owner = DiceCache(postbox: postbox, engine: engine)
    var generations: [Int] = []
    let generation = owner.animatedEmojiPackGeneration.start(next: { generations.append($0) })
    var result: [String: StickerPackItem]?
    _ = owner.animatedEmojies(forMessageKeys: ["🎉"]).start(next: { result = $0 })
    precondition(result?.isEmpty == true)
    var index: AnimatedEmojiIndex?
    let indexSubscription = owner.animatedEmojiIndex.start(next: { index = $0 })
    precondition(index == .empty)

    let (_, items) = animojiItems(5)
    remote.set(.single(.result(0, items, false)))
    precondition(index?.keys.count == 5)
    precondition(generations == [0, 1])
    indexSubscription.dispose()
    generation.dispose()
    owner.cleanup()
    print("PASS: without a stored pack the index is empty at once and the fetched pack bumps the generation")
}

private func testDiceAndEffectFilesStayLive() {
    let tracker = PayloadTracker()
    let box = MediaBox()
    let engine = TelegramEngine()
    func dice(_ prefix: String) -> [StickerPackItem] {
        return (0..<6).map { index -> StickerPackItem in
            let id = "\(prefix)-\(index)"
            box.resources[id] = ResourceFixture(count: 1024, byte: UInt8(index), available: true, tracker: tracker)
            return StickerPackItem(file: TelegramMediaFile(id: id), symbol: String(index))
        }
    }
    func effects(_ prefix: String) -> [StickerPackItem] {
        return (0..<2).map { index -> StickerPackItem in
            let id = "\(prefix)-\(index)"
            box.resources[id] = ResourceFixture(count: 1024, byte: UInt8(index), available: true, tracker: tracker)
            return StickerPackItem(file: TelegramMediaFile(id: id), symbol: "❤️")
        }
    }
    let dicePack = Promise<LoadedStickerPack>()
    dicePack.set(.single(.result(0, dice("dice-a"), false)))
    let effectsPack = Promise<LoadedStickerPack>()
    effectsPack.set(.single(.result(0, effects("effect-a"), false)))
    engine.stickers.packs[.dice("🎲")] = dicePack.get()
    engine.stickers.packs[.animatedEmojiAnimations] = effectsPack.get()
    let owner = DiceCache(postbox: Postbox(mediaBox: box), engine: engine)

    var diceIds: [[String]] = []
    let diceSubscription = owner.interactiveSymbolData(baseSymbol: "🎲", synchronous: false).start(next: { values in
        diceIds.append(values.map { $0.2.resource.id.stringRepresentation })
    })
    var effectIds: [[String]] = []
    let effectSubscription = owner.animationEffect(for: "❤️").start(next: { values in
        effectIds.append(values.map { $0.2.resource.id.stringRepresentation })
    })
    resourcesQueue.sync {}
    precondition(diceIds.last?.first == "dice-a-0")
    precondition(effectIds.last == ["effect-a-0", "effect-a-1"])
    let diceCount = diceIds.count
    let effectCount = effectIds.count

    dicePack.set(.single(.result(0, dice("dice-b"), false)))
    effectsPack.set(.single(.result(0, effects("effect-b"), false)))
    resourcesQueue.sync {}
    resourcesQueue.sync {}
    precondition(diceIds.count == diceCount + 1 && diceIds.last?.first == "dice-b-0")
    precondition(effectIds.count == effectCount + 1 && effectIds.last == ["effect-b-0", "effect-b-1"])

    diceSubscription.dispose()
    effectSubscription.dispose()
    owner.cleanup()
    print("PASS: live dice and effect subscribers get an updated pack mid-session, once")
}

_ = NSApplication.shared
testPublicCatalogsAndCleanup()
testSynchronousWarmDelivery()
testAnimatedEmojiFirstOpenIsOneRead()
testAnimatedEmojiStaleIndexAndNegativeCache()
testAnimatedEmojiRemotePlaceholder()
testDiceAndEffectFilesStayLive()
