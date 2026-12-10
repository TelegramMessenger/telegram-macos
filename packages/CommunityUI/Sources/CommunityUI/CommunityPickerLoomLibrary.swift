import Cocoa
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit

public enum CommunityPickerLoomLibrary {
    public static func install(_ libraries: LoomLibraries) {
        libraries.implementSource("community.linkTargets") { _, call, update in
            guard let view = call.origin as? NSView,
                  let context = LoomScreenController.owner(of: view)?.account as? any AccountContextProtocol else { return {} }

            let targets = context.engine.peers.updatedCommunitiesState()
                |> mapToSignal { state -> Signal<(ids: [Value], details: [String: Value]), NoError> in
                    let ids = state.communityIds ?? []
                    guard !ids.isEmpty else { return .single(([], [:])) }
                    for id in ids {
                        context.account.viewTracker.forceUpdateCachedPeerData(peerId: id)
                    }
                    return combineLatest(
                        context.engine.data.subscribe(EngineDataMap(ids.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0) })),
                        context.engine.data.subscribe(EngineDataMap(ids.map { TelegramEngine.EngineData.Item.Peer.CachedData(id: $0) }))
                    ) |> map { peers, cachedData in
                        linkTargets(ids: ids, peers: peers, cachedData: cachedData)
                    }
                }
            let subscription = (targets |> deliverOnMainQueue).start(next: { targets in
                let limit = Int(context.appConfiguration.getGeneralValue("community_peers_limit", orElse: 100))
                update(.record([
                    "ids": .list(targets.ids),
                    "details": .record(targets.details),
                    "limit": .int(limit),
                ]))
            })
            let refresh = context.engine.peers.joinedCommunities().start()
            return {
                subscription.dispose()
                refresh.dispose()
            }
        }
    }

    public static func make(context: any AccountContextProtocol, peerId: PeerId) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.community])
        var avatar: CommunitySubjectAvatar?

        libraries.implementSource("community.linkSubject") { [weak context] _, call, update in
            guard let context, let view = call.origin as? NSView,
                  let screen = LoomScreenController.owner(of: view) else { return {} }
            let images: CommunitySubjectAvatar
            if let avatar {
                images = avatar
            } else {
                images = CommunitySubjectAvatar(account: context.account, fallback: screen.images)
                avatar = images
                screen.images = images
            }
            let disposable = (context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
                |> deliverOnMainQueue).start(next: { peer in
                    update(linkSubject(peer: peer, avatar: images.update(peer?._asPeer()), stackScale: CommunitySubjectAvatar.stackScale))
                })
            return { disposable.dispose() }
        }

        libraries.implementAction("community.openCreate") { [weak context] _, call in
            guard let context, let completed = completion(for: call) else { return }
            LoomScreens.open("community.create", context: context, state: ["peerId": .string(String(peerId.toInt64()))], presentation: .modal, onResult: { _ in completed() })
        }
        libraries.implementAction("community.openAdd") { [weak context] args, call in
            guard let context, let completed = completion(for: call),
                  let id = args.first.flatMap({ Int64($0.text) }) else { return }
            LoomScreens.open("community.add", context: context, state: ["communityId": .string(String(id)), "peerId": .string(String(peerId.toInt64()))], presentation: .modal, onResult: { _ in completed() })
        }
        return libraries
    }

    static func linkTargets(ids: [PeerId], peers: [PeerId: EnginePeer?], cachedData: [PeerId: CachedPeerData?]) -> (ids: [Value], details: [String: Value]) {
        var orderedIds: [Value] = []
        var details: [String: Value] = [:]
        orderedIds.reserveCapacity(ids.count)
        details.reserveCapacity(ids.count)
        for id in ids {
            let key = String(id.toInt64())
            orderedIds.append(.string(key))
            guard details[key] == nil, case let .community(community)? = peers[id] ?? nil else { continue }
            let cache = (cachedData[id] ?? nil) as? CachedCommunityData
            details[key] = .record([
                "canManage": .bool(community.hasPermission(.manageLinkedPeers)),
                "linkedCount": cache.map { .int($0.linkedPeers.count) } ?? .null,
            ])
        }
        return (orderedIds, details)
    }

    static func linkSubject(peer: EnginePeer?, avatar: String, stackScale: Double) -> Value {
        let isBroadcast: Bool
        if case let .channel(channel) = peer, case .broadcast = channel.info {
            isBroadcast = true
        } else {
            isBroadcast = false
        }
        let isUser: Bool
        if case .user = peer {
            isUser = true
        } else {
            isUser = false
        }
        return .record([
            "isBroadcast": .bool(isBroadcast),
            "isUser": .bool(isUser),
            "avatar": .string(avatar),
            "stackScale": .double(stackScale),
        ])
    }

    private static func completion(for call: LoomCall) -> (() -> Void)? {
        guard let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) else { return nil }
        return { [weak screen] in
            guard let screen, screen.navigationController?.controller === screen else { return }
            call.send("linkFinished", [])
        }
    }
}

final class CommunitySubjectAvatar: LoomImageSource {
    static let stackScale: Double = {
        guard let data = NSImage(named: "Icon_Community_AvatarStack")?.tiffRepresentation,
              let image = NSBitmapImageRep(data: data), image.pixelsWide > 1, image.pixelsHigh > 1 else { return 1.5 }
        let samples = stride(from: 0, to: image.pixelsHigh, by: 2).flatMap { y in
            stride(from: 0, to: image.pixelsWide, by: 2).map { x in
                (x: x, alpha: image.colorAt(x: x, y: y)?.alphaComponent ?? 0)
            }
        }
        guard let maxAlpha = samples.map(\.alpha).max(), maxAlpha > 0 else { return 1.5 }
        let front = samples.filter { $0.alpha >= maxAlpha * 0.9 }.map(\.x)
        guard let left = front.min(), let right = front.max(), right > left else { return 1.5 }
        return Double(image.pixelsWide) / Double(right - left)
    }()

    private let account: Account
    private let fallback: LoomImageSource?
    private var peer: Peer?
    private var name = ""

    init(account: Account, fallback: LoomImageSource?) {
        self.account = account
        self.fallback = fallback
    }

    func update(_ peer: Peer?) -> String {
        guard let peer else {
            self.peer = nil
            name = ""
            return name
        }
        if self.peer?.isEqual(peer) != true {
            self.peer = peer
            name = "communitySubject:" + UUID().uuidString
        }
        return name
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix("communitySubject:") || fallback?.handles(name) == true
    }

    func appliesTransforms(_ name: String) -> Bool {
        !name.hasPrefix("communitySubject:") && fallback?.appliesTransforms(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        fallback?.loadImage(name, size: size, scale: scale, options: options, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix("communitySubject:") else {
            return fallback?.loadImage(name, size: size, scale: scale, update: update)
        }
        guard name == self.name, let peer else { return nil }
        let signal: Signal<(CGImage?, Bool), NoError>
        if let user = peer as? TelegramUser, user.firstName == nil && user.lastName == nil {
            let icon = theme.icons.deletedAccount
            let iconSize = icon.backingSize.aspectFitted(NSMakeSize(min(50, size.width - 20), min(50, size.height - 20)))
            let colors = theme.colors.peerColors(Int(peer.id.id._internalGetInt64Value() % 7))
            signal = generateEmptyPhoto(size, type: .icon(colors: colors, icon: icon, iconSize: iconSize, cornerRadius: nil), bubble: peer.isMonoForum) |> map { ($0, false) }
        } else {
            let photo: PeerPhoto = .peer(peer, peer.smallProfileImage, peer.namePeerColor, TelegramUtilsHooks.shared.peerLetters(peer), nil, nil)
            signal = peerAvatarImage(account: account, photo: photo, displayDimensions: size, scale: scale, font: .avatar(24), forceForum: true)
        }
        let disposable = (signal |> deliverOnImageDisplayQueue).start(next: { image, animated in update(image, animated) })
        return LoomImageRequest { disposable.dispose() }
    }
}
