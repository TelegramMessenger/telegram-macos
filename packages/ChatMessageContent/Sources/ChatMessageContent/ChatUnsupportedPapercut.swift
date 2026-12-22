import Foundation
import PlatformServices; import FoundationUtils
import TelegramTheme
import LoomCore
import LoomUI

private let papercutBandPanelGap: CGFloat = 4.0
private let papercutPanelVerticalPadding: CGFloat = 8.0
private let papercutPanelHorizontalPadding: CGFloat = 10.0
private let papercutPanelCornerRadius: CGFloat = 12.0
private let papercutPanelAlphaDark: CGFloat = 0.10
private let papercutWellAlphaLight: CGFloat = 0.25
private let papercutWellAlphaDark: CGFloat = 0.20

private let papercutRowIconSize: CGFloat = 40.0
private let papercutRowIconSpacing: CGFloat = 10.0
private let papercutRowTitleSpacing: CGFloat = 2.0
private let papercutRowActionSpacing: CGFloat = 10.0
private let papercutRowPillHorizontalInset: CGFloat = 10.0
private let papercutRowPillVerticalInset: CGFloat = 5.0

private let papercutEdgeHeight: CGFloat = 10.0
private let papercutHorizontalOverhang: CGFloat = 4.0
private let papercutVerticalOverhang: CGFloat = 4.0
private let papercutSliverThreshold: CGFloat = 8.0
private let papercutTailInset: CGFloat = 6.0

public struct ChatUnsupportedPapercutBand: Equatable {
    public let frame: CGRect
    public let hasTopEdge: Bool
    public let hasBottomEdge: Bool
}

public struct ChatUnsupportedPapercutTailInsets: Equatable {
    public let left: CGFloat
    public let right: CGFloat

    public init(incoming: Bool) {
        self.left = incoming ? papercutTailInset : 0.0
        self.right = incoming ? 0.0 : papercutTailInset
    }
}

public enum ChatUnsupportedPapercutEdges {
    public static func resolveBands(_ zones: [CGRect], backgroundSize: CGSize) -> [ChatUnsupportedPapercutBand] {
        guard !zones.isEmpty, backgroundSize.height > 0.0 else {
            return []
        }

        let ranges: [(min: CGFloat, max: CGFloat)] = zones.compactMap { zone in
            let minY = max(0, zone.minY)
            let maxY = min(backgroundSize.height, zone.maxY)
            guard maxY > minY else { return nil }

            let top = minY - papercutEdgeHeight
            let bottom = maxY + papercutEdgeHeight
            return (top <= papercutSliverThreshold ? -papercutVerticalOverhang : top,
                    backgroundSize.height - bottom <= papercutSliverThreshold ? backgroundSize.height + papercutVerticalOverhang : bottom)
        }
        let merged = merge(ranges.sorted { $0.min < $1.min })

        return merged.map { range in
            ChatUnsupportedPapercutBand(
                frame: CGRect(
                    x: -papercutHorizontalOverhang,
                    y: range.min,
                    width: backgroundSize.width + papercutHorizontalOverhang * 2.0,
                    height: range.max - range.min
                ),
                hasTopEdge: range.min > 0.0,
                hasBottomEdge: range.max < backgroundSize.height
            )
        }
    }

    private static func merge(_ ranges: [(min: CGFloat, max: CGFloat)]) -> [(min: CGFloat, max: CGFloat)] {
        var result: [(min: CGFloat, max: CGFloat)] = []
        for range in ranges {
            if var last = result.last, range.min <= last.max {
                last.max = max(last.max, range.max)
                result[result.count - 1] = last
            } else {
                result.append(range)
            }
        }
        return result
    }
}

/// The bubble silhouette as an alpha mask — the whole shape, plane included — so the icon can be a
/// frosted surface over the wallpaper shaped exactly like it, with the plane drawn on top rather than
/// punched out. Only the alpha matters, which is all `VisualEffect.maskContents` and `CALayer.mask`
/// read.
public func papercutIconMask() -> LoomPixelImage? {
    TelegramThemeHooks.shared.image(.iconUnsupportedBackground).precomposed(.white)
}

public struct ChatUnsupportedPapercutStyle {
    public var titleColor: PlatformColor
    public var subtitleColor: PlatformColor
    /// The drawn icon silhouette. Only used when `isFlat` is true; over the wallpaper the silhouette is
    /// the frosted view, in the pill's tint.
    public var iconColor: PlatformColor
    /// The pill label, i.e. the colour that reads on top of `pillColor` — and so the paper plane's, in
    /// both palettes, so the two surfaces agree in every theme.
    public var actionColor: PlatformColor
    /// The flat fallback tint of the frosted panel view `ChatRowView` inserts below the bubble. Clear
    /// when flat — there is no panel at all then.
    public var panelColor: PlatformColor
    /// The `VisualEffect` tint of that panel view.
    public var panelBlurTint: PlatformColor
    /// The "Update" pill fill. Drawn here when flat; otherwise both the flat fallback tint and the
    /// `VisualEffect` tint of the pill and icon views.
    public var pillColor: PlatformColor
    /// No bubble and no wallpaper: there is no panel at all, and the row paints its own pill fill and
    /// its whole icon straight onto the chat background. False over the wallpaper, where the pill and
    /// the icon are live blur views below the row and painting them here would cover the blur; then only
    /// the paper plane, the two lines and the pill label are drawn.
    public var isFlat: Bool
    /// Whether the band is a hole torn through a bubble, so its box has to reserve the two torn strips.
    /// False in list mode, where there is nothing to tear, and for a whole unsupported message.
    public var drawsTornEdges: Bool
    public var flatIcon: LoomPixelImage?

    private static func wellColor(_ presentation: TelegramPresentationTheme, onWallpaper: PlatformColor) -> PlatformColor {
        if presentation.colors.isDark {
            return onWallpaper.withAlphaComponent(papercutWellAlphaDark)
        } else {
            return PlatformColor.black.withAlphaComponent(papercutWellAlphaLight)
        }
    }

    /// In a bubble the row floats on the wallpaper on a frosted panel — either its own or the one inside
    /// the hole torn through the bubble — so it takes the service palette, the codebase's existing answer
    /// for text over the wallpaper, instead of the bubble palette, which would be invisible there.
    /// Without a bubble both collapse to a bare row on the chat background in the accent palette.
    public static func make(presentation: TelegramPresentationTheme, isBubbled: Bool, tornEdges: Bool) -> ChatUnsupportedPapercutStyle {
        guard isBubbled else {
            let accent = presentation.colors.accent
            return ChatUnsupportedPapercutStyle(
                titleColor: presentation.colors.text,
                subtitleColor: presentation.colors.grayText,
                iconColor: accent,
                actionColor: presentation.colors.underSelectedColor,
                panelColor: .clear,
                panelBlurTint: .clear,
                pillColor: accent,
                isFlat: true,
                drawsTornEdges: false,
                flatIcon: presentation.icons[.chat_unsupported_papercut]
            )
        }
        let onWallpaper = presentation.chatServiceItemTextColor
        let panelColor: PlatformColor
        let panelBlurTint: PlatformColor
        if presentation.colors.isDark {
            let darkPanelColor = onWallpaper.withAlphaComponent(papercutPanelAlphaDark)
            panelColor = darkPanelColor
            panelBlurTint = darkPanelColor
        } else {
            panelColor = presentation.chatServiceItemColor
            panelBlurTint = presentation.blurServiceColor
        }
        return ChatUnsupportedPapercutStyle(
            titleColor: onWallpaper,
            subtitleColor: onWallpaper.withAlphaComponent(0.8),
            iconColor: onWallpaper,
            actionColor: onWallpaper,
            panelColor: panelColor,
            panelBlurTint: panelBlurTint,
            pillColor: wellColor(presentation, onWallpaper: onWallpaper),
            isFlat: false,
            drawsTornEdges: tornEdges
        )
    }
}

public final class ChatUnsupportedPapercutLayout {
    public let title: String
    public let subtitle: String
    public let action: String
    public let style: ChatUnsupportedPapercutStyle

    public private(set) var titleLayout: LoomCoreTextBackend.LabelLayout?
    public private(set) var subtitleLayout: LoomCoreTextBackend.LabelLayout?
    public private(set) var actionLayout: LoomCoreTextBackend.LabelLayout?
    public var labelGap: CGFloat { papercutRowIconSpacing }
    public var lineGap: CGFloat { papercutRowTitleSpacing }

    private var pillSize: NSSize = .zero

    public private(set) var size: NSSize = .zero

    public init(title: String, subtitle: String, action: String, style: ChatUnsupportedPapercutStyle) {
        self.title = title
        self.subtitle = subtitle
        self.action = action
        self.style = style
    }

    public func measure(width: CGFloat) {
        let actionNode = Self.textNode(self.action, color: style.actionColor, font: .medium(.short), width: max(1, width), alignment: .center)
        self.actionLayout = actionNode
        self.pillSize = NSMakeSize(
            actionNode.size.width + papercutRowPillHorizontalInset * 2.0,
            actionNode.size.height + papercutRowPillVerticalInset * 2.0
        )

        let chrome = papercutRowIconSize + papercutRowIconSpacing + papercutRowActionSpacing + self.pillSize.width + self.horizontalPadding * 2.0
        let available = max(1.0, width - chrome)

        let titleNode = Self.textNode(title, color: style.titleColor, font: .medium(.text), width: available, alignment: .leading)
        let subtitleNode = Self.textNode(subtitle, color: style.subtitleColor, font: .normal(.short), width: available, alignment: .leading)
        self.titleLayout = titleNode
        self.subtitleLayout = subtitleNode

        let textBlockWidth = max(titleNode.size.width, subtitleNode.size.width)
        let textHeight = titleNode.size.height + papercutRowTitleSpacing + subtitleNode.size.height
        let rowHeight = max(papercutRowIconSize, max(textHeight, self.pillSize.height))
        let panelHeight = rowHeight + self.verticalPadding * 2.0

        if self.style.drawsTornEdges {
            let edges = papercutEdgeHeight * 2.0
            self.size = NSMakeSize(width, edges + papercutBandPanelGap * 2.0 + panelHeight)
        } else {
            self.size = NSMakeSize(min(width, chrome + textBlockWidth), panelHeight)
        }
    }

    private static func textNode(_ text: String, color: PlatformColor, font: LoomFont, width: CGFloat, alignment: LoomTextAlignment) -> LoomCoreTextBackend.LabelLayout {
        LoomCoreTextBackend.LabelLayout(.init(text, font: font, color: color.cgColor), width: width, alignment: alignment)
    }

    /// Flat rows have no padding on either side, so the icon's leading edge lands exactly on the
    /// paragraph text's `x` and the pill on the trailing edge of the content.
    private var horizontalPadding: CGFloat {
        return self.style.isFlat ? 0.0 : papercutPanelHorizontalPadding
    }

    /// Vertically a flat row keeps only the gap that clears the neighbouring blocks; a panel breathes.
    private var verticalPadding: CGFloat {
        return self.style.isFlat ? papercutBandPanelGap : papercutPanelVerticalPadding
    }

    public var panelCornerRadius: CGFloat {
        return papercutPanelCornerRadius
    }

    public func panelRect(in rect: CGRect) -> CGRect {
        return bandRect(in: rect, gap: papercutBandPanelGap)
    }

    public func cleanTearRect(in rect: CGRect) -> CGRect {
        return bandRect(in: rect, gap: 0)
    }

    private func bandRect(in rect: CGRect, gap: CGFloat) -> CGRect {
        guard style.drawsTornEdges else { return rect }
        let top = rect.minY + papercutEdgeHeight + gap
        let bottom = rect.maxY - papercutEdgeHeight - gap
        return CGRect(x: rect.minX, y: top, width: rect.width, height: max(0, bottom - top))
    }

    public func rowRect(in rect: CGRect) -> CGRect {
        return self.panelRect(in: rect).insetBy(dx: self.horizontalPadding, dy: 0.0)
    }

    /// The icon. Over the wallpaper it is a frosted surface of its own, masked to the silhouette — same
    /// reason as `pillRect`: one piece of math for the blurred view and for what is drawn.
    public func iconRect(in rect: CGRect) -> CGRect {
        let row = self.rowRect(in: rect)
        return CGRect(
            x: row.minX,
            y: row.minY + floorToScreenPixels(System.backingScale, (row.height - papercutRowIconSize) / 2.0),
            width: papercutRowIconSize,
            height: papercutRowIconSize
        )
    }

    public func pillRect(in rect: CGRect) -> CGRect {
        guard self.pillSize.width > 0, self.pillSize.height > 0 else {
            return .zero
        }
        let row = self.rowRect(in: rect)
        let textX = row.minX + papercutRowIconSize + papercutRowIconSpacing
        return CGRect(
            x: max(textX + papercutRowActionSpacing, row.maxX - self.pillSize.width),
            y: row.minY + floorToScreenPixels(System.backingScale, (row.height - self.pillSize.height) / 2.0),
            width: self.pillSize.width,
            height: self.pillSize.height
        )
    }
}
