import LoomUI
import LoomTelegram
import QuartzCore
import HostedRows
import InputDataUI
import PlatformServices
import TelegramTheme

enum PeerInfoNavigationFade {
    static let name = "peerHeader:navigationBackdrop"
    private static let document = try? LoomScreenSource.bundled(id: "peerinfo.navigation.fade", bundle: .module).bundledDocument()

    static func install(in view: LoomView?, context: LoomUIContext) {
        guard let view, view.childDocuments[name] == nil, let document else { return }
        let child = LoomChildDocument(document: document, trust: .app, context: context, configure: { $0.backgroundToken = "clear" })
        child.hitPolicy = .none
        view.childDocuments[name] = child
    }
}

enum PeerInfoAvatarScale {
    static func transform(_ scale: CGFloat, size: CGSize, anchorPoint: CGPoint) -> CATransform3D {
        guard scale != 1 else { return CATransform3DIdentity }
        let dx = (0.5 - anchorPoint.x) * size.width
        let dy = (0.5 - anchorPoint.y) * size.height
        let scaled = CATransform3DScale(CATransform3DMakeTranslation(dx, dy, 0), scale, scale, 1)
        return CATransform3DTranslate(scaled, -dx, -dy, 0)
    }
}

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

    var mediaInk: (text: PlatformColor, accent: PlatformColor) { (mediaText, mediaAccent) }

    var mediaRowTheme: PeerInfoRowTheme {
        let ink = mediaInk
        return rowTheme(
            text: ink.text, accent: ink.accent,
            unselected: generateChatGroupToggleUnselected(foregroundColor: ink.accent, backgroundColor: fill),
            selected: generateChatGroupToggleSelected(foregroundColor: fill, backgroundColor: ink.accent)
        )
    }

    private func rowTheme(text: PlatformColor = .white, accent: PlatformColor? = nil, unselected: CGImage = theme.icons[.chatToggleUnselected], selected: CGImage = theme.icons[.chatToggleSelected]) -> PeerInfoRowTheme {
        PeerInfoRowTheme(
            backgroundColor: fill,
            grayForeground: highlight,
            borderColor: separator,
            accentColor: accent ?? label,
            textColor: text,
            grayTextColor: accent ?? label,
            unselectedImage: unselected,
            selectedImage: selected
        )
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

    static func contactEditTheme(edge: PlatformColor?, presentation: TelegramPresentationTheme = theme) -> PeerInfoRowTheme {
        let appearance = edge.map(PeerInfoCardAppearance.init(edge:))
        let colors = presentation.colors
        return PeerInfoRowTheme(
            backgroundColor: appearance == nil ? colors.background : .clear,
            highlightColor: appearance == nil ? colors.grayHighlight : .clear,
            borderColor: appearance?.separator ?? colors.border,
            accentColor: appearance == nil ? colors.accent : .white,
            secondaryColor: appearance?.label ?? colors.grayText,
            textColor: appearance == nil ? colors.text : .white,
            grayTextColor: appearance?.label ?? colors.grayText,
            redColor: appearance == nil ? colors.redUI : .white,
            indicatorColor: appearance == nil ? colors.indicatorColor : .white,
            cardLayout: cardLayout
        )
    }
}
