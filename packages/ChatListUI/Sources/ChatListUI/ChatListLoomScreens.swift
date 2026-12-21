import FeatureNavigation
import Foundation
import InputDataUI
import LoomCore
import LoomAppKit; import FoundationUtils
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaImages
import TelegramUtils

public enum ChatListLoomScreens {
    public static func register() {
        for id in ["channel.create", "group.create"] {
            LoomScreenRegistry.registerScreen(id, bundle: .module, requiresAccount: true) { _, args in
                guard let context = args.context, let host = context as? LoomUIContextProviding else { return nil }
                let channel = id == "channel.create"
                let complete = args.native("onComplete", as: ((PeerId) -> Void).self)
                guard !channel || complete != nil else { return nil }
                let media = LoomMediaImages(fallback: host.loomImages)
                let requires = args.native("requires", as: CreateChannelRequires.self) ?? []
                let state: [String: Value] = ["linkPrefix": .string(context.meUrlDisplayPrefix), "requiresUsername": .bool(requires.contains(.username))]
                return LoomScreenConfiguration(state: state, images: LoomPeerAvatars.make(account: context.account, fallback: media), onResult: { value in
                    guard let complete, let raw = Int64(value.text) else { return }
                    DispatchQueue.main.async { complete(PeerId(raw)) }
                }, configure: { controller in
                    guard let page = controller as? LoomScreenController else { return }
                    bindCreationPhoto(context, page: page, media: media, channel: channel, publish: args.native("publish") ?? { _ in })
                })
            }
        }
        LoomScreenRegistry.registerScreen("folder.sharing", bundle: .module, requiresAccount: true) { _, args in sharedFolder(args) }
        LoomScreenRegistry.registerScreen("folder.sharelink", bundle: .module, requiresAccount: true) { _, args in folderLink(args) }
        LoomScreenRegistry.register("contacts.list", bundle: .module)
        LoomScreenRegistry.register("contacts.add", bundle: .module)
        LoomScreenRegistry.register("main.update", bundle: .module)
        LoomScreenRegistry.register("main.connecting", bundle: .module)
        LoomScreenRegistry.registerScreen("chatlist.folders", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context else { return nil }
            return LoomScreenConfiguration(
                images: ChatListRowLoomMenu.emojiImages(context: context),
                configure: { controller in
                    (controller as? LoomScreenController)?.isEmbeddedPage = true
                }
            )
        }
    }
}

private func bindCreationPhoto(_ context: any AccountContextProtocol, page: LoomScreenController, media: LoomMediaImages, channel: Bool, publish: @escaping (Value) -> Void) {
    let loading = MetaDisposable()
    var selection: (key: String, data: Data)?
    var picking = false
    func discard() {
        loading.set(nil)
        if let selection { media.remove([selection.key]) }
        selection = nil
    }
    weak var owner = page
    func preview(_ url: URL) {
        let source = isolatedImageSignal(url) |> deliverOnMainQueue |> afterDisposed { removeFile(at: url.path) }
        loading.set(source.start(next: { image in
            guard let page = owner, let image, let data = try? Data(contentsOf: url) else { return }
            let id = arc4random64()
            let key = "channel-photo-" + String(id)
            if let selection { media.remove([selection.key]) }
            selection = (key, data)
            let placeholder = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
            media.update([key: .localPhoto(id: id, data: data, dimensions: image.size, placeholder: placeholder)])
            _ = page.handle("pickedPhoto", [.string(LoomMediaImages.name(key))])
        }))
    }
    page.onDeinit = { loading.dispose() }
    page.onPublish = { [weak page] value in
        switch value {
        case .string("pickPhoto"):
            guard !picking else { return }
            picking = true
            FeatureFilePanelsHooks.filePanel(with: FeatureFilePanelsHooks.photoExts, allowMultiple: false, canChooseDirectories: false, for: context.window) { [weak page] paths in
                guard page != nil, let path = paths?.first else {
                    picking = false
                    return
                }
                let image = isolatedImageSignal(URL(fileURLWithPath: path)) |> mapToSignal { image -> Signal<String, NoError> in
                    guard let image else { return .complete() }
                    return putToTemp(image: image, compress: true)
                } |> deliverOnMainQueue
                var prepared = false
                loading.set(image.start(next: { path in
                    prepared = true
                    let input = URL(fileURLWithPath: path)
                    var previewingInput = false
                    AppActions.perform(.composeCropSquareCirclePhoto, context, (input, { output in
                        previewingInput = output == input
                        preview(output)
                    }, {
                        if !previewingInput { removeFile(at: path) }
                        picking = false
                    }, { controller in
                        guard let controller else { removeFile(at: path); picking = false; return }
                        LoomScreens.present(controller, for: context.window, style: .alert)
                    }))
                }, completed: { if !prepared { picking = false } }))
            }
        case .string("removePhoto"): discard()
        case .string("inactiveChannels"): AppActions.perform(.featureShowInactiveChannels, context, (.create, nil))
        default:
            if case let .list(items) = value, items.count == 2, let raw = Int64(items[0].text),
               let selection, items[1].text == LoomMediaImages.name(selection.key) {
                uploadAvatar(selection.data, context: context, peerId: PeerId(raw), channel: channel)
            }
            publish(value)
        }
    }
}

private func uploadAvatar(_ data: Data, context: any AccountContextProtocol, peerId: PeerId, channel: Bool) {
    let engine = context.engine
    let path = NSTemporaryDirectory() + "tg_avatar_" + String(arc4random64()) + ".jpg"
    guard (try? data.write(to: URL(fileURLWithPath: path), options: .atomic)) != nil else { return }
    let resource = LocalFileReferenceMediaResource(localFilePath: path, randomId: arc4random64())
    let upload = engine.peers.updatePeerPhoto(peerId: peerId, photo: engine.peers.uploadedPeerPhoto(resource: EngineMediaResource(resource)), mapResourceToAvatarSizes: { resource, representations in
        mapResourceToAvatarSizes(engine: engine, resource: resource, representations: representations)
    }) |> afterDisposed { removeFile(at: path) } |> deliverOnMainQueue
    _ = upload.startStandalone(error: { [weak context] _ in
        if channel, let context { LoomAppUI.toast(L.unscoped.unknownError, for: context.window) }
    })
}
