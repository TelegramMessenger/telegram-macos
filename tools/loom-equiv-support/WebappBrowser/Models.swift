import AppKit

struct PeerId {
    let value: Int64
    func toInt64() -> Int64 { value }
}

struct Peer {
    var displayTitle: String
    var id = PeerId(value: 123)
    var emojiStatus: Int?
    var verificationIconFileId: Int64?
    var isVerified = false
    var isScam = false
    var isFake = false
    var isPremium = false

    func _asPeer() -> Self { self }
}

typealias EnginePeer = Peer

struct BrowserTabData {
    enum Data {
        case mainapp(Peer, Int)
        case simple(Peer, Int, Int, Int)
        case webapp(Peer, Int, Int, Int, Int, Int, Int, Int)
        case straight(Peer, Int, String, Int)
        case tonsite(String)
        case instantView
        case game
    }

    enum Unique {
        case instantView(Int)
        case tab(Int)

        var key: String {
            switch self {
            case let .instantView(index), let .tab(index):
                return "t\(index)"
            }
        }
    }

    enum LoadingState {
        case none, loading, error
    }

    struct Page {
        var title: String?
        var subtitle: String?
        var url: String?
        var isSite = false
        var favicon: NSImage?
        var peer: Peer?
        var isLoading = false
        var error: Int?
        var backgroundColor: NSColor?
        var isBackButton = false
        var needConfirmation = false
    }

    var data: Data
    var external: Page?
    var loadingState: LoadingState = .none
    var unique: Unique = .tab(0)
    var selected = false
}

struct LoomPeerAvatars {
    func update(_ peers: [Peer]) {}
}

struct FixtureSiteImages {
    func set(key: String, image: NSImage) {}
}

struct FixtureTheme {
    struct Colors {
        let listBackground = NSColor.white
        let background = NSColor.black
    }
    let colors = Colors()
}

func generateContextMenuInstantView(color: NSColor) -> NSImage { NSImage() }
func generateContextMenuUrl(color: NSColor, state: BrowserTabData.Page?) -> NSImage { NSImage() }

struct FixtureSession {
    struct Snapshot {
        var tabs: [BrowserTabData]
        var fullscreen = false
        var shakeId = ""
        var shakeSeq = 0
        var themeVersion = 3
        var pageReadyIds: Set<String> = []
        var faviconVersion = 2
    }

    let theme = FixtureTheme()
    let images = LoomPeerAvatars()
    let siteImages = FixtureSiteImages()

    func tabId(for unique: BrowserTabData.Unique) -> String { unique.key }
}
