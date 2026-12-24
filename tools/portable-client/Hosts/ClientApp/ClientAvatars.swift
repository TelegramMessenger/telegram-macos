import ClientSession
import Foundation
import LoomCore
import Postbox
import TelegramCore

final class ClientAvatars {
    static let saved = "chatList:saved"
    private static let colorNames = ["Red", "Orange", "Violet", "Green", "Cyan", "Blue", "Pink"]

    private static let categories: [Int64: (icon: String, color: Int)] = [1 << 0: ("PrivateChats", 5), 1 << 1: ("NonContacts", 1), 1 << 2: ("LargeGroups", 2), 1 << 3: ("Channels", 0), 1 << 4: ("Bots", 6),
                                                                          1 << 6: ("Read", 3), 1 << 7: ("Muted", 0), 1 << 8: ("Archive", 5)]

    private let labels: ClientLabels
    let pictures: ClientPictures
    private var peers: [String: Peer] = [:]
    private var files: [String: URL] = [:]
    private var accounts: [String: (peer: Peer, pictures: ClientPictures)] = [:]

    init(_ labels: ClientLabels, pictures: ClientPictures) { (self.labels, self.pictures) = (labels, pictures) }

    func name(_ peer: Peer) -> String {
        let name = LoomPeerAvatars.name(peer.id)
        peers[name] = peer
        return name
    }

    func name(_ photo: URL) -> String {
        let name = "photo:" + photo.lastPathComponent
        files[name] = photo
        return name
    }

    func forget(_ photo: URL) { files["photo:" + photo.lastPathComponent] = nil }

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
        if let (mark, isSelected) = mark(name) {
            if let screen { draw(mark, isSelected, canvas, rect, on: screen) }
            return true
        }
        if let file = files[name] {
            pictures.image(file, edge: Double(rect.width) * Screen.scale * 2)?.fill(canvas, rect, Radii(Double(rect.width) / 2))
            return true
        }
        let key = name.components(separatedBy: ":letters:")[0]
        guard let peer = accounts[key]?.peer ?? peers[key] else { return false }
        if peer.id.namespace == Namespaces.Peer.Empty { return drawCategory(peer.id, canvas, rect, on: screen) }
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

    func mark(_ name: String) -> (name: String, isSelected: Bool)? {
        let parts = name.split(separator: ":"), isSelected = parts.last == "selected"
        guard parts.count > 1, parts[0] == "peerStatus", let peer = peers["peer:" + parts[1]] else { return nil }
        return (peer.isScam ? "Mark.Scam" : peer.isFake ? "Mark.Fake" : (peer.isVerified ? "icon.peerVerified" : "icon.peerPremium") + (isSelected ? "Active" : ""), isSelected)
    }

    private func draw(_ mark: String, _ isSelected: Bool, _ canvas: Canvas, _ rect: CGRect, on screen: Screen) {
        if mark.hasPrefix("icon."), case let .vector(vector, icon)? = screen.images.art(mark) {
            let palette = screen.type.palette
            if let plate = icon.base {
                let inset = rect.width * CGFloat(plate.inset / plate.side), disc = rect.insetBy(dx: inset, dy: inset)
                canvas.fill(disc, Radii(Double(disc.width) / 2), palette.ink(plate.color))
            }
            return canvas.vector(vector, rect, current: screen.ink("accent"), tint: palette.ink(icon.tint.flatMap { ColorRef(string: $0) }))
        }
        let ink = screen.ink(isSelected ? "accentText" : "red")
        let label = screen.type.line(labels.text(mark), Face(family: Palette.system, size: 9, weight: 600), ink)
        canvas.fill(rect, Radii(3), nil, border: 1, borderInk: ink)
        canvas.text(label, x: Double(rect.minX), y: Double(rect.midY) - Double(label.size.height) / 2, width: Double(rect.width), align: .center)
    }

    private func drawCategory(_ id: PeerId, _ canvas: Canvas, _ rect: CGRect, on screen: Screen?) -> Bool {
        guard let screen, let category = Self.categories[id.id._internalGetInt64Value()], case let .vector(vector, _)? = screen.images.art("client.folder." + category.icon) else { return false }
        let colors = Self.colors(category.color), scale = rect.width / 45, size = CGSize(width: vector.size.width * scale, height: vector.size.height * scale)
        canvas.fill(rect, Radii(Double(rect.width) / 2), nil, gradient: Gradient(stops: [(0, screen.ink(colors.top)), (1, screen.ink(colors.bottom))], angle: 180))
        canvas.vector(vector, CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height), current: Ink(1, 1, 1), tint: Ink(1, 1, 1))
        return true
    }

    static func colors(_ id: PeerId) -> (top: String, bottom: String) { colors(Int(abs(id.id._internalGetInt64Value() % 7))) }

    static func colors(_ index: Int) -> (top: String, bottom: String) {
        let name = "palette.peerAvatar" + colorNames[abs(index % 7)]
        return (name + "Top", name + "Bottom")
    }

    private func photo(_ peer: Peer, pictures: ClientPictures, edge: Double) -> ClientImage? {
        guard let resource = (edge > 160 ? peer.largeProfileImage : peer.smallProfileImage)?.resource, let reference = PeerReference(peer) else { return nil }
        return pictures.image(ClientResource(resource: resource, reference: .avatar(peer: reference, resource: resource), type: .avatar, peerId: nil), edge: edge)
    }
}
