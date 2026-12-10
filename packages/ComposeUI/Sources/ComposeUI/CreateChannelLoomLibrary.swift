import Cocoa
import FilePanelHooks
import HiddenChatHooks
import FeatureNavigation
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaImages
import TelegramUtils
import TGUIKit

enum CreateChannelLoomLibrary {
    static func make(context: any AccountContextProtocol, requires: CreateChannelRequires, declarations: [LoomLibrary] = [LoomTelegramLibraries.createChannel]) -> (libraries: LoomLibraries, images: LoomPeerAvatars, photoPath: () -> String?) {
        let libraries = LoomLibraries(declarations)
        let photos = LoomMediaImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
        let avatars = LoomPeerAvatars(account: context.account, fallback: photos)
        let session = Session(context: context, photos: photos)
        let requiresUsername = requires.contains(.username)

        libraries.implementSource("createChannel.options") { _, _, update in
            let availability: Signal<[Peer], NoError>
            if requiresUsername {
                availability = .single([]) |> then(context.engine.peers.channelAddressNameAssignmentAvailability(peerId: nil)
                    |> mapToSignal { result -> Signal<[Peer], NoError> in
                        guard case .addressNameLimitReached = result else { return .single([]) }
                        return combineLatest(context.engine.peers.adminedPublicChannels(), FeatureHiddenChatsHooks.context(for: context.account).visibility)
                        |> map { channels, visibility in channels.filter { visibility.isVisible($0.peer.id) }.map { $0.peer._asPeer() } }
                    })
            } else {
                availability = .single([])
            }
            let disposable = (availability |> deliverOnMainQueue).start(next: { peers in
                session.revocable = Set(peers.map(\.id))
                avatars.update(peers)
                update(options(requiresUsername: requiresUsername, prefix: context.meUrlDisplayPrefix, peers: peers))
            })
            return { disposable.dispose() }
        }

        libraries.implementSource("createChannel.validateUsername") { args, _, update in
            let username = args[0].text
            guard requiresUsername, username.utf16.count >= 5 else {
                update(.null)
                return {}
            }
            let domain: AddressNameDomain = .peer(.init(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(0)))
            let disposable = (context.engine.peers.validateAddressNameInteractive(domain: domain, name: username)
                |> deliverOnMainQueue).start(next: { status in update(validation(status, username: username)) })
            return { disposable.dispose() }
        }

        libraries.implementAction("createChannel.revoke") { args, call in
            let event = args[0].text
            guard let id = Int64(args[1].text), session.revocable.contains(PeerId(id)) else {
                call.send(event, [.bool(false)])
                return
            }
            session.revokeRequest.set((context.engine.peers.updateAddressName(domain: .peer(PeerId(id)), name: nil)
                |> deliverOnMainQueue).start(error: { _ in
                    call.send(event, [.bool(false)])
                }, completed: {
                    call.send(event, [.bool(true)])
                }))
        }

        libraries.implementAction("createChannel.pickPhoto") { args, call in
            session.pickPhoto { call.send(args[0].text, [.string($0)]) }
        }

        libraries.implementAction("createChannel.removePhoto") { _, _ in
            session.removePhoto()
        }

        libraries.implementAction("createChannel.create") { args, call in
            session.create(name: args[1].text, about: args[2].text, username: args[3].text, photo: args[4].text) { peer, error, limit in
                call.send(args[0].text, [peer.map { .string(String($0.toInt64())) } ?? .null, error.map(Value.string) ?? .null, .bool(limit)])
            }
        }

        libraries.implementAction("createChannel.inactiveChannels") { _, _ in
            AppActions.perform(.featureShowInactiveChannels, context, (.create, nil))
        }
        return (libraries, avatars, { [weak session] in session?.photoPath })
    }

    static func deliverResult(_ result: Value, onComplete: @escaping (PeerId) -> Void) {
        guard let id = Int64(result.text) else { return }
        DispatchQueue.main.async { onComplete(PeerId(id)) }
    }

    static func options(requiresUsername: Bool, prefix: String, peers: [Peer]) -> Value {
        let sorted = peers.sorted {
            (($0 as? TelegramChannel)?.creationDate ?? 0) > (($1 as? TelegramChannel)?.creationDate ?? 0)
        }
        return .record([
            "ready": .bool(true),
            "requiresUsername": .bool(requiresUsername),
            "prefix": .string(prefix),
            "channels": .list(sorted.map { peer in
                .record([
                    "id": .string(String(peer.id.toInt64())),
                    "avatar": .string(LoomPeerAvatars.name(peer.id)),
                    "title": .string(peer.displayTitle),
                    "status": .string(prefix + (peer.addressName ?? "unknown")),
                ])
            }),
        ])
    }

    static func validation(_ status: AddressNameValidationStatus, username: String) -> Value {
        let kind: String
        switch status {
        case .checking: kind = "checking"
        case .invalidFormat(.startsWithUnderscore): kind = "underscoreStart"
        case .invalidFormat(.endsWithUnderscore): kind = "underscoreEnd"
        case .invalidFormat(.startsWithDigit): kind = "digitStart"
        case .invalidFormat(.tooShort): kind = "tooShort"
        case .invalidFormat(.invalidCharacters), .availability(.invalid): kind = "invalid"
        case .availability(.available): kind = "available"
        case .availability(.taken): kind = "taken"
        case .availability(.purchaseAvailable): kind = "purchaseAvailable"
        }
        return .record(["username": .string(username), "status": .string(kind)])
    }

    private final class TemporaryPhoto {
        let url: URL
        let id = arc4random64()

        init(_ url: URL) {
            self.url = url
        }

        var key: String { "channel-photo-\(id)" }

        deinit {
            removeFile(at: url.path)
        }
    }

    private final class Session {
        let context: any AccountContextProtocol
        let photos: LoomMediaImages
        let revokeRequest = MetaDisposable()
        let createRequest = MetaDisposable()
        var revocable = Set<PeerId>()
        private let photoImport = MetaDisposable()
        private let photoPreview = MetaDisposable()
        private var picking = false
        private var photo: TemporaryPhoto?

        init(context: any AccountContextProtocol, photos: LoomMediaImages) {
            self.context = context
            self.photos = photos
        }

        deinit {
            photoImport.dispose()
            photoPreview.dispose()
            revokeRequest.dispose()
            createRequest.dispose()
        }

        var photoPath: String? { photo?.url.path }

        func removePhoto() {
            photoPreview.set(nil)
            setPhoto(nil)
        }

        private func setPhoto(_ selection: TemporaryPhoto?) {
            if let photo { photos.remove([photo.key]) }
            photo = selection
        }

        func pickPhoto(reply: @escaping (String) -> Void) {
            guard !picking else { return }
            picking = true
            FeatureFilePanelsHooks.filePanel(with: FeatureFilePanelsHooks.photoExts, allowMultiple: false, canChooseDirectories: false, for: context.window, completion: { [weak self] paths in
                guard let self else { return }
                guard let path = paths?.first else {
                    self.picking = false
                    return
                }
                let source = isolatedImageSignal(URL(fileURLWithPath: path)) |> mapToSignal { image -> Signal<String, NoError> in
                    guard let image else { return .complete() }
                    return putToTemp(image: image, compress: true)
                } |> deliverOnMainQueue
                var prepared = false
                self.photoImport.set(source.start(next: { [weak self] path in
                    prepared = true
                    let input = TemporaryPhoto(URL(fileURLWithPath: path))
                    self?.crop(input, reply: reply)
                }, completed: { [weak self] in
                    if !prepared { self?.picking = false }
                }))
            })
        }

        private func crop(_ input: TemporaryPhoto, reply: @escaping (String) -> Void) {
            AppActions.perform(.composeCropSquareCirclePhoto, context, (input.url, { [weak self] url in
                let selection = url == input.url ? input : TemporaryPhoto(url)
                self?.preview(selection, reply: reply)
            }, { [weak self] in
                withExtendedLifetime(input) {}
                self?.picking = false
            }, { [weak self] controller in
                guard let self else { return }
                guard let controller else {
                    self.picking = false
                    return
                }
                showModal(with: controller, for: self.context.window, animationType: .scaleCenter)
            }))
        }

        private func preview(_ selection: TemporaryPhoto, reply: @escaping (String) -> Void) {
            let preview = isolatedImageSignal(selection.url) |> deliverOnMainQueue
            photoPreview.set(preview.start(next: { [weak self] image in
                guard let self, let image, let data = try? Data(contentsOf: selection.url) else { return }
                self.setPhoto(selection)
                let placeholder = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
                self.photos.update([selection.key: .localPhoto(id: selection.id, data: data, dimensions: image.size, placeholder: placeholder)])
                reply(LoomMediaImages.name(selection.key))
            }))
        }

        func create(name: String, about: String, username: String, photo imageName: String, reply: @escaping (PeerId?, String?, Bool) -> Void) {
            let selection = photo.flatMap { LoomMediaImages.name($0.key) == imageName ? $0 : nil }
            let engine = context.engine
            let window = context.window
            var creationFinished = false
            let request = engine.peers.createChannel(title: name, description: about.isEmpty ? nil : about)
                |> deliverOnMainQueue
                |> afterDisposed {
                    DispatchQueue.main.async {
                        if !creationFinished { reply(nil, "", false) }
                    }
                }

            let creation = showModalProgress(signal: request, for: window) |> mapToSignal { peerId -> Signal<PeerId, CreateChannelError> in
                creationFinished = true
                guard !username.isEmpty else { return .single(peerId) }
                return engine.peers.updateAddressName(domain: .peer(peerId), name: username)
                    |> map { _ in peerId }
                    |> `catch` { _ in .single(peerId) }
            } |> deliverOnMainQueue
            createRequest.set(creation.start(next: { peerId in
                if let selection {
                    let resource = LocalFileReferenceMediaResource(localFilePath: selection.url.path, randomId: selection.id)
                    let upload = engine.peers.updatePeerPhoto(peerId: peerId, photo: engine.peers.uploadedPeerPhoto(resource: EngineMediaResource(resource)), mapResourceToAvatarSizes: { resource, representations in
                        mapResourceToAvatarSizes(engine: engine, resource: resource, representations: representations)
                    }) |> afterDisposed { withExtendedLifetime(selection) {} } |> deliverOnMainQueue
                    _ = upload.startStandalone(error: { [weak window] _ in
                        if let window { showModalText(for: window, text: L.unscoped.unknownError) }
                    })
                }
                reply(peerId, "", false)
            }, error: { error in
                creationFinished = true
                switch error {
                case .tooMuchJoined:
                    reply(nil, "", true)
                case let .serverProvided(text):
                    reply(nil, text, false)
                default:
                    reply(nil, nil, false)
                }
            }))
        }
    }
}
