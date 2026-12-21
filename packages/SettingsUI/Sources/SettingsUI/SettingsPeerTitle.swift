import InputDataUI
import LoomCore
import Postbox

func settingsPeerTitleFields(_ peer: Peer) -> [String: Value] {
    LoomPeerRecord.name(peer)?.dictionary ?? [:]
}

extension Dictionary where Key == String, Value == LoomCore.Value {
    func withPeerTitle(_ peer: Peer) -> LoomCore.Value {
        .record(merging(settingsPeerTitleFields(peer)) { own, _ in own })
    }
}
