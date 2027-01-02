import AppAnalytics
import Foundation
import LoomApp
import SwiftSignalKit
import TelegramCore

import FoundationUtils
import InAppSettings
import ChatModeTypes; import FeatureNavigation; import LockdownDialogs; import TelegramCore; import TelegramScreenBackend
import TelegramContext
import TelegramUtils
import InputDataUI


public extension AccountContextProtocol {
    func composeCreateGroup() { isFrozen ? freezeAlert() : LoomSkinHost.token("accountInfoLayout", screen: "group.create") == 1 ? createGroupDirectly(with: self) : createGroup(with: self) }
    func composeCreateChannel() { isFrozen ? freezeAlert() : createChannel(with: self) }

    func composeCreateSecretChat() {
        guard !isFrozen else { return freezeAlert() }
        let window = window, engine = engine
        let select = LoomPeerPicker.present(window: window, context: self, title: L.compose.selectSecretChat, limit: 1, confirmation: { peerIds in
            guard let peerId = peerIds.first else { return .single(false) }
            return engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> filter { $0 != nil } |> take(1) |> deliverOnMainQueue |> mapToSignal { LoomAppUI.confirmed(L.compose.confirmStartSecretChat($0?._asPeer().displayTitle ?? ""), for: window) }
        })
        let authorized = select |> mapToSignal { peerIds -> Signal<EnginePeer.Id, NoError> in
            guard let peerId = peerIds.first else { return .complete() }
            return confirmLockdownChatSignal(context: self, peerId: peerId, scope: .extended) |> filter { $0 } |> map { _ in peerId }
        }
        _ = (authorized |> castError(CreateSecretChatError.self) |> mapToSignal { engine.peers.createSecretChat(peerId: $0) } |> deliverOnMainQueue).start(next: { [weak self] peerId in
            self?.pushChat(peerId)
        }, error: { [weak self] error in
            switch error {
            case .generic: LoomAppUI.toast(L.unscoped.unknownError, for: window)
            case .limitExceeded: LoomAppUI.toast(L.login.floodWait, for: window)
            case let .premiumRequired(peer):
                LoomAppUI.toast(L.chat.secretChatPremiumRequired(peer._asPeer().compactDisplayTitle), button: L.alert.learnMore, for: window, callback: { _ in self?.showPremium() })
            }
        })
    }
}

public func createGroup<Context: AccountContextProtocol>(with context: Context) {
    weak var navigation: LoomNavigationHost?
    guard let members = LoomScreens.controller("create.group.members", context: context,
        state: ["initialPeers": .list([])],
        native: ["title": L.compose.selectUsers, "okTitle": L.compose.next], onResult: { value in
            guard let ids = value.asList else { return }
            createGroupDirectly(with: context, selectedPeers: ids.compactMap { Int64($0.text).map(EnginePeer.Id.init) }, navigation: navigation)
        }) as? LoomScreenController else { return }
    navigation = showCompose(members, skinPresentation: "group.create", context: context)
}

private func showCompose(_ controller: LoomScreenHost, skinPresentation id: String, context: any AccountContextProtocol) -> LoomNavigationHost {
    if LoomSkinHost.present(id, controller: controller, in: context.window), let navigation = controller.navigationController {
        return navigation
    }
    let root = context.bindings.rootNavigation()
    root.push(controller)
    return root
}

private func presentedModally(_ navigation: LoomNavigationHost?, context: any AccountContextProtocol) -> LoomNavigationHost? {
    guard let navigation, navigation !== context.bindings.rootNavigation(), navigation.modal != nil else { return nil }
    return navigation
}

private func pushGroupCreation(context: any AccountContextProtocol, navigation: LoomNavigationHost? = nil, members: [EnginePeer.Id], name: String = "", requires: CreateGroupRequires = [], supergroup: Bool = false, created: @escaping (EnginePeer.Id) -> Void) {
    let flow = AnalyticsFlow<AnalyticsFlows.CreateGroup>(engine: context.engine)
    let ids = Value.list(members.map { .string(String($0.toInt64())) })
    guard let page = LoomScreens.controller("group.create", context: context, state: [
        "name": .string(name), "peerIds": ids, "initialPeers": ids,
        "requiresUsername": .bool(requires.contains(.username)), "requiresForum": .bool(requires.contains(.forum)),
        "supergroup": .bool(supergroup)
    ], native: ["publish": { (result: Value) in
        if let step = result.asString.flatMap(AnalyticsFlows.CreateGroup.Step.init(rawValue:)) {
            flow.step(step)
        } else if case let .list(values) = result, let raw = values.first.flatMap({ Int64($0.text) }) {
            flow.finish(.success)
            created(EnginePeer.Id(raw))
        }
    }]) as? LoomScreenController else { return }
    (navigation ?? context.bindings.rootNavigation()).push(page)
}

public func createGroupDirectly<Context: AccountContextProtocol>(with context: Context, selectedPeers: [EnginePeer.Id] = [], requires: CreateGroupRequires = [], navigation: LoomNavigationHost? = nil, onCreate: @escaping (EnginePeer.Id) -> Void = { _ in }) {
    pushGroupCreation(context: context, navigation: navigation, members: selectedPeers, requires: requires, created: { [weak navigation] peerId in
        presentedModally(navigation, context: context)?.modal?.close()
        context.openChat(.peer(peerId))
        onCreate(peerId)
    })
}

public func createSupergroup<Context: AccountContextProtocol>(with context: Context, defaultText: String, onCreate: @escaping (EnginePeer.Id) -> Void) {
    pushGroupCreation(context: context, members: [], name: defaultText, supergroup: true, created: onCreate)
}

public func createChannel<Context: AccountContextProtocol>(with context: Context) {
    weak var navigation: LoomNavigationHost?
    let show: (LoomScreenHost) -> Void = { controller in
        if let navigation { navigation.push(controller) } else { navigation = showCompose(controller, skinPresentation: "channel.create", context: context) }
    }
    let onComplete: (EnginePeer.Id) -> Void = { peerId in
        DeviceSettings.markChannelIntroHasSeen()
        let root = context.bindings.rootNavigation(), flow = presentedModally(navigation, context: context) ?? root
        root.removeAll()
        guard let chat = LoomScreens.controller("chat.screen", context: context, state: ["peerId": .int(Int(peerId.toInt64()))]) as? LoomScreenController,
              let visibility = LoomScreens.controller("channel.visibility", context: context, state: ["peerId": .string(String(peerId.toInt64())), "isChannel": true, "isNew": true], onResult: { _ in
                  presentedModally(navigation, context: context)?.modal?.close()
                  context.openChat(.peer(peerId))
              }) as? LoomScreenHost else { return }
        chat.navigationController = root
        visibility.navigationController = flow
        chat.loadViewIfNeeded(root.bounds)
        visibility.loadViewIfNeeded(flow.bounds)
        let ready = [chat.ready.get(), visibility.ready.get()].map { $0 |> filter { $0 } |> take(1) |> ignoreValues }
        _ = combineLatest(queue: .mainQueue(), ready).start(completed: {
            root.push(chat)
            flow.push(visibility)
        })
    }
    let create = {
        if let page = LoomScreens.controller("channel.create", context: context, native: ["onComplete": onComplete]) as? LoomScreenHost { show(page) }
    }
    guard DeviceSettings.needShowChannelIntro, LoomSkinHost.token("accountInfoLayout", screen: "channel.create") != 1, let intro = LoomScreens.controller("compose.channel_intro", context: context) as? LoomScreenController else { return create() }
    intro.onEvent = { name, _ in
        if name == "next" { create() }
    }
    show(intro)
}
