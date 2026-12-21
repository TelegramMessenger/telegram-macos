import TelegramTheme
import FoundationUtils
import InputView
import TelegramUtils
import Foundation
import SwiftSignalKit
import TelegramCore
import Postbox
import LoomAppKit; import Colors; import ColorEquality
import AppKit
import LottiePlayer
import TelegramMediaResources
#if SHARE
import InlineStickersShare
#else
#endif

public enum InlineStickerResourceState {
    private final class Store {
        let lock = NSLock()
        var complete: [MediaResourceId: Bool] = [:]
    }

    private static let store = Store()
    private static let capacity = 4096

    public static func isComplete(_ id: MediaResourceId) -> Bool? {
        store.lock.lock()
        defer { store.lock.unlock() }
        return store.complete[id]
    }

    public static func note(_ id: MediaResourceId, complete: Bool) {
        store.lock.lock()
        defer { store.lock.unlock() }
        if store.complete[id] == nil, store.complete.count >= capacity {
            store.complete.removeAll(keepingCapacity: true)
        }
        store.complete[id] = complete
    }

    private static let queue = DispatchQueue(label: "InlineStickerResourceState", qos: .utility)

    public static func prepare(_ resource: MediaResource, mediaBox: MediaBox) {
        guard isComplete(resource.id) != true else { return }
        if Thread.isMainThread {
            queue.async {
                note(resource.id, complete: mediaBox.completedResourceStoragePath(resource) != nil)
            }
        } else {
            note(resource.id, complete: mediaBox.completedResourceStoragePath(resource) != nil)
        }
    }
}

private final class MultiTargetAnimationContext {
    private var context: AnimationPlayerContext!
    private var handlers:[Int: Handlers] = [:]
    struct Handlers {
        let displayFrame:(CGImage?)->Void
        let updateState:(LottiePlayerState)->Void
    }

    init(_ animation: LottieAnimation, handlers: Handlers, token: inout Int) {

        token = self.add(handlers)

        let handlers:()->[Int: Handlers] = { [weak self] in
            return self?.handlers ?? [:]
        }

        self.context = .init(animation, displayFrame: { frame, loop in
            let image = frame.image
            lottieDispatchMain {
                for (_, target) in handlers() {
                    target.displayFrame(image)
                }
            }

        }, release: {}, updateState: { state in
            lottieDispatchMain {
                for (_, target) in handlers() {
                    target.updateState(state)
                }
            }
        })
    }

    func add(_ handlers: Handlers) -> Int {
        let token = Int.random(in: 0..<Int.max)
        self.handlers[token] = handlers
        return token
    }
    func remove(_ token: Int) -> Bool {
        self.handlers.removeValue(forKey: token)
        return self.handlers.isEmpty
    }

    func playAgain() {
        self.context.playAgain()
    }
}



#if DEBUG
public enum InlineStickerPlayerCounters {
    public static var created = 0
    public static var destroyed = 0
}
#endif

private final class MultiTargetContextCache {

    struct Key : Hashable {
        let key: LottieAnimationEntryKey
        let unique: Int
    }

    private static var cache: [Key : MultiTargetAnimationContext] = [:]

    #if DEBUG
    static var count: Int { cache.count }
    #endif


    static func create(_ animation: LottieAnimation, key: Key, displayFrame: @escaping(CGImage?)->Void, updateState: @escaping(LottiePlayerState)->Void) -> Int {

        assert(Thread.isMainThread)

        let handlers: MultiTargetAnimationContext.Handlers = .init(displayFrame: displayFrame, updateState: updateState)

        if let context = cache[key] {
            return context.add(handlers)
        }
        var token: Int = 0
        #if DEBUG
        InlineStickerPlayerCounters.created &+= 1
        #endif
        let context = MultiTargetAnimationContext(animation, handlers: handlers, token: &token)

        cache[key] = context

        return token
    }

    static func exists(_ key: Key) -> Bool {
        return cache[key] != nil
    }
    static func find(_ key: Key) -> MultiTargetAnimationContext? {
        return cache[key]
    }

    static func remove(_ token: Int, for key: Key) {
        assert(Thread.isMainThread)
        let context = self.cache[key]
        if let context = context {
            let isEmpty = context.remove(token)
            if isEmpty {
                #if DEBUG
                InlineStickerPlayerCounters.destroyed &+= 1
                #endif
                self.cache.removeValue(forKey: key)
            }
        }
    }
}

public final class InlineStickerItemLayer : SimpleLayer {

    public override init(layer: Any) {
        let layer = layer as! InlineStickerItemLayer
        self.aspectFilled = layer.aspectFilled
        self.fitContents = layer.fitContents
        self.account = layer.account
        self.playPolicy = layer.playPolicy
        self.getColors = layer.getColors
        self.textColor = layer.textColor
        self.shimmerColor = layer.shimmerColor
        self.fileId = layer.fileId
        self.size = layer.size
        self.ignorePreview = layer.ignorePreview
        self.synchronyous = layer.synchronyous
        self.color = nil
        self.isSelected = layer.isSelected
        self.uniqueStarAnimation = layer.uniqueStarAnimation
        self.didReceiveFileResolutionResult = layer.hasFileResolutionResult
        super.init(layer: layer)
    }

    public struct Key: Hashable {
        public var id: Int64
        public var index: Int
        public var color: NSColor? = nil
        public init(id: Int64, index: Int, color: NSColor? = nil) {
            self.id = id
            self.index = index
            self.color = color
        }
    }
    private let account: Account?
    private var infoDisposable: Disposable?

    public weak var superview: NSView?

    private let fetchDisposable = MetaDisposable()
    private let resourceDisposable = MetaDisposable()
    private let shimmerDataDisposable = MetaDisposable()
    private var previewDisposable: Disposable?
    private let delayDisposable = MetaDisposable()
    
    public enum FetchMode {
        case always
        case whileVisible
    }
    
    private var fetchMode: FetchMode = .always
    private var visibleFetchFile: FileMediaReference?
    private var visibleFetchResource: MediaResourceReference?
    public var isVisibleForFetching: Bool = false {
        didSet {
            if oldValue != self.isVisibleForFetching {
                self.updateVisibleFetch()
            }
        }
    }
    
    private func updateVisibleFetch() {
        guard self.fetchMode == .whileVisible else {
            return
        }
        if self.isVisibleForFetching, let account = self.account, let file = self.visibleFetchFile, let resource = self.visibleFetchResource {
            self.fetchDisposable.set(fetchedMediaResource(mediaBox: account.postbox.mediaBox, userLocation: file.userLocation, userContentType: file.userContentType, reference: resource).start())
        } else {
            self.fetchDisposable.set(nil)
        }
    }


    public private(set) var file: TelegramMediaFile? {
        didSet {
            self.didReceiveFileResolutionResult = true
            self.fileDidUpdate?(file)
        }
    }
    private var didReceiveFileResolutionResult = false
    public var hasFileResolutionResult: Bool {
        return didReceiveFileResolutionResult || file != nil
    }
    public let fileId: Int64

    public var fileDidUpdate:((TelegramMediaFile?)->Void)?

    private var preview: CGImage? {
        didSet {
            #if DEBUG
            if InlineStickerStats.enabled, oldValue !== preview {
                InlineStickerStats.previewBytes += InlineStickerStats.bytes(preview) - InlineStickerStats.bytes(oldValue)
            }
            #endif
        }
    }
    #if DEBUG
    private var countedLive = false
    #endif

    private func showPlaceholder(file: TelegramMediaFile, size: NSSize, aspectSize: NSSize, dimensionSize: NSSize) {
        let data = !TelegramUtilsHooks.shared.isLite(.animations) ? file.immediateThumbnailData : nil
        let blankCornerRadius = data == nil ? shimmerColor.blankCornerRadius : nil
        let shimmerSize = aspectSize
        let foregroundColor = shimmerColor.color.withAlphaComponent(0.2)
        let shimmeringColor = shimmerColor.color.withAlphaComponent(0.35)

        let origin = size.bounds.focus(shimmerSize).origin
        if shimmerSize.width <= StickerSilhouetteShimmer.maxWidth {
            let current: StickerSilhouetteShimmer
            if let placeholder = self.shimmer as? StickerSilhouetteShimmer {
                current = placeholder
            } else {
                self.shimmer?.remove()
                current = StickerSilhouetteShimmer()
                self.shimmer = current
            }
            current.update(foregroundColor: foregroundColor, shimmeringColor: shimmeringColor, data: data, size: shimmerSize, imageSize: dimensionSize, blankCornerRadius: blankCornerRadius)
            current.place(in: self, at: origin)
        } else {
            let current: StickerShimmer
            if let placeholder = self.shimmer as? StickerShimmer {
                current = placeholder
            } else {
                self.shimmer?.remove()
                current = StickerShimmer()
                self.shimmer = current
            }
            current.update(backgroundColor: nil, foregroundColor: foregroundColor, shimmeringColor: shimmeringColor, data: data, size: shimmerSize, imageSize: dimensionSize, cornerRadius: blankCornerRadius.map { min($0, shimmerSize.width / 2, shimmerSize.height / 2) })
            current.updateAbsoluteRect(size.bounds, within: shimmerSize)
            current.place(in: self, at: origin)
        }
    }

    private var shimmer: StickerPlaceholder?

    public var showsPlaceholder: Bool {
        return self.shimmer != nil
    }

    private func removePlaceholder() {
        shimmer?.fadeOut()
        shimmer = nil
    }

    private let aspectFilled: Bool
    private let fitContents: Bool
    public var contentDidUpdate:((CGImage)->Void)? = nil

    public override var contents: Any? {
        didSet {
            if let image = contents {
                self.contentDidUpdate?(image as! CGImage)
            }
        }
    }

    private var getColors:((TelegramMediaFile)->[LottieColor])?

    public struct Shimmer {
        public let color: NSColor
        public let blankCornerRadius: CGFloat?
        public init(color:NSColor = NSColor(0x748391), circle _: Bool, blankCornerRadius: CGFloat? = nil) {
            self.color = color
            self.blankCornerRadius = blankCornerRadius
        }
    }
    private let shimmerColor: Shimmer
    public let textColor: NSColor
    public let size: NSSize
    public let synchronyous: Bool
    public let color: NSColor?
    public let isSelected: Bool
    public let uniqueStarAnimation: NSColor?

    public init(account: Account, inlinePacksContext: InlineStickersContext?, emoji: TextInputTextCustomEmojiAttribute, size: NSSize, playPolicy: LottiePlayPolicy = .loop, checkStatus: Bool = false, aspectFilled: Bool = false, getColors:((TelegramMediaFile)->[LottieColor])? = nil, shimmerColor: Shimmer = Shimmer(circle: false), textColor: NSColor = theme.colors.accent, ignorePreview: Bool = false, synchronyous: Bool = false, isSelected: Bool = false, uniqueStarAnimation: NSColor? = nil, fitContents: Bool = false, contentDidUpdate:((CGImage)->Void)? = nil) {
        self.aspectFilled = aspectFilled
        self.fitContents = fitContents
        self.account = account
        self.playPolicy = playPolicy
        self.getColors = getColors
        self.textColor = textColor
        self.uniqueStarAnimation = uniqueStarAnimation
        self.shimmerColor = shimmerColor
        self.fileId = emoji.fileId
        self.size = size
        self.color = emoji.color
        self.ignorePreview = ignorePreview
        self.isSelected = isSelected
        self.synchronyous = synchronyous
        self.contentDidUpdate = contentDidUpdate
        super.init()
        self.frame = size.bounds
        self.initialize()

        let signal: Signal<TelegramMediaFile?, NoError>
        if let file = emoji.file {
            signal = .single(file)
        } else {
            if let inlinePacksContext = inlinePacksContext {
                signal = inlinePacksContext.load(fileId: emoji.fileId, checkStatus: checkStatus)
                |> deliverOnMainQueue
            } else {
                signal = TelegramEngine(account: account).stickers.resolveInlineStickers(fileIds: [emoji.fileId])
                |> map { $0.values.first }
                |> deliverOnMainQueue
            }
        }

        self.infoDisposable = signal.start(next: { [weak self] file in
            self?.file = file
            self?.updateSize(size: size, sync: self?.synchronyous == true)
        })
    }

    public init(account: Account, file: TelegramMediaFile, size: NSSize, playPolicy: LottiePlayPolicy = .loop, aspectFilled: Bool = false, getColors:((TelegramMediaFile)->[LottieColor])? = nil, shimmerColor: Shimmer = Shimmer(circle: false), textColor: NSColor = theme.colors.accent, ignorePreview: Bool = false, synchronyous: Bool = false, isSelected: Bool = false, uniqueStarAnimation: NSColor? = nil, contentDidUpdate:((CGImage)->Void)? = nil, fetchMode: FetchMode = .always) {
        self.aspectFilled = aspectFilled
        self.fitContents = false
        self.account = account
        self.playPolicy = playPolicy
        self.getColors = getColors
        self.textColor = textColor
        self.shimmerColor = shimmerColor
        self.fileId = file.fileId.id
        self.size = size
        self.ignorePreview = ignorePreview
        self.synchronyous = synchronyous
        self.color = nil
        self.isSelected = isSelected
        self.uniqueStarAnimation = uniqueStarAnimation
        self.contentDidUpdate = contentDidUpdate
        super.init()
        self.fetchMode = fetchMode
        self.frame = size.bounds
        self.initialize()
        self.file = file
        self.updateSize(size: size, sync: synchronyous)

    }

    public convenience init(account: Account, inlinePacksContext: InlineStickersContext?, emoji: TextInputTextCustomEmojiAttribute, size: NSSize, playPolicy: LottiePlayPolicy = .loop, tint: CGColor) {
        self.init(account: account, inlinePacksContext: inlinePacksContext, emoji: emoji, size: size, playPolicy: playPolicy, textColor: NSColor(cgColor: tint) ?? theme.colors.accent)
    }

    public convenience init(account: Account, inlinePacksContext: InlineStickersContext?, tintedEmoji file: TelegramMediaFile, size: NSSize, playPolicy: LottiePlayPolicy = .loop, tint: CGColor, contentDidUpdate: ((CGImage) -> Void)? = nil) {
        let color = NSColor(cgColor: tint) ?? theme.colors.accent
        self.init(account: account, inlinePacksContext: inlinePacksContext, emoji: .init(fileId: file.fileId.id, file: file, emoji: clown, color: color), size: size, playPolicy: playPolicy, textColor: color, contentDidUpdate: contentDidUpdate)
    }

    public convenience init(account: Account, file: TelegramMediaFile, size: NSSize, playPolicy: LottiePlayPolicy = .loop, tint: CGColor, uniqueStarTint: CGColor? = nil, fetchMode: FetchMode = .always) {
        self.init(account: account, file: file, size: size, playPolicy: playPolicy, textColor: NSColor(cgColor: tint) ?? theme.colors.accent, uniqueStarAnimation: uniqueStarTint.flatMap(NSColor.init(cgColor:)), fetchMode: fetchMode)
    }

    init(testPlayPolicy: LottiePlayPolicy, size: NSSize, ignorePreview: Bool = false) {
        self.aspectFilled = false
        self.fitContents = false
        self.account = nil
        self.playPolicy = testPlayPolicy
        self.getColors = nil
        self.textColor = .black
        self.shimmerColor = Shimmer(circle: false)
        self.fileId = 1
        self.size = size
        self.ignorePreview = ignorePreview
        self.synchronyous = false
        self.color = nil
        self.isSelected = false
        self.uniqueStarAnimation = nil
        self.contentDidUpdate = nil
        super.init()
        self.frame = size.bounds
        self.contentsGravity = .center
        self.masksToBounds = false
        self.contentsScale = System.backingScale
    }

    var testPreview: CGImage? {
        get { preview }
        set { preview = newValue }
    }

    var testHasAnimation: Bool {
        return animation != nil
    }

    var testHasContextToken: Bool {
        return contextToken != nil
    }

    #if DEBUG
    static var testCachedContextCount: Int {
        return MultiTargetContextCache.count
    }
    #endif

    func testSetAnimation(_ animation: LottieAnimation?, force: Bool = false) {
        self.set(animation, force: force)
    }

    func testUpdateState(_ state: LottiePlayerState) {
        self.updateState(state)
    }

    func testHandleWindowDetachedFrame() {
        self.stopPlaybackPreservingAnimation()
    }


    private func initialize() {
        #if DEBUG
        if InlineStickerStats.enabled {
            countedLive = true
            InlineStickerStats.live += 1
        }
        #endif
        if playPolicy != .loop {
            unique = Int(arc4random64())
        }
        let textColor = self.textColor
        let color = self.color
        if self.getColors == nil {
            self.getColors = { file in
                var colors: [LottieColor] = []
                if isDefaultStatusesPackId(file.emojiReference) {
                    colors.removeAll()
                    colors.append(.init(keyPath: "", color: theme.colors.accent))
                }
                if file.paintToText {
                    colors.removeAll()
                    colors.append(.init(keyPath: "", color: textColor))
                }
                if let color {
                    colors.removeAll()
                    colors.append(.init(keyPath: "", color: color))
                }
                return colors
            }
        }
        self.contentsGravity = fitContents ? .resizeAspect : .center
        self.masksToBounds = false
        self.isOpaque = true
        self.contentsScale = System.backingScale
    }

    public override var masksToBounds: Bool {
        set {

        }
        get {
            return false
        }
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var animation: LottieAnimation?
    private var sourceAnimation: LottieAnimation?
    public private(set) var playerState: LottiePlayerState? {
        didSet {
            if let value = playerState {
                self.triggerNextState?(value)
                self.triggerNextState = nil

                if let triggerOnState = triggerOnState, value == triggerOnState.0 {
                    triggerOnState.1(value)
                    self.triggerOnState = nil
                }
            }
        }
    }
    private let playPolicy: LottiePlayPolicy

    public var triggerNextState: ((LottiePlayerState)->Void)? = nil
    public var triggerOnState: (LottiePlayerState, (LottiePlayerState)->Void)? = nil


    private var unique: Int = 0
    public var stopped: Bool = false
    public var ignorePreview: Bool = false

    public func resumeIfNeeded() {
        guard self.isPlayable == true, self.contextToken == nil, self.playerState == .stoped, let sourceAnimation = self.sourceAnimation else {
            return
        }
        self.set(sourceAnimation.withUpdatedPolicy(self.playPolicy), force: true)
    }

    public var isPlayable: Bool? = nil {
        didSet {
            if oldValue != isPlayable {
                self.set(self.animation?.withUpdatedPolicy(self.playPolicy))
            }
        }
    }

    public func playAgain() {
        if let key = self.contextToken, let context = MultiTargetContextCache.find(key.1) {
            context.playAgain()
        } else if self.releasedAfterFinish, let source = self.sourceAnimation {
            self.stopped = false
            self.set(source.withUpdatedPolicy(self.playPolicy), force: true)
        } else if let source = self.sourceAnimation {
            self.set(source.withUpdatedPolicy(.onceEnd), force: true)
        }
    }

    public var noDelayBeforeplay = false

    private var contextToken: (Int, MultiTargetContextCache.Key)? {
        didSet {
            #if DEBUG
            if InlineStickerStats.enabled, (oldValue == nil) != (contextToken == nil) {
                InlineStickerStats.playing += contextToken == nil ? -1 : 1
            }
            #endif
        }
    }
    private var releasedAfterFinish: Bool = false
    private func stopPlaybackPreservingAnimation() {
        if let contextToken = contextToken {
            MultiTargetContextCache.remove(contextToken.0, for: contextToken.1)
        }
        self.contextToken = nil
        self.updateState(.stoped)
        self.delayDisposable.set(nil)
    }

    private func set(_ animation: LottieAnimation?, force: Bool = false) {
        self.releasedAfterFinish = false
        self.animation = animation
        if let animation = animation {
            self.sourceAnimation = animation
        }
        if let animation = animation, let isPlayable = self.isPlayable, isPlayable, !stopped {
            weak let layer: InlineStickerItemLayer? = self
            let key: MultiTargetContextCache.Key = .init(key: animation.key, unique: unique)

            delayDisposable.set((Signal<NoValue, NoError>.complete() |> delay(MultiTargetContextCache.exists(key) || force || noDelayBeforeplay ? 0 : 0.1, queue: .mainQueue())).start(completed: { [weak self] in
                guard let self else {
                    return
                }
                if let previous = self.contextToken {
                    MultiTargetContextCache.remove(previous.0, for: previous.1)
                    self.contextToken = nil
                }
                self.contextToken = (MultiTargetContextCache.create(animation, key: key, displayFrame: { image in
                    #if DEBUG
                    let statsStart = InlineStickerStats.enabled ? CACurrentMediaTime() : 0
                    defer { if InlineStickerStats.enabled { InlineStickerStats.frame(CACurrentMediaTime() - statsStart) } }
                    #endif
                    layer?.contents = image
                    if layer?.superview?.window == nil {
                        DispatchQueue.main.async { [weak layer] in
                            layer?.stopPlaybackPreservingAnimation()
                        }
                    }
                }, updateState: { [weak self] state in
                    self?.updateState(state)
                }), key)
            }))
        } else {
            self.stopPlaybackPreservingAnimation()
        }
    }

    private func updateState(_ state: LottiePlayerState) {
        self.playerState = state

        let holdsFinalFrame: Bool
        switch self.playPolicy {
        case .onceEnd, .toEnd, .onceToFrame:
            holdsFinalFrame = true
        default:
            holdsFinalFrame = false
        }
        if state != .playing, !(state == .finished && holdsFinalFrame), let preview = self.preview, !ignorePreview {
            self.contents = preview
        }
        if state == .playing {
            self.removePlaceholder()
        } else if state == .finished, case .playCount = self.playPolicy {
            stopped = true
        }
        if state == .finished, self.playPolicy != .loop, let contextToken = self.contextToken {
            MultiTargetContextCache.remove(contextToken.0, for: contextToken.1)
            self.contextToken = nil
            self.releasedAfterFinish = true
        }
    }

    public override var contentsScale: CGFloat {
        didSet { if oldValue != contentsScale, file != nil { updateSize(size: size, sync: synchronyous) } }
    }

    public func updateSize(size: NSSize, sync: Bool) {

        shimmerDataDisposable.set(nil)

        if let file = self.file, let account = self.account {
            let scale = contentsScale
            let synchronyous = self.synchronyous
            let playPolicy = self.playPolicy

            let aspectSize: NSSize
            let dimensionSize: NSSize
            if aspectFilled {
                aspectSize = file.dimensions?.size.aspectFilled(size) ?? size
            } else {
                aspectSize = file.dimensions?.size.aspectFitted(size) ?? size
            }
            dimensionSize = file.dimensions?.size ?? size
            let pack = file.stickerReference ?? file.emojiReference
            let reference = pack.map { FileMediaReference.stickerPack(stickerPack: $0, media: file) } ?? .standalone(media: file)
            let mediaResource: MediaResourceReference
            if let pack, file.resource is CloudStickerPackThumbnailMediaResource {
                mediaResource = .stickerPackThumbnail(stickerPack: pack, resource: file.resource)
            } else {
                mediaResource = reference.resourceReference(file.resource)
            }

            let data: Signal<MediaResourceData, NoError>
            if let resource = file.resource as? LocalBundleResource {
                data = LocalBundleResources.data(name: resource.name, ext: resource.ext) |> runOn(resourcesQueue)
            } else {
                data = account.postbox.mediaBox.resourceData(file.resource, attemptSynchronously: sync)
            }
            if file.isAnimatedSticker || file.isVideoSticker || (file.isCustomEmoji && (file.isSticker || file.isVideo)), playPolicy != .framesCount(1) {
                self.resourceDisposable.set((data |> map { resourceData -> Data? in
                    if resourceData.complete {
                        if file.isWebm {
                            return resourceData.storagePath.data(using: .utf8)!
                        } else if let data = resourceData.read() {
                            return data
                        }
                    }
                    return nil
                } |> deliverOnMainQueue).start(next: { [weak self] data in
                    if let data = data {
                        let backing = Int(exactly: scale) ?? 1
                        let rasterSize = CGFloat(backing) == scale ? aspectSize : CGSize(width: ceil(aspectSize.width * scale), height: ceil(aspectSize.height * scale))
                        let colors = self?.getColors?(file) ?? []
                        let cache: ASCachePurpose = colors.isEmpty ? .temporaryLZ4(.effect) : .none
                        let type: LottieAnimationType = file.isWebm ? .webm : file.mimeType == "image/webp" ? .webp : .lottie
                        self?.set(LottieAnimation(compressed: data, key: LottieAnimationEntryKey(key: .media(file.id), size: rasterSize, backingScale: backing, colors: colors), type: type, cachePurpose: cache, playPolicy: playPolicy, maximumFps: 30, colors: colors, runOnQueue: synchronyous ? .mainQueue() : lottieStateQueue))

                    } else {
                        self?.set(nil)
                    }
                }))
            } else {
                self.resourceDisposable.set(nil)
            }

            if file.mimeType == "bundle/jpeg", let resource = file.resource as? LocalBundleResource {
                let image = TelegramVectorIcons.named(resource.name)?.precomposed(self.isSelected ? textColor : resource.color, scale: scale)
                self.contents = image

                contentsGravity = resource.resize || fitContents ? .resizeAspect : .center
            } else {
                contentsGravity = fitContents || (!aspectFilled && contents != nil) ? .resizeAspect : .center
                let emptyColor = getColors?(file).first.map { TransformImageEmptyColor.fill($0.color) }
                let arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: aspectSize, boundingSize: size, emptyColor: emptyColor, scale: scale)


                let signal: Signal<ImageDataTransformation, NoError>

                let fetched = self.fetchMode == .always
                switch file.mimeType {
                case "image/webp":
                    signal = chatMessageSticker(postbox: account.postbox, file: reference, small: aspectSize.width <= 5, scale: scale, fetched: fetched)
                case "bundle/topic":
                    if let resource = file.resource as? ForumTopicIconResource {
                        signal = TelegramUtilsHooks.shared.topicImage!(resource.title, resource.bgColors, resource.strokeColors)
                    } else {
                        signal = .complete()
                    }
                default:
                    signal = chatMessageAnimatedSticker(postbox: account.postbox, file: reference, small: aspectSize.width <= 5, scale: scale, size: aspectSize, fetched: fetched, thumbAtFrame: 0, isVideo: file.fileName == "webm-preview" || file.isVideoSticker)
                }
                if self.fetchMode == .whileVisible && file.mimeType != "bundle/topic" {
                    self.visibleFetchFile = reference
                    let resource = chatMessageStickerResource(file: file, small: aspectSize.width <= 5)
                    self.visibleFetchResource = resource.id == file.resource.id ? mediaResource : reference.resourceReference(resource)
                    self.updateVisibleFetch()
                }

                var result: TransformImageResult?
                _ = cachedMedia(media: file, arguments: arguments, scale: scale).start(next: { result = $0 })
                if playerState != .playing, let image = result?.image {
                    contents = image
                    preview = image
                }

                let ignore: Bool = file.mimeType.hasPrefix("bundle") || file.resource is LocalBundleResource

                if self.preview == nil, self.playerState != .playing, !ignore {
                    let resourceId = mediaResource.resource.id
                    let known = InlineStickerResourceState.isComplete(resourceId)
                    let shownSynchronously = known == false
                    if shownSynchronously {
                        self.showPlaceholder(file: file, size: size, aspectSize: aspectSize, dimensionSize: dimensionSize)
                    }
                    if known == true {
                        self.removePlaceholder()
                    } else {
                        let dataSignal = account.postbox.mediaBox.resourceData(mediaResource.resource)
                        |> map { $0.complete }
                        |> take(1)
                        |> deliverOnMainQueue

                        shimmerDataDisposable.set(dataSignal.start(next: { [weak self] completed in
                            InlineStickerResourceState.note(resourceId, complete: completed)
                            guard let self else {
                                return
                            }
                            if !completed, self.preview == nil, self.playerState != .playing {
                                if !shownSynchronously {
                                    self.showPlaceholder(file: file, size: size, aspectSize: aspectSize, dimensionSize: dimensionSize)
                                }
                            } else {
                                self.removePlaceholder()
                            }
                        }))
                    }
                } else {
                    self.removePlaceholder()
                }

                previewDisposable?.dispose()

                if result == nil || result?.highQuality == false {
                    let result = signal |> map { data -> TransformImageResult in
                        if !data.data.fullSizeComplete && data.data.fullSizeData == nil && data.data.thumbnailData == nil {
                            return TransformImageResult(nil, false)
                        }
                        let context = data.execute(arguments, data.data)
                        let image = context?.displayImage(content: true)
                        return TransformImageResult(image, context?.isHighQuality ?? false)
                    } |> deliverOnMainQueue

                    previewDisposable = result.start(next: { [weak self] result in
                        if let image = result.image {
                            if self?.playerState != .playing {
                                self?.contents = image
                            }
                            self?.preview = image
                            self?.removePlaceholder()
                            cacheMedia(result, media: file, arguments: arguments, scale: scale)
                        }
                    })
                }
            }

        }
    }

    deinit {
        fetchDisposable.dispose()
        infoDisposable?.dispose()
        previewDisposable?.dispose()
        resourceDisposable.dispose()
        delayDisposable.dispose()
        shimmerDataDisposable.dispose()
        #if DEBUG
        if InlineStickerStats.enabled, contextToken != nil { InlineStickerStats.playing -= 1 }
        if InlineStickerStats.enabled, countedLive {
            InlineStickerStats.live -= 1
            InlineStickerStats.previewBytes -= InlineStickerStats.bytes(preview)
        }
        #endif
        if let contextToken = contextToken {
            if Thread.isMainThread {
                MultiTargetContextCache.remove(contextToken.0, for: contextToken.1)
            } else {
                DispatchQueue.main.async {
                    MultiTargetContextCache.remove(contextToken.0, for: contextToken.1)
                }
            }
        }
    }


}

#if DEBUG
enum InlineStickerStats {
    static let enabled = ProcessInfo.processInfo.environment["TG_LOOM_EMOJI_STATS"] == "1"
    static var playing = 0 {
        didSet { start() }
    }
    static var live = 0
    static var previewBytes = 0
    private static var frames = 0

    static func bytes(_ image: CGImage?) -> Int {
        guard let image else { return 0 }
        return image.bytesPerRow * image.height
    }
    private static var mainTime: CFTimeInterval = 0
    private static var timer: Foundation.Timer?

    static func frame(_ duration: CFTimeInterval) {
        frames += 1
        mainTime += duration
        start()
    }

    private static func start() {
        guard enabled, timer == nil else { return }
        let timer = Foundation.Timer(timeInterval: 1, repeats: true) { _ in
            NSLog("emoji stats: native=%@ layers=%ld playing=%ld shared players=%ld frames/s=%ld main ms/s=%.2f preview KB=%ld", ProcessInfo.processInfo.environment["TG_LOOM_NATIVE_EMOJI"] != "0" ? "on" : "off", live, playing, MultiTargetContextCache.count, frames, mainTime * 1000, previewBytes / 1024)
            frames = 0
            mainTime = 0
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}
#endif
