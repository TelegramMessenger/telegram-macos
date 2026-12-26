import LoomUI
import LoomTelegram
import LoomCore
import HostedRows
import InputDataUI
import PlatformServices
import TelegramTheme

struct PeerInfoCardAppearance: Equatable {
    let fill: PlatformColor
    let label: PlatformColor
    let separator: PlatformColor
    private let highlight: PlatformColor
    private let mediaText: PlatformColor
    private let mediaAccent: PlatformColor

    init(edge: PlatformColor) {
        let raw = PeerInfoHeaderInk.rgba(edge)
        guard case let .record(palette) = PeerInfoStructure.resolve("card", raw, document: "peerinfo.backdrop") else {
            preconditionFailure("Missing profile card palette")
        }
        func color(_ field: String) -> PlatformColor { LoomColorComponents.materialColor(palette[field]) ?? .clear }
        fill = color("fill")
        label = color("label")
        separator = color("separator")
        highlight = color("highlight")
        mediaText = color("text")
        mediaAccent = color("accent")
    }

    var record: LoomRecord {
        ["icon": "white", "fill": .string(PeerInfoLoomRowsItem.hex(fill)), "label": .string(PeerInfoLoomRowsItem.hex(label)), "separator": .string(PeerInfoLoomRowsItem.hex(separator))]
    }

    var mediaInk: (text: PlatformColor, accent: PlatformColor) { (mediaText, mediaAccent) }

    var mediaRowTheme: PeerInfoRowTheme {
        PeerInfoRowTheme(backgroundColor: fill, grayForeground: highlight, borderColor: separator, accentColor: mediaAccent, textColor: mediaText, grayTextColor: mediaAccent,
                         unselectedImage: generateChatGroupToggleUnselected(foregroundColor: mediaAccent, backgroundColor: fill),
                         selectedImage: generateChatGroupToggleSelected(foregroundColor: fill, backgroundColor: mediaAccent))
    }

    static var cardLayout: PeerInfoCardLayout {
        func token(_ name: String) -> CGFloat { CGFloat(LoomSkinHost.token(name, screen: "peerinfo.root") ?? 0) }
        return PeerInfoCardLayout(maxWidth: token("profileCardWidth"), horizontalInset: token("pageInset"), cornerRadius: token("profileCardRadius"))
    }
    static var valueLeading: CGFloat { CGFloat(LoomSkinHost.token("profileValueLeading", screen: "peerinfo.root") ?? 14) }
    static var valueTrailing: CGFloat { LoomSkinHost.token("profileFieldLayout", screen: "peerinfo.root") == 1 ? 19 : 14 }

    static var colorsBody: Bool { (LoomSkinHost.token("profileColoredBody", screen: "peerinfo.root") ?? 1) != 0 }
    static func cardWidth(for width: CGFloat) -> CGFloat { cardLayout.width(for: width) }

    static func applyCardLayout(to item: HostedRowItem) {
        guard let item = item as? PeerInfoRowItem, case .modern = item.viewType,
              item.viewType != .separator, item.cardLayout == nil,
              !(item is PeerInfoBotProfileWidgetRow) else {
            return
        }
        item.setCardLayout(cardLayout)
    }
}
