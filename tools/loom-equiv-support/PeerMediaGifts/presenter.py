extra_paths = ["packages/LoomNative/Sources/LoomNative/Graphics/TGColor.swift"]


def fixture_sources(repo, source, files, destination):
    path = source / files[0]
    text = path.read_text()

    def section(start, *ends):
        begin = text.index(start)
        return text[begin:min(text.index(end, begin) for end in ends if end in text[begin:])]

    color = (repo / extra_paths[0]).read_text()
    lightness = color[color.index("    var lightness: CGFloat"):color.index("    var hsb:")]
    declarations = text[text.index("\n\n"):text.index("final class PeerMediaGiftsChipImages")]
    presenter = section("enum PeerMediaGiftsLoomLibrary", "    static func make(")
    session_state = section("        private struct LiveState", "        init(context:")
    session_methods = section("        func window(for call:", "        func start(", "        func stop(")
    helpers = session_methods.split("\n        }", 1)[1]
    begin = helpers.index("        private func activeGiftsContext(")
    end = helpers.index("\n        }", begin) + len("\n        }")
    publish = helpers[:begin] + helpers[end:]
    initial = section("                self.state.hasInitialData = true", "                var validKeys:")
    prefixes = "\n".join(line for line in text.splitlines() if "static let " in line and "Prefix =" in line)
    result = """import AppKit
import LoomCore
import LoomTelegram

extension NSColor {
""" + lightness + """
}

extension PeerMediaGiftsChipImages {
""" + prefixes + """
}
""" + declarations + presenter + """
    static func fixture(_ input: GiftsInput) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.peerMediaGifts])
        libraries.implementSource("peerMediaGifts.state") { _, _, update in
            System.liquidGlass = input.glass
            let session = Session(input)
            session.receive(input, update: update)
            return {}
        }
        return libraries
    }

    private final class Session {
        let context = GiftsAccount()
        let chipImages = PeerMediaGiftsChipImages()
        let giftCards = GiftCardsLoom()
        let isEmbeddedInProfile: Bool
        var currentGiftsByKey: [String: ProfileGiftsContext.State.StarGift] = [:]
        var onUpdate: ((Value) -> Void)?
""" + session_state + """
        init(_ input: GiftsInput) {
            self.isEmbeddedInProfile = input.embedded
            self.collectionsLimit = input.collectionsLimit
            self.collectionGiftsLimit = input.giftsLimit
        }
        func receive(_ input: GiftsInput, update: @escaping (Value) -> Void) {
            onUpdate = update
            state.profileCardColor = input.surface
            state.profileLabelColor = input.label
            state.selectedCollection = input.selected
            state.collectionsState = input.states
            let gifts = input.all
            let peer = input.peer
            let starsState: StarsContext.State? = nil
            let collectionsState = input
""" + initial + """
            if let external = input.external { state.selectedCollection = external }
            publish()
        }
""" + publish + """
    }
}
"""
    destination.mkdir(exist_ok=True)
    generated = destination / path.name
    generated.write_text(result)
    return [generated]
