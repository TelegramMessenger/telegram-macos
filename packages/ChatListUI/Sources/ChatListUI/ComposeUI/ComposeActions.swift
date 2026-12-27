import AppAnalytics
import Foundation
import LoomCore
import SwiftSignalKit
import Postbox

import LoomUI; import FoundationUtils
import InAppSettings
import ChatModeTypes; import FeatureNavigation; import LockdownDialogs; import TelegramCore; import TelegramScreenBackend
import TelegramContext
import TelegramUtils
import InputDataUI


public extension AccountContextProtocol {
    func composeCreateGroup() { isFrozen ? freezeAlert() : createGroup(with: self) }
    func composeCreateChannel() { isFrozen ? freezeAlert() : createChannel(with: self) }

    func composeCreateSecretChat() {
        guard !isFrozen else { return freezeAlert() }
        let window = window, engine = engine, postbox = account.postbox
        let select = LoomPeerPicker.present(window: window, context: self, title: L.compose.selectSecretChat, limit: 1, confirmation: { peerIds in
            guard let peerId = peerIds.first else { return .single(false) }
            return postbox.loadedPeerWithId(peerId) |> deliverOnMainQueue |> mapToSignal { LoomAppUI.confirmed(L.compose.confirmStartSecretChat($0.displayTitle), for: window) }
        })
        let authorized = select |> mapToSignal { peerIds -> Signal<PeerId, NoError> in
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

public func createGroup<Context: AccountContextProtocol>(with context: Context, selectedPeers:Set<PeerId> = Set()) {
    weak var navigation: LoomNavigationHost?
    guard let members = LoomScreens.controller("create.group.members", context: context,
        state: ["initialPeers": .list(selectedPeers.map { .string(String($0.toInt64())) })],
        native: ["title": L.compose.selectUsers, "okTitle": L.compose.next], onResult: { value in
            guard let ids = value.asList else { return }
            startGroupCreation(with: context, selectedPeers: ids.compactMap { Int64($0.text).map(PeerId.init) }, requires: [], reportErrors: true, navigation: navigation, onCreate: { _ in })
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

private func pushGroupCreation(context: any AccountContextProtocol, navigation: LoomNavigationHost? = nil, members: [PeerId], name: String = "", requires: CreateGroupRequires = [], supergroup: Bool = false, reportErrors: Bool = false, created: @escaping (PeerId?) -> Void) -> Bool {
    let flow = AnalyticsFlow<AnalyticsFlows.CreateGroup>(engine: context.engine)
    let ids = Value.list(members.map { .string(String($0.toInt64())) })
    guard let page = LoomScreens.controller("group.create", context: context, state: [
        "name": .string(name), "reportErrors": .bool(reportErrors), "peerIds": ids, "initialPeers": ids,
        "requiresUsername": .bool(requires.contains(.username)), "requiresForum": .bool(requires.contains(.forum)),
        "supergroup": .bool(supergroup)
    ], native: ["publish": { (result: Value) in
        if let step = result.asString.flatMap(AnalyticsFlows.CreateGroup.Step.init(rawValue:)) {
            flow.step(step)
        } else if case let .list(values) = result, let raw = values.first.flatMap({ Int64($0.text) }) {
            let id = PeerId(raw)
            flow.finish(.success)
            created(id)
        } else if result == .null { created(nil) }
    }]) as? LoomScreenController else { return false }
    (navigation ?? context.bindings.rootNavigation()).push(page)
    return true
}

public func createGroupDirectly<Context: AccountContextProtocol>(with context: Context, selectedPeers: [PeerId] = [], requires: CreateGroupRequires = [], onCreate: @escaping (PeerId) -> Void = { _ in }) {
    startGroupCreation(with: context, selectedPeers: selectedPeers, requires: requires, reportErrors: false, onCreate: onCreate)
}

private func startGroupCreation<Context: AccountContextProtocol>(with context: Context, selectedPeers: [PeerId], requires: CreateGroupRequires, reportErrors: Bool, navigation: LoomNavigationHost? = nil, onCreate: @escaping (PeerId) -> Void) {
    _ = pushGroupCreation(context: context, navigation: navigation, members: selectedPeers, requires: requires, reportErrors: reportErrors, created: { [weak navigation] peerId in
        guard let peerId else { return }
        presentedModally(navigation, context: context)?.modal?.close()
        context.openChat(.peer(peerId))
        onCreate(peerId)
    })
}

public func createSupergroup<Context: AccountContextProtocol>(with context: Context, defaultText: String = "") -> Signal<PeerId?, NoError> {
    let created = ValuePipe<PeerId?>()
    guard pushGroupCreation(context: context, members: [], name: defaultText, supergroup: true, created: { created.putNext($0) }) else { return .single(nil) }
    return created.signal()
}

public func createChannel<Context: AccountContextProtocol>(with context: Context) {
    weak var navigation: LoomNavigationHost?
    let show: (LoomScreenHost) -> Void = { controller in
        if let navigation { navigation.push(controller) } else { navigation = showCompose(controller, skinPresentation: "channel.create", context: context) }
    }
    let onComplete: (PeerId) -> Void = { peerId in
        FastSettings.markChannelIntroHasSeen()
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
    guard FastSettings.needShowChannelIntro, let intro = LoomScreens.controller("compose.channel_intro", context: context) as? LoomScreenController else { return create() }
    intro.onEvent = { name, _ in
        if name == "next" { create() }
    }
    show(intro)
}
