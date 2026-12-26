import ChatCore
import FeatureNavigation
import TelegramMedia
import Foundation
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramMediaImages

final class SendAudioPicker: LoomBoundLibrary {
    private let context: any AccountContextProtocol
    private let chatInteraction: ChatInteraction
    private let tracks: (key: String, message: (String) -> Message?, close: () -> Void)
    private var chosen = [String: TelegramMediaFile]()

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context as? any (AccountContextProtocol & LoomAppDataAccountProviding),
              let chatInteraction: ChatInteraction = arguments.native("chatInteraction") else { return nil }
        let tracks = context.loomAppData.audioTracks(messages: peerMediaSearchMessages, results: sendAudioBotSearchResults, bot: { [weak context] in
            context?.appConfiguration.data?["music_search_username"] as? String
        }, artwork: { peerMediaMusicArtworkResource($0)?.id.stringRepresentation })
        (self.context, self.chatInteraction, self.tracks) = (context, chatInteraction, tracks)
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        let images = LoomImagePipeline(), prefix = "send-audio-artwork:"
        LoomMessageImages.register(images, prefix: prefix) { [context, tracks] name, scale in
            guard let id = name.dropFirst(prefix.count).split(separator: ":", maxSplits: 1).first,
                  let message = tracks.message(String(id)),
                  let file = message.media.first as? TelegramMediaFile,
                  let resource = peerMediaMusicArtworkResource(file) else { return .single(nil) }
            let reference = peerMediaMusicArtworkReference(file, message: message, resource: resource)
            return .single(LoomMessageImages.file(account: context.account, reference: reference, scale: scale))
        }
        screen.images = images
        screen.state["source"] = .string(tracks.key)
    }

    func attach(_ screen: LoomScreenController) {
        screen.onPublish = { [weak self, weak screen] value in self?.pick(value, screen) }
    }

    func close() { tracks.close() }

    func finish(_ result: Value) {
        guard case let .record(fields) = result else { return }
        if let paths = fields["paths"]?.asList {
            chatInteraction.showPreviewSender(paths.map { URL(fileURLWithPath: $0.text) }, true, nil)
        } else {
            let ids = fields["tracks"]?.asList?.compactMap(\.asString) ?? [fields["track"]?.asString].compactMap { $0 }
            let files = ids.compactMap(audio)
            guard !files.isEmpty, files.count == ids.count else { return }
            let caption = ChatTextInputState(inputText: fields["caption"]?.asString ?? "")
            chatInteraction.sendMedias(files, caption, files.count > 1, nil, fields["silent"]?.isTruthy == true, nil, false, nil, false)
        }
    }

    private func audio(_ id: String) -> TelegramMediaFile? { chosen[id] ?? (tracks.message(id)?.media.first as? TelegramMediaFile) }

    private func pick(_ value: Value, _ screen: LoomScreenController?) {
        if let ids = value.asList?.compactMap(\.asString) {
            chosen = ids.reduce(into: [:]) { $0[$1] = audio($1) }
        }
        guard let id = value.asString else { return }
        if id == "files" {
            FeatureFilePanelsHooks.filePanel(with: ["mp3", "m4a", "aac", "flac", "ogg", "wav", "opus"], for: context.hostWindow) { [weak screen] paths in
                if let paths, !paths.isEmpty { screen?.handle("filesSelected", [.list(paths.map(Value.string))]) }
            }
        } else if let file = audio(id) {
            if let player = APController.current(context), player.currentSong?.resource.id == file.resource.id { _ = player.playOrPause(); return }
            let (title, performer) = file.musicText
            let wrapper = APSingleWrapper(resource: file.resource, name: title, performer: performer, duration: file.duration, id: file.fileId, file: file)
            let player = APSingleResourceController(context: context, wrapper: wrapper, streamable: true)
            player.show()
            player.start()
        }
    }
}
