import LoomCore
import LoomTelegram

extension LoomBind {
    var shareExtension: ShareExtensionLibrary { ShareExtensionLibrary(libraries: libraries) }

    struct ShareExtensionLibrary {
        let libraries: LoomLibraries

        func accounts(_ body: @escaping (_ emit: LoomEmit) -> () -> Void) { libraries.bindSource("shareExtension.accounts", body) }
        func folders(_ body: @escaping (_ emit: LoomEmit) -> () -> Void) { libraries.bindSource("shareExtension.folders", body) }
        func items(_ body: @escaping (_ mode: String, _ id: Int64, _ query: String, _ emit: LoomEmit) -> () -> Void) { libraries.bindSource("shareExtension.items", body) }
        func trackSearchSelection(_ body: @escaping (_ peerId: Int64, _ call: LoomCall) -> Void) { libraries.bindAction("shareExtension.trackSearchSelection", body) }
        func selectionChanged(_ body: @escaping (_ peerIds: [Int64], _ threadIds: LoomRecord, _ call: LoomCall) -> Void) { libraries.bindAction("shareExtension.selectionChanged", body) }
        func send(_ body: @escaping (_ peerIds: [Int64], _ threadIds: LoomRecord, _ comment: String, _ call: LoomCall) -> Void) { libraries.bindAction("shareExtension.send", body) }
        func insertNewline(_ body: @escaping (_ call: LoomCall) -> Void) { libraries.bindAction("shareExtension.insertNewline", body) }
        func cancel(_ body: @escaping (_ call: LoomCall) -> Void) { libraries.bindAction("shareExtension.cancel", body) }
        func switchAccount(_ body: @escaping (_ accountId: String, _ call: LoomCall) -> Void) { libraries.bindAction("shareExtension.switchAccount", body) }
        func scrollTop(_ body: @escaping (_ call: LoomCall) -> Void) { libraries.bindAction("shareExtension.scrollTop", body) }
        func clearSearchField(_ body: @escaping (_ animated: Bool, _ call: LoomCall) -> Void) { libraries.bindAction("shareExtension.clearSearchField", body) }
        func ready(_ body: @escaping (_ call: LoomCall) -> Void) { libraries.bindAction("shareExtension.ready", body) }
    }
}
