import IdentifiedEquatable
import Cocoa
import TelegramCore

import SwiftSignalKit
import Postbox
import FoundationUtils

public struct InteractiveEmojiConfetti : Equatable {
    public let playAt: Int32
    public let value:Int32
    public init(playAt: Int32, value: Int32) {
        self.playAt = playAt
        self.value = value
    }
}

public struct InteractiveEmojiConfiguration : Equatable {
    public static var defaultValue: InteractiveEmojiConfiguration {
        return InteractiveEmojiConfiguration(emojis: [], confettiCompitable: [:])
    }
    
    public let emojis: [String]
    private let confettiCompitable: [String: InteractiveEmojiConfetti]
        
    fileprivate init(emojis: [String], confettiCompitable: [String: InteractiveEmojiConfetti]) {
        self.emojis = emojis.map { $0.withoutColorizer }
        self.confettiCompitable = confettiCompitable
    }
    
    public static func with(appConfiguration: AppConfiguration) -> InteractiveEmojiConfiguration {
        if let data = appConfiguration.data, let value = data["emojies_send_dice"] as? [String] {
            let dict:[String : Any]? = data["emojies_send_dice_success"] as? [String:Any]
            
            var confetti:[String: InteractiveEmojiConfetti] = [:]
            if let dict = dict {
                for (key, value) in dict {
                    if let data = value as? [String: Any], let frameStart = data["frame_start"] as? Double, let value = data["value"] as? Double {
                        confetti[key] = InteractiveEmojiConfetti(playAt: Int32(frameStart), value: Int32(value))
                    }
                }
            }
            return InteractiveEmojiConfiguration(emojis: value, confettiCompitable: confetti)
        } else {
            return .defaultValue
        }
    }
    
    public func playConfetti(_ emoji: String) -> InteractiveEmojiConfetti? {
        return confettiCompitable[emoji]
    }
}

public struct EmojiesSoundConfiguration : Equatable {
    
    public static var defaultValue: EmojiesSoundConfiguration {
        return EmojiesSoundConfiguration(sounds: [:])
    }
    
    public let sounds: [String: TelegramMediaFile]
    
    fileprivate init(sounds: [String: TelegramMediaFile]) {
        self.sounds = sounds
    }
    
    public static func with(appConfiguration: AppConfiguration) -> EmojiesSoundConfiguration {
        if let data = appConfiguration.data, let values = data["emojies_sounds"] as? [String: Any] {
            var sounds: [String: TelegramMediaFile] = [:]
            for (key, value) in values {
                if let file = soundFile(value) {
                    sounds[key] = file
                }
            }
            return EmojiesSoundConfiguration(sounds: sounds)
        } else {
            return .defaultValue
        }
    }
    
    public static func sound(for emoji: String, appConfiguration: AppConfiguration) -> TelegramMediaFile? {
        if let data = appConfiguration.data, let values = data["emojies_sounds"] as? [String: Any], let value = values[emoji] {
            return soundFile(value)
        } else {
            return nil
        }
    }
    
    private static func soundFile(_ value: Any) -> TelegramMediaFile? {
        if let dict = value as? [String: String], var fileReferenceString = dict["file_reference_base64"] {
            fileReferenceString = fileReferenceString.replacingOccurrences(of: "-", with: "+")
            fileReferenceString = fileReferenceString.replacingOccurrences(of: "_", with: "/")
            while fileReferenceString.count % 4 != 0 {
                fileReferenceString.append("=")
            }
            
            if let idString = dict["id"], let id = Int64(idString), let accessHashString = dict["access_hash"], let accessHash = Int64(accessHashString), let fileReference = Data(base64Encoded: fileReferenceString) {
                let resource = CloudDocumentMediaResource(datacenterId: 1, fileId: id, accessHash: accessHash, size: nil, fileReference: fileReference, fileName: nil)
                return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 0), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/ogg", size: nil, attributes: [], alternativeRepresentations: [])
            }
        }
        return nil
    }

    
}

public struct AnimatedEmojiIndex: ValueEquatable {
    public static let empty = AnimatedEmojiIndex(keys: [], hash: nil, version: 0)

    public let keys: Set<String>
    let hash: Int32?
    let version: Int

    init(keys: Set<String>, hash: Int32?, version: Int) {
        self.keys = keys
        self.hash = hash
        self.version = version
    }

    public var isEmpty: Bool {
        return keys.isEmpty
    }

    public func contains(_ emoji: String) -> Bool {
        return keys.contains(emoji.withoutColorizer)
    }

    public func isValueEqual(to rhs: AnimatedEmojiIndex) -> Bool {
        let lhs = self
        return lhs.version == rhs.version
    }
}

private let animatedEmojiIndexVersion = Atomic<Int>(value: 0)

private func animatedEmojiKey(_ item: StickerPackItem) -> String? {
    return item.getStringRepresentationsOfIndexKeys().first?.withoutColorizer
}

private func emojiStickerText(_ file: TelegramMediaFile) -> String? {
    for attr in file.attributes {
        if case let .Sticker(displayText, _, _) = attr {
            return displayText
        }
    }
    return nil
}

private func emojiEffectKey(_ item: StickerPackItem, file: TelegramMediaFile) -> String? {
    return (emojiStickerText(file) ?? item.getStringRepresentationsOfIndexKeys().first)?.withoutColorizer
}

private func localStickerPackItems(transaction: Transaction, collectionId: ItemCollectionId) -> [StickerPackItem]? {
    if transaction.getItemCollectionInfo(collectionId: collectionId) is StickerPackCollectionInfo {
        let items = transaction.getItemCollectionItems(collectionId: collectionId)
        if !items.isEmpty {
            return items.compactMap { $0 as? StickerPackItem }
        }
    }
    let entryId = ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedStickerPacks, key: CachedStickerPack.cacheKey(collectionId))
    if let cached = transaction.retrieveItemCacheEntry(id: entryId)?.get(CachedStickerPack.self), cached.info != nil {
        return cached.items
    }
    return nil
}

private func stickerPackSlice<T>(postbox: Postbox, engine: TelegramEngine, reference: StickerPackReference, collectionId: ItemCollectionId, extract: @escaping ([StickerPackItem]) -> T, empty: T) -> Signal<T, NoError> {
    return postbox.transaction { transaction -> T? in
        return localStickerPackItems(transaction: transaction, collectionId: collectionId).map(extract)
    }
    |> mapToSignal { local -> Signal<T, NoError> in
        if let local = local {
            return .single(local)
        }
        return engine.stickers.loadedStickerPack(reference: reference, forceActualized: false)
        |> filter { result in
            if case .fetching = result {
                return false
            }
            return true
        }
        |> take(1)
        |> map { result -> T in
            if case let .result(_, items, _) = result {
                return extract(items)
            }
            return empty
        }
    }
}

private let animatedEmojiCollectionId = ItemCollectionId(namespace: Namespaces.ItemCollection.CloudAnimatedEmoji, id: 0)
private let emojiEffectsCollectionId = ItemCollectionId(namespace: Namespaces.ItemCollection.CloudAnimatedEmojiAnimations, id: 0)

final class AnimatedEmojiStore {
    static var validationInterval: TimeInterval = 10 * 60

    private let lock = NSLock()
    private let clock: () -> TimeInterval
    private var current: AnimatedEmojiIndex?
    private var missing = Set<String>()
    private var generationValue = 0
    private var validatedAt: TimeInterval = 0
    private var isValidating = false
    private var isLoadingIndex = false
    private var isFetchingRemote = false

    let items: IdleItemCache<StickerPackItem>
    let index = ValuePromise<AnimatedEmojiIndex?>(nil, ignoreRepeated: true)
    let generation = ValuePromise<Int>(0, ignoreRepeated: true)
    let loadDisposable = MetaDisposable()
    let remoteDisposable = MetaDisposable()
    let validationDisposable = MetaDisposable()

    init(capacity: Int = 128, idleTimeout: TimeInterval = 10 * 60, clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.clock = clock
        self.items = IdleItemCache(capacity: capacity, idleTimeout: idleTimeout, clock: clock)
    }

    var currentIndex: AnimatedEmojiIndex? {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    func beginIndexLoad() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if current != nil || isLoadingIndex {
            return false
        }
        isLoadingIndex = true
        return true
    }

    func beginRemoteFetch() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if isFetchingRemote {
            return false
        }
        isFetchingRemote = true
        return true
    }

    func beginValidation() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard current != nil, !isValidating, clock() - validatedAt >= AnimatedEmojiStore.validationInterval else {
            return false
        }
        isValidating = true
        return true
    }

    func endValidation() {
        lock.lock()
        isValidating = false
        validatedAt = clock()
        lock.unlock()
    }

    func wanted(_ keys: Set<String>, in index: AnimatedEmojiIndex) -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        let excluded = current?.version == index.version ? missing : []
        return keys.filter { index.keys.contains($0) && !excluded.contains($0) }
    }

    func noteMissing(_ keys: Set<String>, version: Int) {
        if keys.isEmpty {
            return
        }
        lock.lock()
        if current?.version == version {
            missing.formUnion(keys)
        }
        lock.unlock()
    }

    @discardableResult
    func publish(keys: Set<String>, hash: Int32?) -> AnimatedEmojiIndex {
        lock.lock()
        isLoadingIndex = false
        validatedAt = clock()
        if let current = current, current.hash == hash, current.keys.count == keys.count, (hash != nil || current.keys == keys) {
            lock.unlock()
            return current
        }
        let changed = current != nil
        let index = keys.isEmpty && hash == nil ? AnimatedEmojiIndex.empty : AnimatedEmojiIndex(keys: keys, hash: hash, version: animatedEmojiIndexVersion.modify { $0 + 1 })
        current = index
        missing.removeAll()
        if changed {
            generationValue += 1
        }
        let generation = generationValue
        lock.unlock()
        if changed {
            items.removeAll()
        }
        self.index.set(index)
        if changed {
            self.generation.set(generation)
        }
        return index
    }

    func dispose() {
        loadDisposable.dispose()
        remoteDisposable.dispose()
        validationDisposable.dispose()
        items.removeAll()
    }
}

private final class DiceCacheState {
    let animatedEmoji = AnimatedEmojiStore()
    let diceEmojis = Promise<Set<String>>()
    let emojiFiles = IdleItemCache<[EmojiFile]>(capacity: 32, idleTimeout: 120)
    let emojiFilesUpdated = ValuePromise<Int>(0, ignoreRepeated: true)
    private let emojiFilesRevision = Atomic<Int>(value: 0)
    let isOpen = ValuePromise<Bool>(true, ignoreRepeated: true)
    let payloadCache = DicePayloadCache()
    let fetchDisposable = MetaDisposable()
    let emojiesSoundDisposable = MetaDisposable()

    func noteEmojiFilesUpdated() {
        emojiFilesUpdated.set(emojiFilesRevision.modify { $0 + 1 })
    }

    func dispose() {
        fetchDisposable.dispose()
        emojiesSoundDisposable.dispose()
        payloadCache.removeAll()
        animatedEmoji.dispose()
        emojiFiles.removeAll()
    }
}

private func sameEmojiFiles(_ lhs: [EmojiFile], _ rhs: [EmojiFile]) -> Bool {
    if lhs.count != rhs.count {
        return false
    }
    for (left, right) in zip(lhs, rhs) {
        if left.0 != right.0 || left.1.resource.id != right.1.resource.id {
            return false
        }
    }
    return true
}

private let diceCacheApplicationIsActive = Atomic<Bool>(value: true)

open class DiceCache {
    private let postbox: Postbox
    private let engine: TelegramEngine
    private let holder: IdleReleaseHolder<DiceCacheState>
    private var activityObservers: [NSObjectProtocol] = []
    private let releasedWhileIdle: Atomic<Bool>

    open var animatedEmojiIndex: Signal<AnimatedEmojiIndex, NoError> {
        holder.touch()
        return retained(whenClosed: .never()) { [weak self] state in
            self?.ensureAnimatedEmojiIndex(state)
            self?.validateAnimatedEmojiIfNeeded(state)
            return state.animatedEmoji.index.get()
            |> filter { $0 != nil }
            |> map { $0! }
        }
    }

    open var animatedEmojiPackGeneration: Signal<Int, NoError> {
        holder.touch()
        return retained(whenClosed: .never()) { [weak self] state in
            self?.validateAnimatedEmojiIfNeeded(state)
            return state.animatedEmoji.generation.get()
        }
    }

    open func animatedEmojies(forMessageKeys keys: Set<String>) -> Signal<[String: StickerPackItem], NoError> {
        if keys.isEmpty {
            return .single([:])
        }
        return retained(whenClosed: .single([:])) { [weak self] state in
            guard let self = self else {
                return .single([:])
            }
            return self.animatedEmojies(state: state, keys: keys)
        }
    }

    open func animatedEmojies(for emojis: Set<String>) -> Signal<[String: StickerPackItem], NoError> {
        holder.touch()
        let keys = Set(emojis.map { $0.withoutColorizer })
        return retained(whenClosed: .single([:])) { [weak self] state in
            return state.animatedEmoji.generation.get()
            |> mapToSignal { _ -> Signal<[String: StickerPackItem], NoError> in
                guard let self = self else {
                    return .single([:])
                }
                if keys.isEmpty {
                    self.ensureAnimatedEmojiIndex(state)
                    return .single([:])
                }
                return self.animatedEmojies(state: state, keys: keys)
            }
        }
    }

    open func animatedEmojies(for emojis: Set<String>, in index: AnimatedEmojiIndex) -> Signal<[String: StickerPackItem], NoError> {
        if emojis.isEmpty || index.isEmpty {
            return .single([:])
        }
        let keys = Set(emojis.map { $0.withoutColorizer })
        return retained(whenClosed: .single([:])) { [weak self] state in
            guard let self = self else {
                return .single([:])
            }
            return self.resolveAnimatedEmojies(state: state, keys: keys, index: index)
        }
    }

    public func animatedEmojies(matchingVariantsOf emojis: Set<String>) -> Signal<[String: StickerPackItem], NoError> {
        return animatedEmojiIndex
        |> filter { !$0.isEmpty }
        |> take(1)
        |> mapToSignal { index -> Signal<[String: StickerPackItem], NoError> in
            var keys: [String: String] = [:]
            for emoji in emojis {
                if let key = Self.matchingAnimatedEmojiKey(emoji, in: index.keys) {
                    keys[emoji] = key
                }
            }
            if keys.isEmpty {
                return .single([:])
            }
            return self.animatedEmojies(for: Set(keys.values), in: index)
            |> map { items -> [String: StickerPackItem] in
                var result: [String: StickerPackItem] = [:]
                for (emoji, key) in keys {
                    if let item = items[key] {
                        result[emoji] = item
                    }
                }
                return result
            }
        }
    }

    static func matchingAnimatedEmojiKey(_ emoji: String, in keys: Set<String>) -> String? {
        func normalized(_ emoji: String) -> String {
            String(String.UnicodeScalarView(emoji.unicodeScalars.filter { $0.value != 0xFE0F && $0.value != 0xFE0E }))
        }
        if keys.contains(emoji) {
            return emoji
        }
        let key = normalized(emoji)
        if keys.contains(key) {
            return key
        }
        return keys.first(where: { normalized($0) == key })
    }

    open var animatedEmojies: Signal<[String: StickerPackItem], NoError> {
        return stickerPackSlice(postbox: postbox, engine: engine, reference: .animatedEmoji, collectionId: animatedEmojiCollectionId, extract: { items -> [String: StickerPackItem] in
            var result: [String: StickerPackItem] = [:]
            for item in items {
                if let key = animatedEmojiKey(item) {
                    result[key] = item
                }
            }
            return result
        }, empty: [:])
    }

    private func animatedEmojies(state: DiceCacheState, keys: Set<String>) -> Signal<[String: StickerPackItem], NoError> {
        validateAnimatedEmojiIfNeeded(state)
        if let index = state.animatedEmoji.currentIndex {
            return resolveAnimatedEmojies(state: state, keys: keys, index: index)
        }
        return readAnimatedEmojies(state: state, wanted: keys)
    }

    private func resolveAnimatedEmojies(state: DiceCacheState, keys: Set<String>, index: AnimatedEmojiIndex) -> Signal<[String: StickerPackItem], NoError> {
        let store = state.animatedEmoji
        let wanted = store.wanted(keys, in: index)
        if wanted.isEmpty {
            return .single([:])
        }
        let cached = store.items.values(forKeys: wanted)
        if cached.count == wanted.count {
            return .single(cached)
        }
        let missing = wanted.filter { cached[$0] == nil }
        return readAnimatedEmojies(state: state, wanted: missing)
        |> map { found -> [String: StickerPackItem] in
            return cached.merging(found, uniquingKeysWith: { _, rhs in rhs })
        }
    }

    private func readAnimatedEmojies(state: DiceCacheState, wanted: Set<String>) -> Signal<[String: StickerPackItem], NoError> {
        let store = state.animatedEmoji
        return postbox.transaction { transaction -> StickerPackRead? in
            return readStickerPack(transaction: transaction, collectionId: animatedEmojiCollectionId, wanted: wanted)
        }
        |> map { [weak self] read -> [String: StickerPackItem] in
            guard let read = read else {
                if store.currentIndex == nil {
                    store.publish(keys: [], hash: nil)
                }
                self?.fetchRemoteAnimatedEmoji(state)
                return [:]
            }
            let index = store.publish(keys: read.keys, hash: read.hash)
            store.items.set(read.items)
            let notFound = wanted.filter { read.items[$0] == nil }
            store.noteMissing(Set(notFound), version: index.version)
            return read.items
        }
    }

    private func ensureAnimatedEmojiIndex(_ state: DiceCacheState) {
        let store = state.animatedEmoji
        guard store.beginIndexLoad() else {
            return
        }
        store.loadDisposable.set(readAnimatedEmojies(state: state, wanted: []).start())
    }

    private func fetchRemoteAnimatedEmoji(_ state: DiceCacheState) {
        let store = state.animatedEmoji
        guard store.beginRemoteFetch() else {
            return
        }
        let postbox = self.postbox
        store.remoteDisposable.set((engine.stickers.loadedStickerPack(reference: .animatedEmoji, forceActualized: false)
        |> mapToSignal { result -> Signal<Void, NoError> in
            guard case let .result(_, items, _) = result else {
                return .complete()
            }
            return postbox.transaction { transaction -> StickerPackRead? in
                return readStickerPack(transaction: transaction, collectionId: animatedEmojiCollectionId, wanted: [])
            }
            |> map { read -> Void in
                if let read = read {
                    store.publish(keys: read.keys, hash: read.hash)
                } else {
                    store.publish(keys: Set(items.compactMap(animatedEmojiKey)), hash: nil)
                }
            }
        }).start())
    }

    private func validateAnimatedEmojiIfNeeded(_ state: DiceCacheState) {
        let store = state.animatedEmoji
        guard store.beginValidation() else {
            return
        }
        let hash = store.currentIndex?.hash
        store.validationDisposable.set((postbox.transaction { transaction -> StickerPackRead? in
            if let hash = hash, readStickerPackHash(transaction: transaction, collectionId: animatedEmojiCollectionId) == hash {
                return nil
            }
            return readStickerPack(transaction: transaction, collectionId: animatedEmojiCollectionId, wanted: [])
        }).start(next: { read in
            if let read = read {
                store.publish(keys: read.keys, hash: read.hash)
            }
            store.endValidation()
        }))
    }

    open func emojies_reactions(_ limit: Int) -> Signal<ItemCollectionsView, NoError> {
        return postbox.itemCollectionsView(orderedItemListCollectionIds: [Namespaces.OrderedItemList.CloudRecentReactions, Namespaces.OrderedItemList.CloudTopReactions, Namespaces.OrderedItemList.CloudDefaultTagReactions], namespaces: [Namespaces.ItemCollection.CloudEmojiPacks], aroundIndex: nil, count: limit)
    }

    open func emojies_reactions_small(_ limit: Int) -> Signal<ItemCollectionsView, NoError> {
        return postbox.itemCollectionsView(orderedItemListCollectionIds: [Namespaces.OrderedItemList.CloudRecentReactions, Namespaces.OrderedItemList.CloudTopReactions, Namespaces.OrderedItemList.CloudDefaultTagReactions], namespaces: [Namespaces.ItemCollection.CloudEmojiPacks], aroundIndex: nil, count: limit)
    }

    open var top_reactions: Signal<ItemCollectionsView, NoError> {
        return postbox.itemCollectionsView(orderedItemListCollectionIds: [Namespaces.OrderedItemList.CloudRecentReactions, Namespaces.OrderedItemList.CloudTopReactions, Namespaces.OrderedItemList.CloudDefaultTagReactions], namespaces: [Namespaces.ItemCollection.CloudEmojiPacks], aroundIndex: nil, count: 100)
    }

    open var availableMessageEffects: Signal<AvailableMessageEffects?, NoError> {
        return engine.stickers.availableMessageEffects()
    }


    open var emojies_status: Signal<ItemCollectionsView, NoError> {
        return postbox.itemCollectionsView(orderedItemListCollectionIds: [Namespaces.OrderedItemList.CloudFeaturedStatusEmoji, Namespaces.OrderedItemList.CloudRecentStatusEmoji, Namespaces.OrderedItemList.CloudUniqueStarGifts], namespaces: [Namespaces.ItemCollection.CloudEmojiPacks], aroundIndex: nil, count: 8000)
    }

    open var emojies_status_small: Signal<ItemCollectionsView, NoError> {
        return postbox.itemCollectionsView(orderedItemListCollectionIds: [Namespaces.OrderedItemList.CloudFeaturedStatusEmoji, Namespaces.OrderedItemList.CloudRecentStatusEmoji, Namespaces.OrderedItemList.CloudUniqueStarGifts], namespaces: [Namespaces.ItemCollection.CloudEmojiPacks], aroundIndex: nil, count: 2000)
    }

    open var emojies: Signal<ItemCollectionsView, NoError> {
        return postbox.itemCollectionsView(orderedItemListCollectionIds: [], namespaces: [Namespaces.ItemCollection.CloudEmojiPacks], aroundIndex: nil, count: 8000)
    }

    public init(postbox: Postbox, engine: TelegramEngine) {
        self.postbox = postbox
        self.engine = engine
        let actualized = Atomic<Bool>(value: false)
        let releasedWhileIdle = Atomic<Bool>(value: false)
        self.releasedWhileIdle = releasedWhileIdle
        self.holder = IdleReleaseHolder(idleTimeout: 5 * 60, canRelease: {
            return !diceCacheApplicationIsActive.with { $0 }
        }, load: {
            return DiceCache.load(postbox: postbox, engine: engine, actualize: !actualized.swap(true))
        }, release: { state in
            _ = releasedWhileIdle.swap(true)
            resourcesQueue.async {
                state.dispose()
            }
        })
        if Thread.isMainThread {
            _ = diceCacheApplicationIsActive.swap(NSApp.isActive)
        } else {
            DispatchQueue.main.async {
                _ = diceCacheApplicationIsActive.swap(NSApp.isActive)
            }
        }
        let center = NotificationCenter.default
        self.activityObservers = [
            center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: nil, using: { [weak self] _ in
                _ = diceCacheApplicationIsActive.swap(false)
                self?.holder.restartIdleWindow()
            }),
            center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: nil, using: { [weak self] _ in
                _ = diceCacheApplicationIsActive.swap(true)
                self?.prewarm()
            })
        ]
    }

    private func prewarm() {
        if releasedWhileIdle.swap(false), !holder.isClosed, !holder.isLoaded {
            holder.touch()
        }
    }

    private var isCleanedUp: Bool {
        return holder.isClosed
    }

    private func retained<T>(whenClosed: Signal<T, NoError>, _ body: @escaping (DiceCacheState) -> Signal<T, NoError>) -> Signal<T, NoError> {
        return Signal { [weak self] subscriber in
            guard let holder = self?.holder, let state = holder.acquire() else {
                return whenClosed.start(next: subscriber.putNext, completed: subscriber.putCompletion)
            }
            let disposable = body(state).start(next: subscriber.putNext, completed: subscriber.putCompletion)
            return ActionDisposable { [weak holder] in
                disposable.dispose()
                holder?.relinquish()
            }
        }
    }

    private static func load(postbox: Postbox, engine: TelegramEngine, actualize: Bool) -> DiceCacheState {
        let state = DiceCacheState()

        let availablePacks = postbox.preferencesView(keys: [PreferencesKeys.appConfiguration]) |> map { view in
            return view.values[PreferencesKeys.appConfiguration]?.get(AppConfiguration.self) ?? .defaultValue
        } |> map {
            return InteractiveEmojiConfiguration.with(appConfiguration: $0)
        } |> distinctUntilChanged


        let emojiesSound = postbox.preferencesView(keys: [PreferencesKeys.appConfiguration]) |> map { view in
            return view.values[PreferencesKeys.appConfiguration]?.get(AppConfiguration.self) ?? AppConfiguration.defaultValue
        } |> map { value -> EmojiesSoundConfiguration in
            return EmojiesSoundConfiguration.with(appConfiguration: value)
        } |> distinctUntilChanged |> mapToSignal { value -> Signal<Never, NoError> in
            let list = value.sounds.map { fetchedMediaResource(mediaBox: postbox.mediaBox, userLocation: .other, userContentType: .other, reference: MediaResourceReference.standalone(resource: $0.value.resource )) }
            let signals = combineLatest(list)

            return signals |> ignoreValues |> `catch` { _ -> Signal<Never, NoError> in return .complete() }
        }

        state.emojiesSoundDisposable.set(emojiesSound.start())

        let diceEmojis = availablePacks |> map { config -> [String] in
            var emojies = config.emojis
            if emojies.isEmpty {
                emojies.insert("🎲", at: 0)
            }
            return emojies
        }
        state.diceEmojis.set(diceEmojis |> map { Set($0.map { $0.withoutColorizer }) })

        let emojiFiles = state.emojiFiles
        let noteEmojiFilesUpdated: () -> Void = { [weak state] in
            state?.noteEmojiFilesUpdated()
        }
        let fetchFiles: ([TelegramMediaFile]) -> Signal<Never, NoError> = { files in
            if files.isEmpty {
                return .complete()
            }
            let signals = files.map { file -> Signal<FetchResourceSourceType, FetchResourceError> in
                return fetchedMediaResource(mediaBox: postbox.mediaBox, userLocation: .other, userContentType: .other, reference: emojiResourceReference(file))
            }
            return combineLatest(signals) |> ignoreValues |> `catch` { _ -> Signal<Never, NoError> in return .complete() }
        }

        let dicePrefetch = diceEmojis |> mapToSignal { emojies -> Signal<Never, NoError> in
            let signals = emojies.map { emoji -> Signal<Never, NoError> in
                let key = emoji.withoutColorizer
                return engine.stickers.loadedStickerPack(reference: .dice(emoji), forceActualized: actualize)
                |> mapToSignal { result -> Signal<Never, NoError> in
                    guard case let .result(_, items, _) = result else {
                        return .complete()
                    }
                    let files = items.map { item -> EmojiFile in
                        let file = item.file._parse()
                        return ((emojiStickerText(file) ?? item.getStringRepresentationsOfIndexKeys().first ?? key).withoutColorizer, file)
                    }
                    emojiFiles.set(["d:" + key: files])
                    noteEmojiFilesUpdated()
                    return fetchFiles(files.map { $0.1 })
                }
            }
            return combineLatest(signals.map { $0 |> map { _ -> Void in } |> then(.single(Void())) }) |> ignoreValues
        }

        let effectsResults = Atomic<Int>(value: 0)
        let effectsPrefetch = engine.stickers.loadedStickerPack(reference: .animatedEmojiAnimations, forceActualized: actualize)
        |> mapToSignal { result -> Signal<Never, NoError> in
            guard case let .result(_, items, _) = result else {
                return .complete()
            }
            if effectsResults.modify({ $0 + 1 }) > 1 {
                emojiFiles.removeAll(where: { $0.hasPrefix("e:") })
                noteEmojiFilesUpdated()
            }
            return fetchFiles(items.map { $0.file._parse() })
        }

        state.fetchDisposable.set(combineLatest(dicePrefetch |> map { _ -> Void in } |> then(.single(Void())), effectsPrefetch |> map { _ -> Void in } |> then(.single(Void()))).start())

        return state
    }

    open func animationEffect(for emoji: String) -> Signal<[(String, Data?, TelegramMediaFile)], NoError> {
        holder.touch()
        return payloadData(effects: true, emoji: emoji, synchronous: false)
    }

    open func interactiveSymbolData(baseSymbol: String, synchronous: Bool) -> Signal<[(String, Data?, TelegramMediaFile)], NoError> {
        holder.touch()
        return payloadData(effects: false, emoji: baseSymbol, synchronous: synchronous)
    }

    private func emojiFiles(state: DiceCacheState, effects: Bool, key: String) -> Signal<[EmojiFile], NoError> {
        let cacheKey = (effects ? "e:" : "d:") + key
        if let cached = state.emojiFiles.value(forKey: cacheKey) {
            return .single(cached)
        }
        let cache = state.emojiFiles
        let generation = cache.currentGeneration
        let postbox = self.postbox
        let engine = self.engine
        if effects {
            return stickerPackSlice(postbox: postbox, engine: engine, reference: .animatedEmojiAnimations, collectionId: emojiEffectsCollectionId, extract: { items -> [EmojiFile] in
                var files: [EmojiFile] = []
                for item in items {
                    let file = item.file._parse()
                    if let emoji = emojiEffectKey(item, file: file), emoji == key {
                        files.append((emoji, file))
                    }
                }
                return files
            }, empty: [])
            |> map { files -> [EmojiFile] in
                cache.set([cacheKey: files], ifGeneration: generation)
                return files
            }
        }
        return state.diceEmojis.get()
        |> take(1)
        |> mapToSignal { emojies -> Signal<[EmojiFile], NoError> in
            guard emojies.contains(key) else {
                return .single([])
            }
            return engine.stickers.loadedStickerPack(reference: .dice(key), forceActualized: false)
            |> filter { result in
                if case .fetching = result {
                    return false
                }
                return true
            }
            |> take(1)
            |> map { result -> [EmojiFile] in
                guard case let .result(_, items, _) = result else {
                    return []
                }
                let files = items.map { item -> EmojiFile in
                    let file = item.file._parse()
                    return ((emojiStickerText(file) ?? item.getStringRepresentationsOfIndexKeys().first ?? key).withoutColorizer, file)
                }
                cache.set([cacheKey: files], ifGeneration: generation)
                return files
            }
        }
    }

    private func liveEmojiFiles(state: DiceCacheState, effects: Bool, key: String) -> Signal<[EmojiFile], NoError> {
        return state.emojiFilesUpdated.get()
        |> mapToSignal { [weak self] _ -> Signal<[EmojiFile], NoError> in
            guard let self = self else {
                return .complete()
            }
            return self.emojiFiles(state: state, effects: effects, key: key)
        }
        |> distinctUntilChanged(isEqual: sameEmojiFiles)
    }

    private func payloadData(effects: Bool, emoji: String, synchronous: Bool) -> Signal<[EmojiPayloadData], NoError> {
        let mediaBox = postbox.mediaBox
        let key = emoji.withoutColorizer
        return retained(whenClosed: .complete()) { [weak self] state in
            guard let strongSelf = self else {
                return .complete()
            }
            let cache = state.payloadCache
            let live = combineLatest(strongSelf.liveEmojiFiles(state: state, effects: effects, key: key), state.isOpen.get()) |> deliverOnResourceQueue |> mapToSignal { [weak self] files, isOpen -> Signal<[EmojiPayloadData], NoError> in
                guard isOpen, let self = self, !self.isCleanedUp else {
                    return .complete()
                }
                return emojiPayloadData(files: files, mediaBox: mediaBox, cache: cache, queue: resourcesQueue)
            } |> runOn(resourcesQueue)
            if !synchronous {
                return live
            }
            return Signal { subscriber in
                var pending: [EmojiPayloadData]?
                if let self = self, !self.isCleanedUp {
                    let files = state.emojiFiles.value(forKey: (effects ? "e:" : "d:") + key)
                    pending = cachedEmojiPayloadData(files: files ?? [], cache: cache)
                }
                if let pending = pending {
                    subscriber.putNext(pending)
                }
                return live.start(next: { values in
                    if let initial = pending {
                        pending = nil
                        if sameEmojiPayloadData(initial, values) {
                            return
                        }
                    }
                    subscriber.putNext(values)
                }, completed: subscriber.putCompletion)
            }
        }
    }

    open func cleanup() {
        for observer in activityObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        activityObservers = []
        let state = holder.close()
        resourcesQueue.sync {
            if let state = state {
                state.isOpen.set(false)
                state.fetchDisposable.dispose()
                state.payloadCache.removeAll()
                state.animatedEmoji.dispose()
                state.emojiFiles.removeAll()
                state.emojiesSoundDisposable.dispose()
            }
        }
    }

    deinit {
       cleanup()
    }
}
