import FeatureNavigation
import TelegramMedia
import Foundation
import InputDataUI
import LoomCore
import LoomUI
import TelegramCore
import TelegramMediaImages

extension PeerMediaUIHooks {
    static func audioPicker(_ environment: LoomUIEnvironment, _ args: LoomScreenArguments) -> LoomScreenConfiguration? {
        guard let context = args.context, let chatInteraction: any PeerMediaChatInteraction = args.native("chatInteraction"),
              let tracks = shared.audioTracks?(context) else { return nil }
        let images = LoomImagePipeline(), prefix = "send-audio-artwork:"
        LoomMessageImages.register(images, prefix: prefix) { name, scale in
            guard let id = name.dropFirst(prefix.count).split(separator: ":", maxSplits: 1).first,
                  let message = tracks.message(String(id)),
                  let file = message.media.first as? TelegramMediaFile,
                  let resource = peerMediaMusicArtworkResource(file) else { return .single(nil) }
            let reference = peerMediaMusicArtworkReference(file, message: message, resource: resource)
            return .single(LoomMessageImages.file(account: context.account, reference: reference, scale: scale))
        }
        var chosen = [String: TelegramMediaFile]()
        func audio(_ id: String) -> TelegramMediaFile? { chosen[id] ?? (tracks.message(id)?.media.first as? TelegramMediaFile) }
        let onResult: (Value) -> Void = { result in
            guard case let .record(fields) = result else { return }
            if let paths = fields["paths"]?.asList {
                chatInteraction.showPreviewSender(paths.map { URL(fileURLWithPath: $0.text) }, true)
            } else {
                let ids = fields["tracks"]?.asList?.compactMap(\.asString) ?? [fields["track"]?.asString].compactMap { $0 }
                let files = ids.compactMap(audio)
                guard !files.isEmpty, files.count == ids.count else { return }
                chatInteraction.sendMedias(files, caption: fields["caption"]?.asString ?? "", silent: fields["silent"]?.isTruthy == true)
            }
        }
        return LoomScreenConfiguration(state: ["source": .string(tracks.key)], images: images, onResult: onResult, onClose: tracks.close, configure: { content in
            guard let screen = (content as? LoomScreenModal)?.screen else { return }
            screen.onPublish = { [weak screen] value in
                if let ids = value.asList?.compactMap(\.asString) {
                    chosen = ids.reduce(into: [:]) { $0[$1] = audio($1) }
                }
                guard let id = value.asString else { return }
                if id == "files" {
                    FeatureFilePanelsHooks.filePanel(with: ["mp3", "m4a", "aac", "flac", "ogg", "wav", "opus"], for: context.window) { paths in
                        if let paths, !paths.isEmpty { screen?.handle("filesSelected", [.list(paths.map(Value.string))]) }
                    }
                } else if let file = audio(id) {
                    if let player = shared.getAudioPlayer(context), player.currentSong?.resource.id == file.resource.id { _ = player.playOrPause(); return }
                    let (title, performer) = file.musicText
                    let wrapper = APSingleWrapper(resource: file.resource, name: title, performer: performer, duration: file.duration, id: file.fileId, file: file)
                    let player = APSingleResourceController(context: context, wrapper: wrapper, streamable: true)
                    shared.showInlineAudioPlayer(player, context)
                    player.start()
                }
            }
        })
    }
}
