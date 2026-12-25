import Foundation
import Postbox
import Strings
import SwiftSignalKit
import TelegramCore

package struct TypedPeerName {
    private let text: String
    private let spellings: [[ValueBoxKey]]

    package init(_ query: String) {
        text = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        spellings = text.typedSpellings.flatMap { [stringIndexTokens($0, transliteration: .none), stringIndexTokens($0, transliteration: .transliterated)] }.filter { !$0.isEmpty }
    }

    package func matches(_ peer: Peer, title: String) -> Bool {
        if text.isEmpty || title.lowercased().components(separatedBy: " ").contains(where: { $0.hasPrefix(text) }) { return true }
        let words = peer.indexName.indexTokens
        return spellings.contains { $0.allSatisfy { typed in words.contains { typed.isPrefix(to: $0) } } }
    }
}

public extension TelegramEngine.Contacts {
    func searchTypedPeers(_ query: String) -> Signal<[EngineRenderedPeer], NoError> {
        combineLatest(query.typedSpellings.map { searchLocalPeers(query: $0) }) |> map { found in
            var seen = Set<PeerId>()
            return found.joined().filter { seen.insert($0.peerId).inserted }
        }
    }
}
