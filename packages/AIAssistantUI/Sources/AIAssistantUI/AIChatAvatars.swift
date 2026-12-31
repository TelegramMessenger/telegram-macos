import InputDataUI
import Foundation
import InputDataUI
import LoomApp
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramUtils

enum AIChatAvatars {
    private static let prefix = "aichat:"

    static func images(context: any AccountContextProtocol, peers: [Int64]) -> LoomChainedImageSource {
        let account = context.account, fallback = (context as? LoomUIContextProviding)?.loomImages, peers = Set(peers)
        func peer(_ name: String) -> Int64? {
            guard name.hasPrefix(prefix), let peer = Int64(name.dropFirst(prefix.count)), peers.contains(peer) else { return nil }
            return peer
        }
        return LoomChainedImageSource(.matching { peer($0) != nil }, fallback: fallback) { name, size, scale, _, update in
            guard let peer = peer(name) else { return nil }
            var placeholder: LoomImageRequest?
            let disposable = (peerAvatarImageSignal(account: account, peerId: peer, side: 18, fontSize: 8, synchronousLoad: false) |> deliverOnMainQueue).start(next: { image, _ in
                if let image {
                    update(image, false)
                } else if placeholder == nil {
                    placeholder = fallback?.loadImage("symbol:bubble.left:13:text", size: size, scale: scale, update: update)
                }
            })
            return LoomImageRequest {
                disposable.dispose()
                placeholder?.cancel()
            }
        }
    }

    static func name(_ peer: Int64) -> String {
        prefix + String(peer)
    }
}
