import Cocoa
import Foundation
import TGUIKit
import LoomCore
import LoomUI
import TelegramCore
import Postbox
import Localization
import TelegramTheme
import TelegramContext
import TelegramUtils
import TelegramMediaUtils
import InlineStickerLayer
import StarsUI
import InputDataUI

struct GiftCraftingInlineText {
    let attributed: NSAttributedString
    private let display: NSAttributedString

    init(_ attributed: NSAttributedString) {
        self.attributed = attributed
        var embeddedRange: NSRange?
        attributed.enumerateAttribute(TextInputAttributes.embedded, in: NSRange(location: 0, length: attributed.length)) { value, range, stop in
            if value is InlineStickerItem {
                embeddedRange = range
                stop.pointee = true
            }
        }
        if let embeddedRange {
            let prepared = NSMutableAttributedString(attributedString: attributed)
            prepared.removeAttribute(TextInputAttributes.embedded, range: embeddedRange)
            prepared.addAttribute(.foregroundColor, value: NSColor.clear, range: embeddedRange)
            self.display = prepared
        } else {
            self.display = attributed
        }
    }

    func shape(width: CGFloat) -> LoomHostTextLayout? {
        TextSystem.shapeAttributedText(display, maxWidth: width, alignment: .center)
    }
}

enum GiftCraftingAreaText {
    static func giftName(_ data: GiftCraftingAreaData) -> String? {
        if let firstGift = data.selectedSlots.compactMap({ $0 }).first, let unique = firstGift.gift.unique {
            return "\(unique.title) #\(unique.number)"
        }
        return nil
    }

    static func title() -> NSAttributedString {
        .initialize(string: L.starGift.craftTitle, color: .white, font: .medium(.title))
    }

    static func description(_ data: GiftCraftingAreaData) -> GiftCraftingInlineText {
        let attributed = NSMutableAttributedString()
        attributed.append(string: L.starGift.craftDescription(clown_space, giftName(data) ?? "gift"), color: NSColor.white.withAlphaComponent(0.7), font: .normal(.text))
        if let giftFile = data.giftFile {
            attributed.insertEmbedded(.embeddedAnimated(giftFile), for: clown)
        }
        attributed.detectBoldColorInString(with: .medium(.text))
        return GiftCraftingInlineText(attributed)
    }

    static func variants(_ data: GiftCraftingAreaData) -> GiftCraftingInlineText {
        let attributed = NSMutableAttributedString()
        attributed.append(string: L.starGift.craftViewAllModels(clown_space), color: .white, font: .medium(.short))
        if let giftFile = data.giftFile {
            attributed.insertEmbedded(.embeddedAnimated(giftFile), for: clown)
        }
        return GiftCraftingInlineText(attributed)
    }

    static func failedTitle() -> NSAttributedString {
        .initialize(string: L.starGift.craftFailed, color: NSColor(0xFF4444), font: .medium(20))
    }

    static func failedDescription(giftCount: Int) -> NSAttributedString {
        let color = NSColor(0xE8C1B2)
        let lostText = giftCount == 1 ? L.starGift.craftGiftLost : L.starGift.craftGiftsLost(giftCount)
        let attributed = NSMutableAttributedString()
        attributed.append(.initialize(string: L.starGift.craftFailedDescription + "\n", color: color, font: .normal(.text)))
        attributed.append(.initialize(string: lostText, color: color, font: .bold(.text)))
        return attributed
    }

    static func percent(_ value: Int) -> NSAttributedString {
        .initialize(string: "\(value)%", color: .white, font: .medium(8))
    }

    static func spoken(_ text: NSAttributedString) -> String {
        TGUIKitAccessibility.spokenText(text).replacingOccurrences(of: clown, with: "")
    }

    static func hex(_ color: NSColor) -> String {
        let c = color.usingColorSpace(.sRGB) ?? color
        func byte(_ value: CGFloat) -> UInt32 {
            UInt32(max(0, min(255, (value * 255).rounded())))
        }
        let packed = byte(c.redComponent) << 24 | byte(c.greenComponent) << 16 | byte(c.blueComponent) << 8 | byte(c.alphaComponent)
        return "#" + String(format: "%08x", packed)
    }

    static func weight(_ font: NSFont) -> String {
        let traits = font.fontDescriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any]
        let value = (traits?[.weight] as? CGFloat) ?? 0
        if value >= NSFont.Weight.bold.rawValue - 0.01 { return "bold" }
        if value >= NSFont.Weight.semibold.rawValue - 0.01 { return "semibold" }
        if value >= NSFont.Weight.medium.rawValue - 0.01 { return "medium" }
        return "regular"
    }

    static func spans(_ text: NSAttributedString, giftFile: TelegramMediaFile?) -> Value {
        var result: [Value] = []
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, range, _ in
            let string = text.attributedSubstring(from: range).string
            guard !string.isEmpty else { return }
            let font = attributes[.font] as? NSFont ?? .normal(.text)
            let color = attributes[.foregroundColor] as? NSColor ?? .white
            var record: [String: Value] = [
                "text": .string(string),
                "size": .double(Double(font.pointSize)),
                "weight": .string(weight(font)),
                "color": .string(hex(color)),
            ]
            if attributes[TextInputAttributes.embedded] is InlineStickerItem, let giftFile {
                record["emoji"] = .string(LoomStickerFiles.name(giftFile))
            }
            result.append(.record(record))
        }
        return .list(result)
    }
}

struct GiftCraftingAreaLayout {
    static let slotsEndY: CGFloat = 204
    static let width: CGFloat = 340

    struct Chance {
        let index: Int
        let isBackdrop: Bool
        let indicator: GiftCraftChanceIndicator
        let origin: CGPoint
        let pillSize: CGSize
    }

    let width: CGFloat
    let height: CGFloat
    let description: GiftCraftingInlineText
    let variants: GiftCraftingInlineText
    let descriptionY: CGFloat
    let chances: [Chance]
    let variantsFrame: CGRect
    let variantsTextOrigin: CGPoint
    let chevronOrigin: CGPoint
    let craftY: CGFloat

    static func make(data: GiftCraftingAreaData, width: CGFloat) -> GiftCraftingAreaLayout {
        let description = GiftCraftingAreaText.description(data)
        let variants = GiftCraftingAreaText.variants(data)
        let descriptionLayout = description.shape(width: width - 40)
        let variantsLayout = variants.shape(width: width - 40)
        let descriptionHeight = descriptionLayout?.size.height ?? 0

        let totalIndicators = data.backdropChances.count + data.patternChances.count
        let hasTwoRows = totalIndicators > 5
        let reservedIndicatorsHeight: CGFloat = hasTwoRows ? 90 : 40
        let fixedHeight: CGFloat = 30 + 10 + 150 + 20 + 15 + 10 + 26 + 25 + 40 + 30
        let height: CGFloat = fixedHeight + descriptionHeight + reservedIndicatorsHeight

        let descriptionY = slotsEndY + 20
        let indicatorsY = descriptionY + descriptionHeight + 15

        let all = data.backdropChances + data.patternChances
        let indicatorSize: CGFloat = 40
        let indicatorGap: CGFloat = 20
        let rowGap: CGFloat = 10
        var containerWidth: CGFloat = 0
        var containerHeight: CGFloat = 0
        var locals: [CGPoint] = []
        if !all.isEmpty {
            if hasTwoRows {
                let row2Count = (all.count + 1) / 2
                let row1Count = all.count - row2Count
                let row1Width = CGFloat(row1Count) * indicatorSize + CGFloat(max(0, row1Count - 1)) * indicatorGap
                let row2Width = CGFloat(row2Count) * indicatorSize + CGFloat(max(0, row2Count - 1)) * indicatorGap
                containerWidth = max(row1Width, row2Width)
                containerHeight = indicatorSize * 2 + rowGap
                var x = (containerWidth - row1Width) / 2
                for _ in 0 ..< row1Count {
                    locals.append(CGPoint(x: x, y: 0))
                    x += indicatorSize + indicatorGap
                }
                x = (containerWidth - row2Width) / 2
                for _ in 0 ..< row2Count {
                    locals.append(CGPoint(x: x, y: indicatorSize + rowGap))
                    x += indicatorSize + indicatorGap
                }
            } else {
                containerWidth = CGFloat(all.count) * indicatorSize + CGFloat(max(0, all.count - 1)) * indicatorGap
                containerHeight = indicatorSize
                var x: CGFloat = 0
                for _ in all {
                    locals.append(CGPoint(x: x, y: 0))
                    x += indicatorSize + indicatorGap
                }
            }
        }
        let containerX = round((width - containerWidth) / 2)
        var chances: [Chance] = []
        for (index, indicator) in all.enumerated() {
            let pill = TextSystem.shapeAttributedText(GiftCraftingAreaText.percent(indicator.percent), maxWidth: .greatestFiniteMagnitude, alignment: .center)?.size ?? .zero
            chances.append(Chance(
                index: index,
                isBackdrop: index < data.backdropChances.count,
                indicator: indicator,
                origin: CGPoint(x: containerX + locals[index].x, y: indicatorsY + locals[index].y),
                pillSize: CGSize(width: pill.width + 6, height: pill.height + 5)
            ))
        }

        let variantsLabel = variantsLayout?.size ?? .zero
        let chevronWidth: CGFloat = 6
        let chevronSpacing: CGFloat = 4
        let variantsSize = CGSize(width: variantsLabel.width + chevronWidth + chevronSpacing + 20, height: variantsLabel.height + 8)
        let variantsY = indicatorsY + containerHeight + 10
        let variantsFrame = CGRect(x: round((width - variantsSize.width) / 2), y: variantsY, width: variantsSize.width, height: variantsSize.height)
        let variantsTextOrigin = CGPoint(x: 8, y: round((variantsSize.height - variantsLabel.height) / 2) - 1)
        let chevronOrigin = CGPoint(x: variantsTextOrigin.x + variantsLabel.width + chevronSpacing + 2, y: round((variantsSize.height - 10) / 2))
        let craftY = variantsFrame.maxY + 25

        return GiftCraftingAreaLayout(
            width: width,
            height: height,
            description: description,
            variants: variants,
            descriptionY: descriptionY,
            chances: chances,
            variantsFrame: variantsFrame,
            variantsTextOrigin: variantsTextOrigin,
            chevronOrigin: chevronOrigin,
            craftY: craftY
        )
    }
}
