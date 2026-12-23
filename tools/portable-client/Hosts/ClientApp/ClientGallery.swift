import ClientMediaCore
import Foundation
import LoomCore
import Postbox
import TelegramCore

final class ClientGallery {
    private final class Slide {
        let item: ClientItem
        private let media: ClientMedia

        init(_ item: ClientItem, media: ClientMedia) { (self.item, self.media) = (item, media) }

        deinit { media.release(item) }
    }

    private struct Entry: Hashable {
        let message: Message
        let item: ClientItem

        static func == (left: Entry, right: Entry) -> Bool { left.message.stableId == right.message.stableId }

        func hash(into hasher: inout Hasher) { hasher.combine(message.stableId) }
    }

    private static let prefix = "client-gallery:"

    var picked: ((String, Message) -> Void)?
    private unowned let app: ClientApp
    private let account: Account
    private let media: ClientMedia
    private let avatars: ClientAvatars
    private let labels: ClientLabels
    private var screen: Screen?
    private var shelf: ClientShelf?
    private var deck: GalleryDeck<Entry, Slide>?
    private(set) var player: ClientPlayer?
    private var rate = 1.0

    init(_ app: ClientApp, account: Account, media: ClientMedia, avatars: ClientAvatars, labels: ClientLabels) {
        (self.app, self.account, self.media, self.avatars, self.labels) = (app, account, media, avatars, labels)
    }

    func open(_ message: Message) {
        guard let item = media.item(message) else { return }
        close()
        do {
            let screen = try app.screen("client.gallery", background: "#00000000", libraries: { _ in })
            screen.emitted = { [weak self] in self?.handle($0, $1) ?? false }
            screen.draw { [weak self, weak screen] name, canvas, rect in self?.draw(name, canvas, rect) == true || self?.avatars.draw(name, canvas, rect, on: screen) == true }
            self.screen = screen
            let entry = Entry(message: message, item: item)
            deck = GalleryDeck([entry], current: entry) { [media] in Slide($0.item, media: media) }
            app.place(screen, "gallery")
            app.show(["gallery": true])
            if !message.containsSecretMedia { shelf = ClientShelf(account, tag: .photoOrVideo, around: message) { [weak self] in self?.spread($0) } }
            turn()
        } catch {
            Log.warn("\(error)")
        }
    }

    func close() {
        guard screen != nil else { return }
        (screen, shelf, deck, player) = (nil, nil, nil, nil)
        app.place(nil, "gallery")
        app.show(["gallery": .null])
    }

    func step(_ step: Int) { if deck?.move(step) == true { turn() } }

    private func spread(_ messages: [Message]) {
        guard let deck else { return }
        let old = deck.id
        deck.replace(messages.compactMap { message in media.item(message).flatMap { $0.isViewable ? Entry(message: message, item: $0) : nil } })
        guard deck.id != nil else { return close() }
        deck.id == old ? show() : turn()
    }

    private func turn() {
        player = nil
        guard let entry = deck?.id else { return }
        shelf?.reach(entry.message)
        show()
        play()
    }

    private func play() {
        guard let item = deck?.id?.item, item.kind == .video else { return }
        player = media.play(item, edge: ClientMedia.largest, changed: { [weak self] in self?.tell() }, ended: { [weak self] in
            self?.player = nil
            self?.tell()
        })
        player?.adjust(rate: rate, volume: 1)
        tell()
    }

    private func show() {
        guard let deck, let (message, item) = deck.id.map({ ($0.message, $0.item) }) else { return }
        let author = message.author ?? message.peers[message.id.peerId], name = labels.person(author)
        screen?.send("shown", [[
            "id": .string(Self.prefix + String(message.stableId)), "video": .bool(item.kind == .video), "w": .double(Double(item.pixels.width)), "h": .double(Double(item.pixels.height)), "length": .double(item.duration), "save": .bool(!item.isGuarded),
            "previous": .bool(deck.hasPrevious), "next": .bool(deck.hasNext),
            "author": ["avatar": .string(author.map(avatars.name) ?? ""), "title": .string(name), "name": .string(name), "date": .string(labels.heading(message.timestamp) + ", " + labels.clock(message.timestamp))],
        ]])
    }

    private func tell() {
        screen?.show(["rate": .double(rate), "playback": player.map { ["state": .string($0.state.rawValue), "position": .double($0.position), "length": .double($0.duration)] } ?? .null])
    }

    private func draw(_ name: String, _ canvas: Canvas, _ rect: CGRect) -> Bool {
        guard name.hasPrefix(Self.prefix), let deck, let item = deck.id?.item else { return false }
        for page in deck.pages.values { _ = media.large(page.item) }
        if player?.film.draw(canvas, rect, Radii(), at: Int64((player?.position ?? 0) * 1_000_000)) != true { media.large(item)?.draw(canvas, rect) }
        return true
    }

    private func handle(_ name: String, _ arguments: [Value]) -> Bool {
        switch name {
        case "galleryDismiss", "galleryClose": close()
        case "galleryStep": step(arguments.first?.asInt ?? 0)
        case "galleryPlay":
            guard let player else { play(); return true }
            player.pause(player.state == .playing)
        case "gallerySeek": if let share = arguments.first?.asDouble { player?.seek(share) }
        case "galleryRate":
            rate = arguments.first?.asDouble ?? 1
            player?.adjust(rate: rate, volume: 1)
            tell()
        case "gallerySave", "galleryDate", "galleryAuthor": if let message = deck?.id?.message { picked?(name, message) }
        default: return false
        }
        return true
    }
}
