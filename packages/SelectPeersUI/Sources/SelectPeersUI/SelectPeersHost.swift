import InputDataUI
import Localization
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore

public func makeSelectPeersModalController(
    context: any AccountContextProtocol,
    title: String,
    status: String? = nil,
    settings: SelectPeerSettings = [.contacts, .remote],
    excludePeerIds: [PeerId] = [],
    limit: Int32 = Int32.max,
    confirmation: @escaping ([PeerId]) -> Signal<Bool, NoError> = { _ in .single(true) },
    behavior: SelectPeersBehavior? = nil,
    linkInvation: ((Int) -> Void)? = nil,
    selectedPeerIds: Set<PeerId> = Set(),
    okTitle: String = translate(key: "Modal.OK", []),
    preventsConcurrentConfirmation: Bool = false,
    onResult: @escaping ([PeerId]) -> Void = { _ in },
    onClose: @escaping () -> Void = {}
) -> ModalViewController? {
    guard let config = SelectPeersLoomLibrary.makeModal(
        context: context,
        status: status,
        settings: settings,
        excludePeerIds: excludePeerIds,
        limit: limit,
        confirmation: confirmation,
        behavior: behavior,
        linkInvation: linkInvation,
        selectedPeerIds: selectedPeerIds,
        okTitle: okTitle,
        preventsConcurrentConfirmation: preventsConcurrentConfirmation
    ) else {
        return nil
    }
    let modal = LoomScreens.make(
        .bundled(id: "app.peer_picker", bundle: .module),
        environment: config.environment,
        account: context,
        title: title,
        buttonTitle: config.buttonTitle,
        state: config.state,
        libraries: config.libraries,
        images: config.images,
        buttonTheme: config.buttonTheme,
        presentation: config.presentation,
        meta: config.meta,
        onResult: { value in
            if let ids = SelectPeersLoomLibrary.peerIds(from: value) {
                onResult(ids)
            }
        },
        onClose: onClose
    ) as? LoomModalController
    modal?.measureContentHeight = { availableHeight, scrollContentHeight in
        min(availableHeight - 120, max(scrollContentHeight, 400))
    }
    return modal
}

public func SelectPeersController(
    titles: ComposeTitles,
    context: any AccountContextProtocol,
    settings: SelectPeerSettings = [.contacts],
    excludePeerIds: [PeerId] = [],
    limit: Int32 = Int32.max,
    isNewGroup: Bool = false,
    selectedPeers: Set<PeerId> = Set(),
    onComplete: @escaping ([PeerId]) -> Void = { _ in },
    onCancel: @escaping () -> Void = {}
) -> ViewController? {
    guard let config = SelectPeersLoomLibrary.makePushed(
        context: context,
        titles: titles,
        settings: settings,
        excludePeerIds: excludePeerIds,
        limit: limit,
        isNewGroup: isNewGroup,
        selectedPeers: selectedPeers,
        onComplete: onComplete
    ) else {
        return nil
    }
    let controller = LoomScreens.make(
        .bundled(id: "create.group.members", bundle: .module),
        environment: config.environment,
        account: context,
        state: config.state,
        libraries: config.libraries,
        images: config.images,
        onClose: onCancel
    )
    if let screen = controller as? LoomScreenController {
        screen.pageInsets = .init(top: 0, left: 0, bottom: 0, right: 0)
        screen.observe("headerTitle") { [weak screen] value in
            screen?.titleText = value.asString
        }
    }
    return controller
}
