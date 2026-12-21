import AppAnalytics
import Foundation
import LoomCore
import SwiftSignalKit
import Postbox

import LoomAppKit; import FoundationUtils
import InAppSettings
import TelegramContext
import TelegramUtils
import InputDataUI


public func createGroup<Context: AccountContextProtocol>(with context: Context, selectedPeers:Set<PeerId> = Set()) {
    let selectedPromise: Promise<[PeerId]> = Promise()
    guard let selectController = AppActions.perform(.composeMakeNewGroupSelectPeersController, context, (L.compose.selectUsers, L.compose.next, selectedPeers, { peerIds in
        selectedPromise.set(.single(peerIds))
    })).flatMap({ $0 }) else {
        return
    }
    let navigation = showCompose(selectController, skinPresentation: "group.create", context: context)
    _ = completion(of: selectedPromise, until: selectController).start(next: { [weak navigation] peerIds in
        startGroupCreation(with: context, selectedPeers: peerIds, requires: [], reportErrors: true, navigation: navigation, onCreate: { _ in })
    })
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

private func groupCreationPage(context: any AccountContextProtocol, members: [PeerId], name: String = "", requires: CreateGroupRequires = [], supergroup: Bool = false, reportErrors: Bool = false, created: @escaping (PeerId?) -> Void) -> LoomScreenController? {
    let flow = AnalyticsFlow<AnalyticsFlows.CreateGroup>(engine: context.engine)
    let ids = Value.list(members.map { .string(String($0.toInt64())) })
    return LoomScreens.controller("group.create", context: context, state: [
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
    }]) as? LoomScreenController
}

public func createGroupDirectly<Context: AccountContextProtocol>(with context: Context, selectedPeers: [PeerId] = [], requires: CreateGroupRequires = [], onCreate: @escaping (PeerId) -> Void = { _ in }) {
    startGroupCreation(with: context, selectedPeers: selectedPeers, requires: requires, reportErrors: false, onCreate: onCreate)
}

private func startGroupCreation<Context: AccountContextProtocol>(with context: Context, selectedPeers: [PeerId], requires: CreateGroupRequires, reportErrors: Bool, navigation: LoomNavigationHost? = nil, onCreate: @escaping (PeerId) -> Void) {
    guard let chooseName = groupCreationPage(context: context, members: selectedPeers, requires: requires, reportErrors: reportErrors, created: { [weak navigation] peerId in
        guard let peerId else { return }
        presentedModally(navigation, context: context)?.modal?.close()
        AppActions.perform(.composeNavigateToChat, context, (context.bindings.rootNavigation(), .peer(peerId)))
        onCreate(peerId)
    }) else { return }
    (navigation ?? context.bindings.rootNavigation()).push(chooseName)
}

public func createSupergroup<Context: AccountContextProtocol>(with context: Context, defaultText: String = "") -> Signal<PeerId?, NoError> {
    let created = ValuePipe<PeerId?>()
    guard let chooseName = groupCreationPage(context: context, members: [], name: defaultText, supergroup: true, created: { created.putNext($0) }) else { return .single(nil) }
    context.bindings.rootNavigation().push(chooseName)
    return created.signal()
}

public func createChannel<Context: AccountContextProtocol>(with context: Context) {
    
    let introNext: Promise<Void> = Promise()
    let intro = FastSettings.needShowChannelIntro ? LoomScreens.controller("compose.channel_intro", context: context) as? LoomScreenController : nil
    intro?.onEvent = { name, _ in
        if name == "next" { introNext.set(.single(())) }
    }
    weak var navigation: LoomNavigationHost?
    let show: (LoomScreenHost) -> Void = { controller in
        if let navigation { navigation.push(controller) } else { navigation = showCompose(controller, skinPresentation: "channel.create", context: context) }
    }
    if let intro {
        show(intro)
    }
    
    let introCompletion: Signal<Void, NoError> = intro.map { completion(of: introNext, until: $0) } ?? Signal<Void, NoError>.single(Void())
    
    let promise: Promise<PeerId?> = Promise()
    let closedBeforeCreate = DisposableSet()
    var channelCreated = false
    
    let create = introCompletion |> mapToSignal { () -> Signal<PeerId?, NoError> in
        let onComplete: (PeerId) -> Void = { peerId in
            channelCreated = true
            FastSettings.markChannelIntroHasSeen()
            let root = context.bindings.rootNavigation()
            let flow = presentedModally(navigation, context: context) ?? root
            root.removeAll()
            
            var chat = AppActions.perform(.composeMakeChatController, context, peerId)
            guard chat != nil, let channelVisibility = AppActions.perform(.composeMakeChannelVisibilityController, context, (peerId, true, true)) ?? nil else {
                closedBeforeCreate.dispose()
                return
            }
            var visibility: LoomScreenHost? = channelVisibility.controller

            chat!.navigationController = root
            visibility!.navigationController = flow
            
            chat!.loadViewIfNeeded(root.bounds)
            visibility!.loadViewIfNeeded(flow.bounds)
            
            
            
            let chatSignal = chat!.ready.get() |> filter { $0 } |> take(1) |> ignoreValues
            let visibilitySignal = visibility!.ready.get() |> filter { $0 } |> take(1) |> ignoreValues

            _ = combineLatest(queue: .mainQueue(), chatSignal, visibilitySignal).start(completed: {
                root.push(chat!)
                flow.push(visibility!)

                chat = nil
                visibility = nil
            })
           
            promise.set(channelVisibility.completion |> map { _ in return peerId })
        }
        guard let create = LoomScreens.controller("channel.create", context: context, native: ["onComplete": onComplete]) as? LoomScreenHost else { return .complete() }
        let createDeinit = create.onDeinit
        create.onDeinit = {
            createDeinit?()
            DispatchQueue.main.async {
                if !channelCreated {
                    closedBeforeCreate.dispose()
                }
            }
        }
        show(create)
        let result = promise.get() |> take(1)
        return Signal { subscriber in
            let disposable = result.start(next: { peerId in
                subscriber.putNext(peerId)
            }, completed: {
                subscriber.putCompletion()
            })
            closedBeforeCreate.add(ActionDisposable {
                disposable.dispose()
                subscriber.putCompletion()
            })
            return disposable
        }
    }
    
    _ = create.start(next: { peerId in
        let modal = presentedModally(navigation, context: context)
        modal?.modal?.close()
        if let peerId = peerId {
            AppActions.perform(.composeNavigateToChat, context, (context.bindings.rootNavigation(), .peer(peerId)))
        } else if modal == nil {
            context.bindings.rootNavigation().close()
        }
    })
}


private func completion<T>(of promise: Promise<T>, until controller: LoomScreenHost) -> Signal<T, NoError> {
    let signal = promise.get()
    return Signal { [weak controller] subscriber in
        let disposable = signal.start(next: { value in
            subscriber.putNext(value)
        })
        controller?.onDeinit = {
            disposable.dispose()
            subscriber.putCompletion()
        }
        return disposable
    }
}
