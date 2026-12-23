import ClientSession
import Foundation
import LoomCore
import Postbox
import TelegramCore

final class ClientAvatars {
    static let saved = "chatList:saved"
    private static let colorNames = ["Red", "Orange", "Violet", "Green", "Cyan", "Blue", "Pink"]

    private let labels: ClientLabels
    let pictures: ClientPictures
    private var peers: [String: Peer] = [:]
    private var accounts: [String: (peer: Peer, pictures: ClientPictures)] = [:]

    init(_ labels: ClientLabels, pictures: ClientPictures) { (self.labels, self.pictures) = (labels, pictures) }

    func name(_ peer: Peer) -> String {
        let name = "peer:\(peer.id.toInt64())"
        peers[name] = peer
        return name
    }

    static func accountName(_ id: AccountRecordId) -> String { "account-avatar:\(id.int64)" }

    func setAccounts(_ entries: [ClientSession.AccountInfo]) {
        var updated: [String: (peer: Peer, pictures: ClientPictures)] = [:]
        for entry in entries {
            guard let user = entry.user else { continue }
            let key = Self.accountName(entry.account.id)
            let source = entry.account === pictures.account ? pictures : accounts[key]?.pictures ?? ClientPictures(entry.account)
            updated[key] = (user, source)
        }
        accounts = updated
    }

    func attach(_ screen: Screen) {
        screen.draw { [weak self, weak screen] in self?.draw($0, $1, $2, on: screen) ?? false }
    }

    func draw(_ name: String, _ canvas: Canvas, _ rect: CGRect, on screen: Screen?) -> Bool {
        if name == Self.saved || name.hasPrefix(ClientFolders.archive) {
            screen?.symbol(name == Self.saved ? "theme:Icon_SearchSaved" : "client.archive", canvas, rect)
            return true
        }
        let key = name.components(separatedBy: ":letters:")[0]
        guard let peer = accounts[key]?.peer ?? peers[key] else { return false }
        if let photo = photo(peer, pictures: accounts[key]?.pictures ?? pictures, edge: Double(rect.width) * Screen.scale) {
            photo.draw(canvas, rect, Radii(Double(rect.width) / 2))
        } else {
            guard let screen else { return true }
            let colors = Self.colors(peer.id), initials = labels.person(peer).split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
            let letters = screen.type.line(initials, Face(family: Palette.rounded, size: (Double(rect.height) * 0.42).rounded(), weight: 600), Ink(1, 1, 1))
            canvas.fill(rect, Radii(Double(rect.width) / 2), nil, gradient: Gradient(stops: [(0, screen.ink(colors.top)), (1, screen.ink(colors.bottom))], angle: 180))
            canvas.text(letters, x: Double(rect.minX), y: Double(rect.midY) - Double(letters.size.height) / 2, width: Double(rect.width), align: .center)
        }
        return true
    }

    static func colors(_ id: PeerId) -> (top: String, bottom: String) {
        let name = "palette.peerAvatar" + colorNames[Int(abs(id.id._internalGetInt64Value() % 7))]
        return (name + "Top", name + "Bottom")
    }

    private func photo(_ peer: Peer, pictures: ClientPictures, edge: Double) -> ClientImage? {
        guard let resource = (edge > 160 ? peer.largeProfileImage : peer.smallProfileImage)?.resource, let reference = PeerReference(peer) else { return nil }
        return pictures.image(ClientResource(resource: resource, reference: .avatar(peer: reference, resource: resource), type: .avatar, peerId: nil), edge: edge)
    }
}
