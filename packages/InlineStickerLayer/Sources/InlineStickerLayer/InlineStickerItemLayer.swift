import TelegramTheme
import FoundationUtils
import ChatInputText
import TelegramUtils
import Foundation
import SwiftSignalKit
import TelegramCore
import LoomApp; import LoomUI; import PlatformServices; import Colors
import LoomCore
import LottiePlayer
import TelegramMediaResources

public enum InlineStickerResourceState {
    private static let lock = NSLock()
    private static var states: [EngineRawMediaResourceId: Bool] = [:]

    public static func isComplete(_ id: EngineRawMediaResourceId) -> Bool? { lock.withLock { states[id] } }

    public static func note(_ id: EngineRawMediaResourceId, complete: Bool) {
        lock.withLock {
            if states[id] == nil, states.count >= 4096 { states.removeAll(keepingCapacity: true) }
            states[id] = complete
        }
    }

    private static let queue = DispatchQueue(label: "InlineStickerResourceState", qos: .utility)

    public static func prepare(_ resource: EngineRawMediaResource, engine: TelegramEngine) {
        guard isComplete(resource.id) != true else { return }
        let id = EngineMediaResource.Id(resource.id)
        if Thread.isMainThread {
            queue.async { note(resource.id, complete: engine.resources.completedResourceStoragePath(id: id) != nil) }
        } else {
            note(resource.id, complete: engine.resources.completedResourceStoragePath(id: id) != nil)
        }
    }
}

private final class MultiTargetAnimationContext {
    private var context: AnimationPlayerContext!
    private var handlers:[Int: Handlers] = [:]
    struct Handlers {
        let displayFrame:(LoomPixelImage?)->Void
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

}



private final class MultiTargetContextCache {

    struct Key : Hashable {
        let key: LottieAnimationEntryKey
        let unique: Int
    }

    private static var cache: [Key : MultiTargetAnimationContext] = [:]

    #if DEBUG
    static var count: Int { cache.count }
    #endif


    static func create(_ animation: LottieAnimation, key: Key, displayFrame: @escaping(LoomPixelImage?)->Void, updateState: @escaping(LottiePlayerState)->Void) -> Int {

        assert(Thread.isMainThread)

        let handlers: MultiTargetAnimationContext.Handlers = .init(displayFrame: displayFrame, updateState: updateState)

        if let context = cache[key] {
            return context.add(handlers)
        }
        var token: Int = 0
        let context = MultiTargetAnimationContext(animation, handlers: handlers, token: &token)

        cache[key] = context

        return token
    }

    static func find(_ key: Key) -> MultiTargetAnimationContext? {
        return cache[key]
    }

    static func remove(_ token: Int, for key: Key) {
        assert(Thread.isMainThread)
        guard let context = self.cache[key], context.remove(token) else { return }
        self.cache.removeValue(forKey: key)
    }
}

public final class InlineStickerItemLayer : SimpleLayer {

    public override init(layer: Any) {
        let layer = layer as! InlineStickerItemLayer
        self.account = layer.account
        self.playPolicy = layer.playPolicy
        self.textColor = layer.textColor
        self.size = layer.size
        super.init(layer: layer)
    }

    private let account: Account?
    private var infoDisposable: Disposable?

    public weak var superview: PlatformHost?

    private let fetchDisposable = MetaDisposable()
    private let resourceDisposable = MetaDisposable()
    private let shimmerDataDisposable = MetaDisposable()
    private var previewDisposable: Disposable?
    private let delayDisposable = MetaDisposable()
    
    private var file: TelegramMediaFile?

    var preview: LoomPixelImage?

    private func showPlaceholder(file: TelegramMediaFile, size: CGSize, shimmerSize: CGSize, dimensionSize: CGSize) {
        let data = !isLite(.animations) ? file.immediateThumbnailData : nil
        let small = shimmerSize.width <= 48
        if let shimmer, shimmer.silhouette != small {
            shimmer.remove()
            self.shimmer = nil
        }
        let current = shimmer ?? StickerShimmer(silhouette: small)
        shimmer = current
        current.update(foregroundColor: Self.shimmerColor.withAlphaComponent(0.2), shimmeringColor: Self.shimmerColor.withAlphaComponent(0.35),
                       data: data, size: shimmerSize, imageSize: dimensionSize, cornerRadius: nil)
        if !small { current.updateAbsoluteRect(size.bounds, within: shimmerSize) }
        current.place(in: self, at: size.bounds.focus(shimmerSize).origin)
    }

    private var shimmer: StickerShimmer?
    public var showsPlaceholder: Bool { shimmer != nil }

    private func removePlaceholder() {
        shimmer?.fadeOut()
        shimmer = nil
    }

    public var contentDidUpdate:((LoomPixelImage)->Void)? = nil

    public override var contents: Any? {
        didSet {
            if let image = contents {
                self.contentDidUpdate?(image as! LoomPixelImage)
            }
        }
    }

    private static let shimmerColor = PlatformColor(0x748391)
    private let textColor: PlatformColor
    private let size: CGSize

    private init(account: Account?, fileId: Int64, file: TelegramMediaFile?, size: CGSize, playPolicy: LottiePlayPolicy, textColor: PlatformColor) {
        self.account = account
        self.playPolicy = playPolicy
        self.textColor = textColor
        self.size = size
        super.init()
        self.frame = size.bounds
        if account != nil {
            self.initialize()
            if let file {
                self.file = file
                self.updateSize()
            }
        }
    }

    public convenience init(account: Account, inlinePacksContext: InlineStickersContext?, emoji: TextInputTextCustomEmojiAttribute, size: CGSize, playPolicy: LottiePlayPolicy = .loop) {
        self.init(account: account, fileId: emoji.fileId, file: emoji.file, size: size, playPolicy: playPolicy, textColor: theme.colors.accent)
        guard emoji.file == nil else { return }
        let signal = inlinePacksContext?.load(fileId: emoji.fileId)
            ?? (TelegramEngine(account: account).stickers.resolveInlineStickers(fileIds: [emoji.fileId]) |> map { $0.values.first })
        self.infoDisposable = (signal |> deliverOnMainQueue).start(next: { [weak self] file in
            self?.file = file
            self?.updateSize()
        })
    }

    public convenience init(account: Account, file: TelegramMediaFile, size: CGSize, playPolicy: LottiePlayPolicy = .loop, textColor: PlatformColor = theme.colors.accent) {
        self.init(account: account, fileId: file.fileId.id, file: file, size: size, playPolicy: playPolicy, textColor: textColor)
    }

    convenience init(testPlayPolicy: LottiePlayPolicy, size: CGSize) {
        self.init(account: nil, fileId: 1, file: nil, size: size, playPolicy: testPlayPolicy, textColor: .black)
        self.contentsGravity = .center
        self.masksToBounds = false
        self.contentsScale = System.backingScale
    }

    var testHasContextToken: Bool { contextToken != nil }

    #if DEBUG
    static var testCachedContextCount: Int {
        return MultiTargetContextCache.count
    }
    #endif

    private func initialize() {
        if playPolicy != .loop {
            unique = Int(arc4random64())
        }
        self.contentsGravity = .center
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

    var animation: LottieAnimation?
    private var playerState: LottiePlayerState? {
        didSet {
            if let value = playerState {
                if let triggerOnState = triggerOnState, value == triggerOnState.0 {
                    triggerOnState.1(value)
                    self.triggerOnState = nil
                }
            }
        }
    }
    private let playPolicy: LottiePlayPolicy

    public var triggerOnState: (LottiePlayerState, (LottiePlayerState)->Void)? = nil


    private var unique: Int = 0
    private var stopped: Bool = false

    public var isPlayable: Bool? = nil {
        didSet {
            if oldValue != isPlayable {
                self.set(self.animation?.withUpdatedPolicy(self.playPolicy))
            }
        }
    }

    private var contextToken: (Int, MultiTargetContextCache.Key)?
    func stopPlaybackPreservingAnimation() {
        if let contextToken = contextToken {
            MultiTargetContextCache.remove(contextToken.0, for: contextToken.1)
        }
        self.contextToken = nil
        self.updateState(.stoped)
        self.delayDisposable.set(nil)
    }

    func set(_ animation: LottieAnimation?, force: Bool = false) {
        self.animation = animation
        if let animation = animation, let isPlayable = self.isPlayable, isPlayable, !stopped {
            weak let layer: InlineStickerItemLayer? = self
            let key: MultiTargetContextCache.Key = .init(key: animation.key, unique: unique)

            delayDisposable.set((Signal<NoValue, NoError>.complete() |> delay(MultiTargetContextCache.find(key) != nil || force ? 0 : 0.1, queue: .mainQueue())).start(completed: { [weak self] in
                guard let self else {
                    return
                }
                if let previous = self.contextToken {
                    MultiTargetContextCache.remove(previous.0, for: previous.1)
                    self.contextToken = nil
                }
                self.contextToken = (MultiTargetContextCache.create(animation, key: key, displayFrame: { image in
                    layer?.contents = image
                    if layer?.superview?.hostWindow == nil {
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

    func updateState(_ state: LottiePlayerState) {
        self.playerState = state

        let holdsFinalFrame: Bool
        switch self.playPolicy {
        case .onceEnd, .toEnd, .onceToFrame:
            holdsFinalFrame = true
        default:
            holdsFinalFrame = false
        }
        if state != .playing, !(state == .finished && holdsFinalFrame), let preview = self.preview {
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
        }
    }

    public override var contentsScale: CGFloat {
        didSet { if oldValue != contentsScale, file != nil { updateSize() } }
    }

    private func updateSize() {

        shimmerDataDisposable.set(nil)

        if let file = self.file, let account = self.account {
            let scale = contentsScale
            let size = self.size
            let playPolicy = self.playPolicy

            let dimensions = file.dimensions?.size
            let dimensionSize = dimensions ?? size
            let aspectSize = dimensions.map { $0.aspectFitted(size) } ?? size
            let reference = file.packFileReference
            let mediaResource = reference.stickerResourceReference(file.resource)

            let engine = TelegramEngine(account: account)
            let data: Signal<EngineRawMediaResourceData, NoError>
            if let resource = file.resource as? LocalBundleResource {
                data = LocalBundleResources.data(name: resource.name, ext: resource.ext) |> runOn(resourcesQueue)
            } else {
                data = engine.resources.data(resource: EngineMediaResource(file.resource), attemptSynchronously: false) |> map(\.mediaResourceData)
            }
            if file.isAnimatedSticker || file.isVideoSticker || (file.isCustomEmoji && (file.isSticker || file.isVideo)), playPolicy != .framesCount(1) {
                self.resourceDisposable.set((data |> map { resourceData -> Data? in
                    guard resourceData.complete else { return nil }
                    return file.isWebm ? resourceData.storagePath.data(using: .utf8)! : resourceData.read()
                } |> deliverOnMainQueue).start(next: { [weak self] data in
                    if let data = data {
                        let backing = Int(exactly: scale) ?? 1
                        let rasterSize = CGFloat(backing) == scale ? aspectSize : CGSize(width: ceil(aspectSize.width * scale), height: ceil(aspectSize.height * scale))
                        let colors = self.map { inlineStickerColors(for: file, textColor: $0.textColor) } ?? []
                        let cache: ASCachePurpose = colors.isEmpty ? .temporaryLZ4(.effect) : .none
                        let type: LottieAnimationType = file.isWebm ? .webm : file.mimeType == "image/webp" ? .webp : .lottie
                        self?.set(LottieAnimation(compressed: data, key: LottieAnimationEntryKey(key: .media(file.id), size: rasterSize, backingScale: backing, colors: colors), type: type, cachePurpose: cache, playPolicy: playPolicy, maximumFps: 30, colors: colors, runOnQueue: lottieStateQueue))

                    } else {
                        self?.set(nil)
                    }
                }))
            } else {
                self.resourceDisposable.set(nil)
            }

            if file.mimeType == "bundle/jpeg", let resource = file.resource as? LocalBundleResource {
                let image = TelegramVectorIcons.named(resource.name)?.precomposed((resource.color as PlatformColor?)?.cgColor, scale: scale)
                self.contents = image

                contentsGravity = resource.resize ? .resizeAspect : .center
            } else {
                contentsGravity = contents != nil ? .resizeAspect : .center
                let emptyColor = inlineStickerColors(for: file, textColor: textColor).first.map { TransformImageEmptyColor.fill($0.color.cgColor) }
                let arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: aspectSize, boundingSize: size, emptyColor: emptyColor, scale: scale)


                let signal: Signal<ImageDataTransformation, NoError>
                if file.mimeType == "bundle/topic" {
                    signal = (file.resource as? ForumTopicIconResource).map { makeTopicIcon($0.title, $0.iconColor) } ?? .complete()
                } else {
                    signal = inlineStickerImageSignal(for: file, engine: engine, reference: reference, aspectSize: aspectSize, scale: scale)
                }
                var result: TransformImageResult?
                _ = cachedMedia(media: file, arguments: arguments, scale: scale).start(next: { result = $0 })
                if playerState != .playing, let image = result?.image {
                    contents = image
                    preview = image
                }

                let resourceId = mediaResource.resource.id
                let needsPreview = preview == nil && playerState != .playing && !file.mimeType.hasPrefix("bundle") && !(file.resource is LocalBundleResource)
                let complete = needsPreview ? InlineStickerResourceState.isComplete(resourceId) : true
                if complete != true {
                    let shown = complete == false
                    if shown { showPlaceholder(file: file, size: size, shimmerSize: aspectSize, dimensionSize: dimensionSize) }
                    let data = engine.resources.data(resource: EngineMediaResource(mediaResource.resource)) |> take(1) |> deliverOnMainQueue
                    shimmerDataDisposable.set(data.start(next: { [weak self] resource in
                        InlineStickerResourceState.note(resourceId, complete: resource.isComplete)
                        guard let self else { return }
                        guard !resource.isComplete, self.preview == nil, self.playerState != .playing else { return self.removePlaceholder() }
                        if !shown { self.showPlaceholder(file: file, size: size, shimmerSize: aspectSize, dimensionSize: dimensionSize) }
                    }))
                } else {
                    removePlaceholder()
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
        infoDisposable?.dispose()
        previewDisposable?.dispose()
        resourceDisposable.dispose()
        delayDisposable.dispose()
        shimmerDataDisposable.dispose()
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

private func inlineStickerColors(for file: TelegramMediaFile, textColor: PlatformColor) -> [LottieColor] {
    let tint = file.paintToText ? textColor : isDefaultStatusesPackId(file.emojiReference) ? theme.colors.accent : nil
    return tint.map { [.init(keyPath: "", color: $0)] } ?? []
}

private func inlineStickerImageSignal(for file: TelegramMediaFile, engine: TelegramEngine, reference: FileMediaReference, aspectSize: CGSize, scale: CGFloat) -> Signal<ImageDataTransformation, NoError> {
    if file.mimeType == "image/webp" {
        return chatMessageSticker(engine: engine, file: reference, small: aspectSize.width <= 5, scale: scale, fetched: true)
    }
    return chatMessageAnimatedSticker(engine: engine, file: reference, small: aspectSize.width <= 5, scale: scale, size: aspectSize, fetched: true, thumbAtFrame: 0, isVideo: file.fileName == "webm-preview" || file.isVideoSticker)
}
