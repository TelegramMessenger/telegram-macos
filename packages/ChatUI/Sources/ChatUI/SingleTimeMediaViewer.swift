import QuartzCore
import ChatCompactRows
import ChatDrawnRows
import InlineStickerLayer
import LocalAnimations
import LoomCore
import LoomTelegramAPI
import LoomUI
import SceneEffects
import SwiftSignalKit
import TelegramTheme
import TelegramUtils
import LoomAppKit; import FoundationUtils
import TelegramCore
import Postbox
import TelegramMedia
import TelegramContext
import InputDataUI

func videoData(for media: TelegramMediaFile, resource: EngineMediaResource.ResourceData) -> AVGifData? {
    if resource.isComplete {
        return AVGifData.dataFrom(resource.storagePath)
    } else if let resource = media.resource as? LocalFileReferenceMediaResource {
        return AVGifData.dataFrom(resource.localFilePath)
    }
    return nil
}

func showSingleTimeMedia(context: any AccountContextProtocol, message: Message) {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return }
    let file = message.anyMedia as? TelegramMediaFile
    let present = {
        let resources = Promise<URL?>()
        var video: (layer: LoomHostedLayer, surface: CALayer, stop: () -> Void)?
        let allowed = { file.map { lockdownFileRule($0, scope: .extended) != .never } ?? true }
        let player = LoomResourcePlayback(allowed: allowed, start: { resource, publish in
            guard let file else { return {} }
            resources.set(Signal { subscriber in ActionDisposable(action: resource(subscriber.putNext)) })
            let audio = APSingleResourceController(context: context, wrapper: .init(resource: file.resource, name: "", performer: "", duration: file.duration, id: 0), streamable: false)
            audio.start()
            audio.onCompletion = { publish(.finished) }
            if let song = audio.currentSong { publish(.ready(song.duration ?? 0)) }
            let timing = audio.currentSong?.stateValue.start(next: { state in
                switch state {
                case let .playing(current, duration, _): publish(.playing(current, duration))
                case let .paused(current, duration, _): publish(.paused(current, duration, Date()))
                default: break
                }
            })
            return {
                timing?.dispose()
                audio.onCompletion = nil
                audio.stop()
                video?.stop()
                resources.set(.complete())
            }
        }, dissolve: { origin, id, excluded in
            guard !TelegramUtilsHooks.shared.isLite(.animations), let view = origin as? LoomView, let window = view.window,
                  let media = view.element(withId: id) else { return }
            let rect = view.rect(of: media).intersection(view.bounds)
            guard !rect.isEmpty else { return }
            let button = view.element(withId: excluded)?.renderObject as? CALayer
            let hidden = button?.isHidden ?? false
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            button?.isHidden = true
            video?.surface.removeFromSuperlayer()
            let image = view.snapshot(in: rect)
            if let video { video.layer.layer.addSublayer(video.surface) }
            button?.isHidden = hidden
            CATransaction.commit()
            if let image { _ = ApplyDustAnimation(in: window, frame: view.convert(rect, to: nil), image: image) }
        })
        let layers: LoomHostedLayerFactory = { element in
            guard let file, allowed(), !player.released else { return nil }
            if element.style.image == "viewOnce:video" {
                if video == nil { video = ChatLoomDrawnAudioLive.protectedVideo(context: context, message: message, file: file, size: element.frame.size, resources: resources.get()) }
                return video?.layer
            }
            guard element.style.image == "viewOnce:fire" else { return nil }
            let flame = InlineStickerItemLayer(account: context.account, file: LocalAnimatedSticker.single_voice_fire.file, size: element.frame.size, getColors: { _ in
                [.init(keyPath: "", color: theme.chat.bubble(false, true).activityForeground)]
            })
            return LoomAnimatedEmoji(flame, respectsLiteMode: false)
        }
        let palette = theme.chat.bubble(false, true)
        var state: [String: Value] = ["activity": .string(palette.activityForeground.loomSRGBHex), "fill": .string(palette.activityBackground.loomSRGBHex),
                                      "bubble": .string(palette.bubbleBackground.loomSRGBHex), "heldDeadline": .double(.infinity)]
        if let file, allowed(), file.isVoice {
            let bytes = file.attributes.compactMap { attribute -> Data? in
                if case let .Audio(_, _, _, _, data) = attribute { return data }
                return nil
            }.last ?? Data(base64Encoded: ChatCompactAttachmentItem.roundTranscriptionWaveform) ?? Data()
            let samples = AudioWaveform(bitstream: bytes, bitsPerSample: 5)
            state["waveform"] = .list((ChatLoomDrawnWebpageMedia.waveformPeaks(samples, width: 150) ?? []).map { .double(Double($0)) })
        }
        guard let modal = LoomScreens.make(.bundled(id: "chat.view_once", bundle: .module), environment: environment, account: context,
                                           state: state, layers: layers) as? LoomScreenModal else { return }
        _ = modal.screen.hostObject("playback.media") { player }
        _ = modal.screen.hostObject("media.message") { message }
        if let file { _ = modal.screen.hostObject("media.file") { file } }
        LoomScreens.present(modal, for: context.window, style: .background)
    }
    guard let file else { return present() }
    confirmLockdownFileAction(file, for: context.window, scope: .extended, title: L.lockdown.fileActionsOpenRiskyFileTitle, information: L.lockdown.fileActionsOpenRiskyMediaInfo, action: L.lockdown.fileActionsOpenFile) { confirmed in
        if confirmed { present() }
    }
}
