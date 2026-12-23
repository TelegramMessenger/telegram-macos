import Foundation
import LoomCore
import LoomUI
import TelegramCore
import SwiftSignalKit

final class AIChatAvatars: LoomImageSource {
    private static let prefix = "aichat:"
    private static let placeholder = "symbol:bubble.left:13:text"
    private let account: Account
    private let peers: Set<Int64>
    private let fallback: LoomImageSource?

    init(account: Account, peers: [Int64], fallback: LoomImageSource?) {
        self.account = account
        self.peers = Set(peers)
        self.fallback = fallback
    }

    static func name(_ peer: Int64) -> String {
        prefix + String(peer)
    }

    private func peer(_ name: String) -> Int64? {
        guard name.hasPrefix(AIChatAvatars.prefix), let peer = Int64(name.dropFirst(AIChatAvatars.prefix.count)), peers.contains(peer) else { return nil }
        return peer
    }

    func handles(_ name: String) -> Bool {
        peer(name) != nil || fallback?.handles(name) == true
    }

    func inlineMedia(_ id: String, size: CGSize, tint: LoomColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        guard let peer = peer(name) else { return fallback?.loadImage(name, size: size, scale: scale, update: update) }
        let fallback = self.fallback
        var placeholder: LoomImageRequest?
        let disposable = (peerAvatarImageSignal(account: account, peerId: peer, side: 18, font: .avatar(8), synchronousLoad: false) |> deliverOnMainQueue).start(next: { image, _ in
            if let image {
                update(image, false)
            } else if placeholder == nil {
                placeholder = fallback?.loadImage(AIChatAvatars.placeholder, size: size, scale: scale, update: update)
            }
        })
        return LoomImageRequest {
            disposable.dispose()
            placeholder?.cancel()
        }
    }
}
