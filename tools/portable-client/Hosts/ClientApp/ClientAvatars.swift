import Foundation
import LoomCore
import Postbox
import TelegramCore

final class ClientAvatars {
    static let saved = "chatList:saved"

    private let labels: ClientLabels
    private let pictures: ClientPictures
    private var peers: [String: Peer] = [:]

    init(_ labels: ClientLabels, pictures: ClientPictures) { (self.labels, self.pictures) = (labels, pictures) }

    func name(_ peer: Peer) -> String {
        let name = "peer:\(peer.id.toInt64())"
        peers[name] = peer
        return name
    }

    func attach(_ screen: Screen) {
        screen.draw { [weak self, weak screen] in self?.draw($0, $1, $2, on: screen) ?? false }
    }

    func draw(_ name: String, _ canvas: Canvas, _ rect: CGRect, on screen: Screen?) -> Bool {
        if name == Self.saved {
            screen?.symbol("theme:Icon_SearchSaved", canvas, rect)
            return true
        }
        guard let peer = peers[name.components(separatedBy: ":letters:")[0]] else { return false }
        if let photo = photo(peer, edge: Double(rect.width) * Screen.scale) {
            photo.draw(canvas, rect, Radii(Double(rect.width) / 2))
        } else {
            screen?.portrait(labels.person(peer), canvas, rect)
        }
        return true
    }

    private func photo(_ peer: Peer, edge: Double) -> ClientImage? {
        guard let resource = (edge > 160 ? peer.largeProfileImage : peer.smallProfileImage)?.resource, let reference = PeerReference(peer) else { return nil }
        return pictures.image(ClientResource(resource: resource, reference: .avatar(peer: reference, resource: resource), type: .avatar, peerId: nil), edge: edge)
    }
}
