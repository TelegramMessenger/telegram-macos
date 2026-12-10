import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import FeatureNavigation
import InputDataUI
import Localization
import TelegramContext
import TelegramUtils
import AlertsUI
import AppAnalytics
import LoomCore


private struct State : Equatable {
    var enabled: Bool?
    var defaultValue: Bool = false
    var isGroup: Bool = false
    var linkedDiscussionPeerId: PeerId?
    var peerTitle: String = ""
    var peerHasAdminRights: Bool = false
    var peerHasPinPermission: Bool = false
}

private final class PreHistoryScreenController: LoomScreenController {
    override var removeAfterDisapper: Bool { true }
}

public func PreHistorySettingsController(context: any AccountContextProtocol, peerId: PeerId, onComplete: @escaping (PeerId?) -> Void) -> ViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI,
          let controller = try? PreHistoryScreenController(.bundled(id: "peerinfo.prehistory", bundle: .module), environment: environment, titleKey: "PeerInfo.PreHistory") else {
        return nil
    }
    controller.doneTitleKey = "Navigation.Done"

    let actionsDisposable = DisposableSet()

    let stateValue = Atomic(value: State())
    let render: (State) -> Void = { [weak controller] state in
        controller?.set("visible", .bool(state.enabled ?? state.defaultValue))
        controller?.set("group", .bool(state.isGroup))
    }
    let updateState: ((State) -> State) -> Void = { f in
        render(stateValue.modify(f))
    }
    updateState { $0 }

    var close: (() -> Void)? = nil
    var completionFired = false
    let fireCompletion: (PeerId?) -> Void = { resultPeerId in
        guard !completionFired else { return }
        completionFired = true
        onComplete(resultPeerId)
    }

    let select: (Bool) -> Void = { enabled in
        updateState { current in
            var current = current
            current.enabled = enabled
            return current
        }
    }

    actionsDisposable.add((context.account.postbox.peerView(id: peerId) |> deliverOnMainQueue).start(next: { peerView in
        updateState { current in
            var current = current
            let cachedData = peerView.cachedData as? CachedChannelData
            current.defaultValue = cachedData?.flags.contains(.preHistoryEnabled) ?? false
            current.isGroup = peerId.namespace == Namespaces.Peer.CloudGroup
            current.linkedDiscussionPeerId = cachedData?.linkedDiscussionPeerId.peerId
            if let peer = peerViewMainPeer(peerView) {
                current.peerTitle = peer.displayTitle
                if let channel = peer as? TelegramChannel {
                    current.peerHasAdminRights = channel.adminRights != nil
                    current.peerHasPinPermission = channel.hasPermission(.pinMessages)
                }
            }
            return current
        }
    }))

    controller.analyticsScreen = .peerInfoHistoryVisibility

    controller.onDeinit = {
        fireCompletion(nil)
        actionsDisposable.dispose()
    }

    let done: () -> Void = {
        let state = stateValue.with { $0 }
        let value = state.enabled

        guard let value = value, value != state.defaultValue else {
            fireCompletion(nil)
            close?()
            return
        }

        if peerId.namespace == Namespaces.Peer.CloudGroup {
            let convertSignal = context.engine.peers.convertGroupToSupergroup(peerId: peerId)
                |> map(Optional.init)
                |> mapToSignal { upgradedPeerId -> Signal<PeerId?, ConvertGroupToSupergroupError> in
                    guard let upgradedPeerId = upgradedPeerId else {
                        return .single(nil)
                    }
                    return context.engine.peers.updateChannelHistoryAvailabilitySettingsInteractively(peerId: upgradedPeerId, historyAvailableForNewMembers: value)
                        |> mapError { _ in ConvertGroupToSupergroupError.generic }
                        |> mapToSignal { _ -> Signal<PeerId?, ConvertGroupToSupergroupError> in .complete() }
                        |> then(.single(upgradedPeerId) |> mapError { ConvertGroupToSupergroupError.generic })
                }
                |> deliverOnMainQueue

            _ = showModalProgress(signal: convertSignal, for: context.window).start(next: { upgradedPeerId in
                fireCompletion(upgradedPeerId)
                close?()
            }, error: { error in
                switch error {
                case .tooManyChannels:
                    AppActions.perform(.featureShowInactiveChannels, context, (.upgrade, nil))
                case .generic:
                    alert(for: context.window, info: L.unscoped.unknownError)
                }
            })
            return
        }

        let updateSignal: Signal<PeerId?, NoError> = context.engine.peers.updateChannelHistoryAvailabilitySettingsInteractively(peerId: peerId, historyAvailableForNewMembers: value)
            |> `catch` { _ in .complete() }
            |> map { _ in nil }
            |> deliverOnMainQueue

        if let linkedDiscussionPeerId = state.linkedDiscussionPeerId {
            verifyAlert_button(for: context.window, information: L.preHistory.confirmUnlink(state.peerTitle), successHandler: { _ in
                if !state.peerHasAdminRights || !state.peerHasPinPermission {
                    alert(for: context.window, info: L.channel.errorDontHavePermissions)
                } else {
                    let combined = context.engine.peers.updateGroupDiscussionForChannel(channelId: linkedDiscussionPeerId, groupId: nil)
                        |> `catch` { _ in .complete() }
                        |> map { _ -> PeerId? in nil }
                        |> then(updateSignal)
                    _ = showModalProgress(signal: combined, for: context.window).start(next: { resultPeerId in
                        fireCompletion(resultPeerId)
                        close?()
                    })
                }
            })
        } else {
            _ = showModalProgress(signal: updateSignal, for: context.window).start(next: { resultPeerId in
                fireCompletion(resultPeerId)
                close?()
            })
        }
    }

    controller.onEvent = { event, args in
        switch (event, args.first?.asString) {
        case ("open", "visible"?):
            select(true)
        case ("open", "hidden"?):
            select(false)
        case ("done", _):
            done()
        default:
            break
        }
    }

    close = { [weak controller] in
        controller?.navigationController?.back()
    }

    return controller
}
