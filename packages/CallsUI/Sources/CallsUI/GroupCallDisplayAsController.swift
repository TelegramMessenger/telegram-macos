import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import TelegramContext
import InputDataUI
import LoomCore

public enum GroupCallDisplayAsMode {
    case join
    case create
}

public func GroupCallDisplayAsController(context: any AccountContextProtocol, mode: GroupCallDisplayAsMode, peerId: PeerId, list: [FoundPeer], completion: @escaping (PeerId, Date?, Bool) -> Void, canBeScheduled: Bool, isCreator: Bool) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let title = canBeScheduled ? environment.context.localize("DisplayMeAs.New.Title") : nil
    let meta: [String: Value] = isCreator ? ["cancelButton": .string("DisplayMeAs.StartWith")] : [:]
    let state = GroupCallDisplayAsLoomLibrary.initialState(context: context, canBeScheduled: canBeScheduled)
    let libraries = GroupCallDisplayAsLoomLibrary.make(context: context, peerId: peerId, list: list, completion: completion)
    return LoomScreens.make(
        .bundled(id: "calls.displayas", bundle: .module), environment: environment, account: context,
        title: title, state: state, libraries: libraries,
        meta: meta,
        onResult: { value in
            guard case let .record(fields) = value, let raw = fields["peerId"].flatMap({ Int64($0.text) }) else { return }
            let scheduleDate = fields["scheduleDate"]?.asDouble.map { Date(timeIntervalSince1970: $0) }
            completion(PeerId(raw), scheduleDate, false)
        }
    ) as? ModalViewController
}
