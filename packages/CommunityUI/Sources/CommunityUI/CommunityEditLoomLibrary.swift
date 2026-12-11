import Cocoa
import FilePanelHooks
import PeerAvatarHooks
import FeatureNavigation
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils
import TGUIKit

public enum CommunityAddChatsMode: Equatable {
    case allMembers
    case onlyAdmins

    public init(defaultBannedRights: TelegramChatBannedRights?) {
        self = defaultBannedRights?.flags.contains(.banManageLinkedPeers) == true ? .onlyAdmins : .allMembers
    }
}

enum CommunityEditLoomLibrary {
    struct Snapshot {
        var community: TelegramCommunity?
        var cachedData: CachedCommunityData?
        var peers: [PeerId: EnginePeer] = [:]
        var memberCounts: [PeerId: Int32] = [:]

        var isAdmin: Bool {
            community?.adminRights != nil || isCreator
        }

        var isCreator: Bool {
            community?.flags.contains(.isCreator) == true
        }
    }

    struct Upload: Equatable {
        var progress: Double
        var image: String?
    }

    private final class Requests {
        var snapshot = Snapshot()
        let saving = MetaDisposable()
        let deleting = MetaDisposable()
        let picker = MetaDisposable()
        let removals = DisposableDict<PeerId>()
        let photo = MetaDisposable()
        let upload = ValuePromise<Upload?>(nil, ignoreRepeated: true)
        var current: Upload?
        private var language: TelegramLocalization?
        private var languageRevision = 0

        func localizationRevision() -> Int {
            let current = appCurrentLanguage
            if language !== current {
                language = current
                languageRevision += 1
            }
            return languageRevision
        }

        func setUpload(_ value: Upload?) {
            current = value
            upload.set(value)
        }

        deinit {
            saving.dispose()
            deleting.dispose()
            picker.dispose()
            removals.dispose()
            photo.dispose()
        }
    }

    static func avatars(context: any AccountContextProtocol) -> any FeaturePeerAvatarSource {
        FeaturePeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages) { size in
            size.width == 90 ? .avatar(30) : .avatar(.text)
        }
    }

    static func record(_ snapshot: Snapshot, peersLimit: Int, upload: Upload?, localizationRevision: Int = 0) -> Value {
        let community = snapshot.community.map { community in
            Value.record([
                "title": .string(community.title),
                "avatar": .string(FeaturePeerAvatars.name(community.id)),
                "photoCount": .int(community.photo.count),
                "adminRights": community.adminRights.map { .int(Int($0.rights.rawValue)) } ?? .null,
                "isCreator": .bool(community.flags.contains(.isCreator)),
                "banManageLinkedPeers": community.defaultBannedRights.map { .bool($0.flags.contains(.banManageLinkedPeers)) } ?? .null,
            ])
        }
        let cached = snapshot.cachedData.map { cached in
            Value.record([
                "adminsCount": cached.adminsCount.map { .int(Int($0)) } ?? .null,
                "pendingRequests": cached.pendingRequests.map { .int(Int($0)) } ?? .null,
                "kickedCount": cached.kickedCount.map { .int(Int($0)) } ?? .null,
                "links": .list(cached.linkedPeers.compactMap { linkRecord($0, snapshot: snapshot) }),
            ])
        }
        return .record([
            "community": community ?? .null,
            "cached": cached ?? .null,
            "stackScale": .double(CommunitySubjectAvatar.stackScale),
            "upload": upload.map { .record(["progress": .double($0.progress), "image": $0.image.map(Value.string) ?? .null]) } ?? .null,
            "limit": .int(peersLimit),
            "localizationRevision": .int(localizationRevision),
        ])
    }

    private static func linkRecord(_ link: CachedCommunityData.CommunityLinkedPeer, snapshot: Snapshot) -> Value? {
        guard let peer = snapshot.peers[link.peerId] else { return nil }
        let id = peer.id
        var fields: [String: Value] = [
            "id": .string(String(id.toInt64())),
            "avatar": .string(FeaturePeerAvatars.name(id)),
            "visible": link.visible.map(Value.bool) ?? .null,
            "memberCount": snapshot.memberCounts[id].map { .int(Int($0)) } ?? .null,
        ]
        switch peer {
        case let .channel(channel):
            fields["title"] = .string(channel.title)
        case let .legacyGroup(group):
            fields["title"] = .string(group.title)
        case let .community(community):
            fields["title"] = .string(community.title)
        case let .user(user):
            fields["user"] = .record([
                "firstName": user.firstName.map(Value.string) ?? .null,
                "lastName": user.lastName.map(Value.string) ?? .null,
                "phone": user.phone.map(Value.string) ?? .null,
                "anonymous": .bool(user.id.isAnonymousSavedMessages),
            ])
        case .secretChat:
            break
        }
        return .record(fields)
    }

    static func make(context: any AccountContextProtocol, communityId: PeerId) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.communityEdit])
        let avatars = avatars(context: context)
        let picked = LoomPickedImages(fallback: avatars)
        let requests = Requests()
        let peersLimit = Int(context.appConfiguration.getGeneralValue("community_peers_limit", orElse: 100))

        libraries.implementSource("communityEdit.state") { _, call, update in
            if let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) {
                screen.images = picked
            }
            context.account.viewTracker.forceUpdateCachedPeerData(peerId: communityId)
            let signal = combineLatest(snapshot(context: context, communityId: communityId), requests.upload.get())
            let disposable = (signal |> deliverOnMainQueue).start(next: { snapshot, upload in
                requests.snapshot = snapshot
                avatars.update(snapshot.peers.values.map { $0._asPeer() } + [snapshot.community].compactMap { $0 })
                update(record(snapshot, peersLimit: peersLimit, upload: upload, localizationRevision: requests.localizationRevision()))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("communityEdit.openAdmins") { _, _ in
            LoomScreens.open("community.admins", context: context, state: ["communityId": .string(String(communityId.toInt64()))], presentation: .push)
        }
        libraries.implementAction("communityEdit.openPendingRequests") { _, _ in
            LoomScreens.open("community.requests", context: context, native: ["communityId": communityId], presentation: .modal)
        }
        libraries.implementAction("communityEdit.openRemovedUsers") { _, _ in
            LoomScreens.open("peer.blocklist", context: context, native: ["peerId": communityId], presentation: .push)
        }
        libraries.implementAction("communityEdit.pickChat") { args, call in
            let excluded = requests.snapshot.cachedData?.linkedPeers.map(\.peerId) ?? []
            let signal = (AppActions.perform(.communitySelectChatToAdd, context, (args[0].text, excluded)) ?? .single([])) |> take(1) |> deliverOnMainQueue
            requests.picker.set(signal.start(next: { ids in
                if let id = ids.first {
                    call.send("communityEditChatPicked", [.string(String(id.toInt64()))])
                }
            }))
        }
        libraries.implementAction("communityEdit.openAddChat") { args, _ in
            guard let id = Int64(args[0].text) else { return }
            LoomScreens.open("community.add", context: context, state: ["communityId": .string(String(communityId.toInt64())), "peerId": .string(String(id))], presentation: .modal, onResult: { _ in
                context.account.viewTracker.forceUpdateCachedPeerData(peerId: communityId)
            })
        }
        libraries.implementAction("communityEdit.removeChat") { [requests] args, call in
            let id = args[0]
            guard let value = Int64(id.text), requests.snapshot.isAdmin,
                  requests.snapshot.cachedData?.linkedPeers.contains(where: { $0.peerId == PeerId(value) }) == true else {
                call.send("communityEditRemoved", [id, .bool(false)])
                return
            }
            let peerId = PeerId(value)
            let request = MetaDisposable()
            requests.removals.set(request, forKey: peerId)
            let signal = context.engine.peers.toggleCommunityPeerLink(communityId: communityId, peerId: peerId, action: .unlink)
            request.set((signal |> deliverOnMainQueue).start(error: { [weak requests] _ in
                requests?.removals.set(nil, forKey: peerId)
                call.send("communityEditRemoved", [id, .bool(false)])
            }, completed: { [weak requests] in
                requests?.removals.set(nil, forKey: peerId)
                context.account.viewTracker.forceUpdateCachedPeerData(peerId: communityId)
                call.send("communityEditRemoved", [id, .bool(true)])
            }))
        }
        libraries.implementAction("communityEdit.deleteCommunity") { _, call in
            guard requests.snapshot.isCreator else {
                call.send("communityEditDeleted", [.bool(false)])
                return
            }
            let signal = context.engine.peers.deleteChannel(peerId: communityId) |> deliverOnMainQueue
            requests.deleting.set(signal.start(error: { _ in
                call.send("communityEditDeleted", [.bool(false)])
            }, completed: {
                _ = context.engine.peers.joinedCommunities().start()
                call.send("communityEditDeleted", [.bool(true)])
            }))
        }
        libraries.implementAction("communityEdit.save") { args, call in
            guard let community = requests.snapshot.community else {
                call.send("communityEditSaved", [.bool(false)])
                return
            }
            let title = args[0].asString
            let adminsOnly = args[1] == .null ? nil : args[1].isTruthy
            let titleResult: Signal<Bool, NoError>
            if let title, title != community.title {
                titleResult = (context.engine.peers.updatePeerTitle(peerId: communityId, title: title)
                    |> mapToSignal { _ in Signal<Bool, UpdatePeerTitleError>.complete() }
                    |> then(.single(true)))
                    |> `catch` { _ in .single(false) }
            } else {
                titleResult = .single(true)
            }
            let saved = titleResult |> mapToSignal { success -> Signal<Bool, NoError> in
                guard success, let adminsOnly else { return .single(success) }
                let existing = community.defaultBannedRights
                var flags = existing?.flags ?? []
                if adminsOnly {
                    flags.insert(.banManageLinkedPeers)
                } else {
                    flags.remove(.banManageLinkedPeers)
                }
                let rights = TelegramChatBannedRights(flags: flags, untilDate: existing?.untilDate ?? Int32.max)
                let confirmed = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: communityId)) |> map { peer in
                    guard case let .community(updated)? = peer else { return false }
                    return CommunityAddChatsMode(defaultBannedRights: updated.defaultBannedRights) == (adminsOnly ? .onlyAdmins : .allMembers)
                }
                return (context.engine.peers.updateDefaultChannelMemberBannedRights(peerId: communityId, rights: rights)
                    |> mapToSignal { (_: Never) -> Signal<Bool, NoError> in .complete() })
                    |> then(confirmed)
            }
            requests.saving.set((saved |> deliverOnMainQueue).start(next: { success in
                call.send("communityEditSaved", [.bool(success)])
            }))
        }
        libraries.implementAction("communityEdit.pickPhoto") { _, call in
            pickPhoto(context: context, communityId: communityId, requests: requests, picked: picked, call: call)
        }
        libraries.implementAction("communityEdit.cancelPhotoUpload") { _, _ in
            requests.photo.set(nil)
            finishUpload(requests: requests, picked: picked)
        }
        return libraries
    }

    private static func snapshot(context: any AccountContextProtocol, communityId: PeerId) -> Signal<Snapshot, NoError> {
        let community = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: communityId))
        let cached = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.CachedData(id: communityId))
            |> map { $0 as? CachedCommunityData }
        let linked = cached
            |> map { $0?.linkedPeers.map(\.peerId) ?? [] }
            |> distinctUntilChanged
            |> mapToSignal { ids -> Signal<([PeerId: EnginePeer], [PeerId: Int32]), NoError> in
                guard !ids.isEmpty else { return .single(([:], [:])) }
                for id in ids {
                    context.account.viewTracker.forceUpdateCachedPeerData(peerId: id)
                }
                return combineLatest(
                    context.engine.data.subscribe(EngineDataMap(ids.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0) })),
                    context.engine.data.subscribe(EngineDataMap(ids.map { TelegramEngine.EngineData.Item.Peer.CachedData(id: $0) }))
                ) |> map { peers, cachedData in
                    var resolved: [PeerId: EnginePeer] = [:]
                    var counts: [PeerId: Int32] = [:]
                    for id in ids {
                        resolved[id] = peers[id] ?? nil
                        if let channel = (cachedData[id] ?? nil) as? CachedChannelData {
                            counts[id] = channel.participantsSummary.memberCount
                        } else if let group = (cachedData[id] ?? nil) as? CachedGroupData, let participants = group.participants {
                            counts[id] = Int32(participants.participants.count)
                        }
                    }
                    return (resolved, counts)
                }
            }
        return combineLatest(community, cached, linked) |> map { peer, data, linked in
            let community: TelegramCommunity?
            if case let .community(value) = peer { community = value } else { community = nil }
            return Snapshot(community: community, cachedData: data, peers: linked.0, memberCounts: linked.1)
        }
    }

    private static func finishUpload(requests: Requests, picked: LoomPickedImages) {
        if let image = requests.current?.image { picked.remove(image) }
        requests.setUpload(nil)
    }

    private static func pickPhoto(context: any AccountContextProtocol, communityId: PeerId, requests: Requests, picked: LoomPickedImages, call: LoomCall) {
        FeatureFilePanelsHooks.filePanel(with: FeatureFilePanelsHooks.photoExts, allowMultiple: false, canChooseDirectories: false, for: context.window, completion: { [weak requests, weak picked] paths in
            guard let requests, let picked, let path = paths?.first else { return }
            finishUpload(requests: requests, picked: picked)
            let prepared = AppActions.perform(.communityPreparePhotoToTemp, context, URL(fileURLWithPath: path)) ?? .single(nil)
            requests.photo.set((prepared |> deliverOnMainQueue).start(next: { [weak requests] tempPath in
                guard let requests else {
                    if let tempPath { removeFile(at: tempPath) }
                    return
                }
                guard let tempPath else {
                    call.send("communityEditPhotoFailed", [])
                    return
                }
                AppActions.perform(.communityCropImage, context, (URL(fileURLWithPath: tempPath), { [weak requests, weak picked] url in
                    guard let requests, let picked else { return }
                    uploadPhoto(context: context, communityId: communityId, path: url.path, requests: requests, picked: picked, call: call)
                }, {
                    removeFile(at: tempPath)
                }))
            }))
        })
    }

    private static func uploadPhoto(context: any AccountContextProtocol, communityId: PeerId, path: String, requests: Requests, picked: LoomPickedImages, call: LoomCall) {
        let signal = (AppActions.perform(.communityDecodePhoto, context, URL(fileURLWithPath: path)) ?? .single(nil))
            |> deliverOnMainQueue
            |> map { [weak requests, weak picked] image -> TelegramMediaResource in
                if let requests, let picked {
                    if let previous = requests.current?.image { picked.remove(previous) }
                    let name = image?._cgImage.map { picked.add($0) }
                    requests.setUpload(Upload(progress: 0, image: name))
                }
                return LocalFileReferenceMediaResource(localFilePath: path, randomId: arc4random64())
            }
            |> castError(UploadPeerPhotoError.self)
            |> mapToSignal { resource -> Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError> in
                context.engine.peers.updatePeerPhoto(peerId: communityId,
                    photo: context.engine.peers.uploadedPeerPhoto(resource: EngineMediaResource(resource)),
                    mapResourceToAvatarSizes: { resource, representations in
                        AppActions.perform(.communityMapAvatarSizes, context, (resource, representations)) ?? .single([:])
                    })
            }
        requests.photo.set((signal |> deliverOnMainQueue).start(next: { [weak requests, weak picked] status in
            guard let requests, let picked else { return }
            switch status {
            case .complete:
                finishUpload(requests: requests, picked: picked)
            case let .progress(progress):
                if var upload = requests.current {
                    upload.progress = Double(progress)
                    requests.setUpload(upload)
                }
            }
        }, error: { [weak requests, weak picked] _ in
            if let requests, let picked { finishUpload(requests: requests, picked: picked) }
            call.send("communityEditPhotoFailed", [])
        }, completed: { [weak requests, weak picked] in
            if let requests, let picked { finishUpload(requests: requests, picked: picked) }
        }))
    }
}
