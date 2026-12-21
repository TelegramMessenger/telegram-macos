import FeatureNavigation
import Cocoa
import TelegramHelpers
import InlineStickerLayer
import LocalAnimations
import LockdownDialogs
import LoomUI
import SceneEffects
import SwiftSignalKit
import LoomAppKit
import TelegramCore
import TelegramMedia
import LottieRenderXPC
import DocumentXPC
import ImageDecodeXPC
import MediaDecodeXPC
import CodeHighlightXPC

extension LottieRemoteRenderer: @retroactive LottieFrameRenderer {
    public func renderFrameIfPossible(with index: Int32, pixels: inout [UInt8], width: Int32, height: Int32, bytesPerRow: Int32) -> Bool {
        guard LottieFramePixels.fit(pixels, width: width, height: height, bytesPerRow: bytesPerRow) else {
            return false
        }
        return renderFrameIfPossible(with: index, into: &pixels, width: width, height: height, bytesPerRow: bytesPerRow)
    }

    public func renderFrameWaiting(with index: Int32, pixels: inout [UInt8], width: Int32, height: Int32, bytesPerRow: Int32, timeout: TimeInterval) -> Bool {
        guard LottieFramePixels.fit(pixels, width: width, height: height, bytesPerRow: bytesPerRow) else {
            return false
        }
        return renderFrameWaiting(with: index, into: &pixels, width: width, height: height, bytesPerRow: bytesPerRow, timeout: timeout)
    }
}
extension LottieRemoteRenderer: @retroactive LottieRendererBridge {}

private final class IsolatedServiceEarlyLog {
    static let shared = IsolatedServiceEarlyLog()
    private let lock = NSLock()
    private var ready = false
    private var pending: [(String, String)] = []

    func log(_ tag: String, _ text: String) {
        lock.lock()
        if !ready {
            if pending.count < 200 {
                pending.append((tag, text))
            }
            lock.unlock()
            return
        }
        lock.unlock()
        Logger.shared.log(tag, text)
    }

    func loggerReady() {
        lock.lock()
        ready = true
        let items = pending
        pending = []
        lock.unlock()
        for (tag, text) in items {
            Logger.shared.log(tag, text)
        }
    }
}

func isolatedServiceLoggerReady() {
    IsolatedServiceEarlyLog.shared.loggerReady()
}

private final class IsolatedServiceLogLimiter {
    private struct Window {
        var start: TimeInterval
        var count: Int
        var suppressed: Int
    }

    private let lock = NSLock()
    private let limit: Int
    private let period: TimeInterval
    private var windows: [String: Window] = [:]

    init(limit: Int = 30, period: TimeInterval = 60) {
        self.limit = limit
        self.period = period
    }

    func sink(_ tag: String) -> (String) -> Void {
        return { [weak self] text in self?.log(tag, text) }
    }

    private func log(_ tag: String, _ text: String) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        var window = windows[tag] ?? Window(start: now, count: 0, suppressed: 0)
        var suppressedBefore = 0
        if now - window.start >= period {
            suppressedBefore = window.suppressed
            window = Window(start: now, count: 0, suppressed: 0)
        }
        let allowed = window.count < limit
        if allowed { window.count += 1 } else { window.suppressed += 1 }
        windows[tag] = window
        lock.unlock()
        guard allowed else { return }
        if suppressedBefore > 0 {
            IsolatedServiceEarlyLog.shared.log(tag, "suppressed \(suppressedBefore) lines in the previous \(Int(period)) s")
        }
        IsolatedServiceEarlyLog.shared.log(tag, text)
    }
}

private let isolatedServiceLogLimiter = IsolatedServiceLogLimiter()

private func installIsolatedServiceLogs() {
    DocumentClient.log = isolatedServiceLogLimiter.sink("DocumentService")
    ImageDecodeClient.defaultLog = isolatedServiceLogLimiter.sink("ImageDecodeService")
    MediaDecodeClient.log = isolatedServiceLogLimiter.sink("MediaDecodeService")
    CodeHighlightClient.log = isolatedServiceLogLimiter.sink("CodeHighlightService")
}

private func installLockdownDialogsHooks() {
    LockdownDialogsHooks.install(LockdownDialogsHooks(
        startRadialDust: { panel, host, originView, origin, backdrop, prepareFallback, done in
            let effect = RadialDustView(panel: panel, host: host, originView: originView, origin: origin, prepareFallback: prepareFallback)
            effect.start(backdrop: backdrop, completion: done)
            return {
                effect.cancel()
            }
        },
        makeLottieWarningView: { data, size, reducedMotion in
            let player = LottiePlayerView(frame: NSRect(origin: .zero, size: size))
            player.userInteractionEnabled = false
            player.setAccessibilityElement(false)
            let key = LottieAnimationEntryKey(key: .bundle("LockdownWarning"), size: player.frame.size)
            player.set(LottieAnimation(compressed: data, key: key, cachePurpose: .none, playPolicy: reducedMotion ? .framesCount(1) : .onceEnd))
            return player
        },
        renderLockFrames: { scale in
            guard let data = LocalAnimatedSticker.menu_lock.data else { return [] }
            let colors = [LottieColor(keyPath: "**", color: .white)]
            let key = LottieAnimationEntryKey(key: .bundle(LocalAnimatedSticker.menu_lock.rawValue), size: CGSize(width: 24, height: 24), backingScale: scale, colors: colors)
            guard let renderer = LottieAnimation(compressed: data, key: key, cachePurpose: .none, colors: colors).initialize() else { return [] }
            return (0...10).map { renderer.renderWaiting(at: Int32($0), timeout: 1)?.image }
        }
    ))
}

private func installRemoteAnimationsEmojiHooks() {
    RemoteAnimationsEmojiHooks.install(RemoteAnimationsEmojiHooks(
        installedVersion: {
            EmojiPanelStore.shared.installedVersion
        },
        maximumSize: {
            EmojiOrdering.maximumSize
        },
        installRemoteOrdering: { data, signature in
            try EmojiPanelStore.shared.installRemoteOrdering(data: data, signature: signature)
        },
        bundledOrdering: {
            let ordering = EmojiOrdering.bundled
            return RemoteAnimationsEmojiHooks.BundledOrdering(
                version: ordering.version,
                payload: ordering.payload,
                validate: { try ordering.validate() }
            )
        },
        sign: { data, privateKey in
            EmojiOrdering.sign(data, privateKey: privateKey)
        },
        verify: { data, signature in
            EmojiOrdering.verify(data: data, signature: signature, publicKey: EmojiOrdering.publicKey)
        }
    ))
}

private func installSceneEffectsHooks() {
    SceneEffectsHooks.install(SceneEffectsHooks(
        customReactionFallbackData: {
            LocalAnimatedSticker.custom_reaction.data
        },
        loadCustomReactionFileAndAnimation: { context, fileId, size in
            context.inlinePacksContext.load(fileId: fileId) |> mapToSignal { file in
                if let file = file, let emoji = file.customEmojiText {
                    return context.reactions.stateValue
                    |> take(1) |> mapToSignal { value in
                        if let reaction = value?.reactions.first(where: { $0.value == .builtin(emoji) }) {
                            if let animation = reaction.aroundAnimation?._parse() {
                                return context.account.postbox.mediaBox.resourceData(animation.resource)
                                |> take(1)
                                |> map { data in
                                    if data.complete, let data = data.read() {
                                        return (file, LottieAnimation(compressed: data, key: .init(key: .bundle("_status_effect_\(animation.fileId.id)"), size: size, backingScale: Int(System.backingScale), mirror: false), cachePurpose: .temporaryLZ4(.effect), playPolicy: .onceEnd))
                                    } else {
                                        return (file, nil)
                                    }
                                }
                            }
                        }
                        return .single((file, nil))
                    }
                } else {
                    return .single((file, nil))
                }
            }
        },
        makeInlineStickerLayer: { context, fileId, file, size in
            let sublayer = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: file, emoji: ""), size: size, checkStatus: true)
            sublayer.isPlayable = true
            return sublayer
        },
        isDefaultStatusesPack: { file in
            isDefaultStatusesPackId(file.emojiReference)
        }
    ))
}

func installLottieRenderHooks() {
    installLockdownDialogsHooks()
    installRemoteAnimationsEmojiHooks()
    installSceneEffectsHooks()
    installIsolatedServiceLogs()
    let log: (String) -> Void = { text in
        IsolatedServiceEarlyLog.shared.log("LottieRender", text)
    }
    LottieRenderPool.install(log: log)?.prewarm()
    LottieRenderHooks.install(LottieRenderHooks(makeRendererFromData: { data, fitzModifier, maximumOutputSize in
        return makeAppLottieRenderer(data, fitzModifier: fitzModifier, maximumOutputSize: maximumOutputSize)
    }))
}

func makeAppLottieRenderer(_ data: Data, color: NSColor? = nil, fitzModifier: Int32? = nil, maximumOutputSize: Int = 8 * 1024 * 1024) -> LottieRemoteRenderer? {
    let color = color.map { $0.usingColorSpace(.deviceRGB) ?? .black }
    let options = LottieRenderOptions(fitzModifier: fitzModifier, color: color.map { [Double($0.redComponent), Double($0.greenComponent), Double($0.blueComponent)] }, maximumOutputSize: maximumOutputSize)
    return LottieRenderPool.shared?.makeRenderer(data: data, options: options)
}
