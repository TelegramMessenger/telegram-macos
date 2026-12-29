import InlineStickerLayer
import LocalAnimations
import Foundation; import PlatformServices
import LoomCore
import LoomTelegramAPI
import LoomUI
import SceneEffects
import SwiftSignalKit
import TelegramTheme
import TelegramUtils
import FoundationUtils
import TelegramCore
import TelegramEngineBackend
import TelegramMedia; import OnDeviceSpeech
import TelegramContext
import InputDataUI

func videoData(for media: TelegramMediaFile, resource: EngineMediaResource.ResourceData) -> AVGifData? {
    if resource.isComplete { return AVGifData.dataFrom(resource.storagePath) }
    return (media.resource as? LocalFileReferenceMediaResource).flatMap { AVGifData.dataFrom($0.localFilePath) }
}

final class SingleTimeMedia: LoomPageBackend {
    private let message: EngineRawMessage, file: TelegramMediaFile?, player: LoomResourcePlayback, dissolve: (AnyObject?, String, String) -> Void

    init(_ message: EngineRawMessage, _ file: TelegramMediaFile?, _ player: LoomResourcePlayback, dissolve: @escaping (AnyObject?, String, String) -> Void) {
        (self.message, self.file, self.player, self.dissolve) = (message, file, player, dissolve)
    }

    func observe(_ read: LoomReadRequest, _: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        switch read.operation {
        case .mediaInfo:
            let account = backend.engine.account.peerId, flags = file?.attributes.compactMap { if case let .Audio(voice, _, _, _, _) = $0 { Value.bool(voice) } else { nil } }
            emit(LoomAppDataUpdate(["audioVoiceFlags": .list(flags ?? []), "incoming": .bool(message.effectivelyIncoming(account)), "own": .bool(message.author?.id == account),
                                    "supergroup": .bool(message.peers[message.id.peerId]?.isSupergroup == true), "authorized": .bool(file != nil && player.allowsConsumption)]))
            return {}
        case .mediaExists:
            let stored = backend.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Message(id: message.id)) |> deliverOnMainQueue
            return stored.start(next: { emit(LoomAppDataUpdate(.bool($0 != nil))) }).dispose
        default: return nil
        }
    }

    func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        switch action.fields {
        case .playMedia: player.play()
        case .consumeMedia: if player.allowsConsumption { _ = backend.engine.messages.markMessageContentAsConsumedInteractively(messageId: message.id).startStandalone() }
        case .stopMedia: player.stop()
        case .releaseMedia: player.releasePlayback()
        case let .dissolveMedia(element, excluded): dissolve(call.origin, element, excluded)
        default: return false
        }
        return true
    }
}

func showSingleTimeMedia(context: any AccountContextProtocol, message: EngineRawMessage) {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return }
    let file = message.anyMedia as? TelegramMediaFile
    let present = {
        let resources = Promise<URL?>()
        var video: (layer: LoomHostedLayer, surface: LoomHostLayer, stop: () -> Void)?
        let allowed = { file.map { lockdownFileRule($0, scope: .extended) != .never } ?? true }
        let player = LoomResourcePlayback(allowed: allowed, start: { publish in
            guard let file else { return {} }
            let resourcesEngine = context.engine.resources, playing = resourcesEngine.keepResource(id: EngineMediaResource.Id(file.resource.id)).start()
            resources.set(context.engine.resources.data(resource: EngineMediaResource(file.resource)) |> map { data in
                (data.isComplete ? data.storagePath : (file.resource as? LocalFileReferenceMediaResource)?.localFilePath).map { URL(fileURLWithPath: $0) }
            })
            let audio = APSingleResourceController(context: context, wrapper: .init(resource: file.resource, name: "", performer: "", duration: file.duration, id: 0), streamable: false)
            let resumes = APController.current(context)?.pause() == true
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
                if resumes, !MediaPlaybackControlCenter.isLocked { _ = APController.current(context)?.play() }
                video?.stop()
                resources.set(.complete())
                playing.dispose()
                _ = resourcesEngine.removeExpiredMedia().startStandalone()
            }
        })
        let page = SingleTimeMedia(message, file, player) { origin, id, excluded in
            guard !isLite(.animations), let view = origin as? LoomView, let window = view.hostWindow,
                  let media = view.element(withId: id) else { return }
            let rect = view.rect(of: media).intersection(view.bounds)
            guard !rect.isEmpty else { return }
            let button = view.attachmentLayer(id: excluded)
            let hidden = button?.isHidden ?? false, videoHidden = video?.surface.isHidden ?? false
            let image = Platform.current.compositor.batch(animated: false) {
                button?.isHidden = true
                video?.surface.isHidden = true
                defer { button?.isHidden = hidden; video?.surface.isHidden = videoHidden }
                return view.snapshotPicture(in: rect)
            }
            if let image { _ = ApplyDustAnimation(in: window, frame: view.convert(rect, to: nil), image: image) }
        }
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
        var state: [String: Value] = ["activity": .string(palette.activityForeground.loomSRGBHex), "fill": .string(palette.activityBackground.loomSRGBHex), "bubble": .string(palette.bubbleBackground.loomSRGBHex), "heldDeadline": .double(.infinity)]
        if let file, allowed(), file.isVoice {
            let bytes = file.attributes.compactMap { attribute -> Data? in
                if case let .Audio(_, _, _, _, data) = attribute { return data }
                return nil
            }.last ?? Data(base64Encoded: ChatCompactAttachmentItem.roundTranscriptionWaveform) ?? Data()
            let samples = AudioWaveform(bitstream: bytes, bitsPerSample: 5)
            state["levels"] = .list(ChatLoomDrawnAudioImages.waveformLevels(samples).samples.map { .int(Int($0)) })
        }
        guard let modal = LoomScreens.make(.bundled(id: "chat.view_once", bundle: .module), environment: environment, account: context,
                                           state: state, layers: layers) as? LoomScreenModal else { return }
        _ = modal.screen.hostObject("playback.media") { player }
        _ = modal.screen.hostObject("page") { page }
        LoomScreens.present(modal, for: context.window, style: .background)
    }
    guard let file else { return present() }
    confirmLockdownFileAction(file, for: context.window, scope: .extended, title: L.lockdown.fileActionsOpenRiskyFileTitle, information: L.lockdown.fileActionsOpenRiskyMediaInfo, action: L.lockdown.fileActionsOpenFile) { confirmed in
        if confirmed { present() }
    }
}
