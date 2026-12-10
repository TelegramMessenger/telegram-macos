import Foundation
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import Cocoa
import CoreText
import Localization
import TelegramContext
import TelegramTheme
import TelegramUtils
import FeatureNavigation
import InputDataUI
import InlineStickerLayer
import LoomUI

public final class ChatListAuctionInfoItem : ChatListRow {
    let title: NSAttributedString
    private(set) var titleLayout: LoomHostTextLayout?
    let status: NSAttributedString
    let buttonTitle: NSAttributedString
    let buttonTitleLayout: LoomHostTextLayout?
    private(set) var statusLayout: LoomHostTextLayout?
    fileprivate let info: UIChatListEntry.ChatListAuctionInfo
    fileprivate let context: any AccountContextProtocol
    public init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, info: UIChatListEntry.ChatListAuctionInfo) {
        self.info = info
        self.context = context
        let attr = NSMutableAttributedString()
        
        let title: String
        
        if info.active.count == 1 {
            if let startDate = info.active[0].gift.generic?.auctionStartDate, startDate > context.timestamp {
                title = L.chatList.upcomingAuction
            } else {
                title = L.chatList.activeAuctionTitleZeroValueHolder
            }
        } else {
            title = L.chatList.activeAuctionTitle(info.active.count)
        }
        
        
        attr.append(string: TINY_SPACE + title, color: theme.colors.text, font: .medium(.title))
        for active in info.active.reversed().prefix(3) {
            if let file = active.gift.generic?.file {
                attr.insert(.embeddedAnimated(file), at: 0)
            }
        }
        
        self.title = NSAttributedString(attributedString: attr)
        
        
        let infoText: String
        let infoColor: NSColor
        if info.active.count == 1 {
            let giftsPerRound = info.active[0].gift.generic?.auctionGiftsPerRound ?? 0

            if let place = info.active[0].place {
                infoText = place <= giftsPerRound
                    ? L.star.auctionOptionInfoYouAreWinning(Int(place))
                    : L.star.auctionOptionInfoOutbid
                infoColor = place <= giftsPerRound ? theme.colors.grayText : theme.colors.redUI
            } else {
                infoText = L.star.auctionOptionInfoOutbid
                infoColor = theme.colors.redUI
            }

        } else {
            let allWinning = info.active.filter { value in
                let perRound = value.gift.generic?.auctionGiftsPerRound ?? 0
                let place = value.place ?? .max
                return place <= perRound
            }.count == info.active.count
            
            let outbidCount = info.active.filter { value in
                let perRound = value.gift.generic?.auctionGiftsPerRound ?? 0
                let place = value.place ?? .max
                return place > perRound
            }.count
            
            if allWinning {
                infoText = L.star.auctionOptionInfoYouAreWinningInAll
                infoColor = theme.colors.grayText
            } else if outbidCount == info.active.count {
                infoText = L.star.auctionOptionInfoYouHaveBeenOutbidInAll
                infoColor = theme.colors.redUI
            } else {
                infoText = L.star.auctionOptionInfoOutbidCountable(outbidCount)
                infoColor = theme.colors.redUI
            }

        }
        
        self.status = .initialize(string: infoText, color: infoColor, font: .normal(.text))
        let buttonTitle = NSAttributedString.initialize(string: L.chatList.auctionInfoView, color: theme.colors.underSelectedColor, font: .medium(.text))
        self.buttonTitle = buttonTitle
        self.buttonTitleLayout = TextSystem.shapeAttributedText(buttonTitle, maxWidth: .greatestFiniteMagnitude, alignment: .center, lineLimit: 1)
        super.init(initialSize, stableId: stableId)

        _ = self.makeSize(initialSize.width)
    }
    
    public override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        _ = super.makeSize(width, oldWidth: oldWidth)
        
        titleLayout = makeTitleLayout(width: width - 40)
        statusLayout = TextSystem.shapeAttributedText(status, maxWidth: width - 40, alignment: .natural)

        return true
    }
    
    private func makeTitleLayout(width: CGFloat) -> LoomHostTextLayout? {
        let text = NSMutableAttributedString(attributedString: title)
        var markers: [(range: NSRange, id: String)] = []
        title.enumerateAttribute(TextInputAttributes.embedded, in: NSRange(location: 0, length: title.length)) { value, range, _ in
            guard let sticker = value as? InlineStickerItem, case let .attribute(emoji) = sticker.source, let file = emoji.file else { return }
            markers.append((range, ChatListLoomRows.AuctionGiftFiles.id(for: file)))
            text.addAttribute(.foregroundColor, value: NSColor.clear, range: range)
            text.removeAttribute(TextInputAttributes.embedded, range: range)
        }
        let shape = TextSystem.shapeAttributedParagraph(text, width: width, defaultFont: .normal(.text))
        guard !shape.lines.isEmpty else { return nil }
        let lines = shape.lines.map(\.line)
        let origins = shape.lines.map { line in
            let penOffset = CTLineGetPenOffsetForFlush(line.line, line.flush, shape.size.width)
            return CGPoint(x: line.frame.minX + penOffset, y: line.frame.minY)
        }
        let layout = LoomHostTextLayout(lines: lines, origins: origins, size: shape.size, lineHeight: shape.lineHeight,
                                        string: text, paletteIdentity: 0, supported: true)
        guard let layout, !markers.isEmpty else { return layout }
        let emojis = markers.compactMap { marker -> (range: NSRange, id: String, rect: CGRect)? in
            guard let rect = layout.embeddedRect(for: marker.range), rect.width > 10 else { return nil }
            return (marker.range, marker.id, rect)
        }
        return LoomHostTextLayout(lines: lines, origins: origins, size: shape.size, lineHeight: shape.lineHeight,
                                  string: text, paletteIdentity: 0, supported: true, emojis: emojis)
    }

    public override var height: CGFloat {
        return 6 + (titleLayout?.size.height ?? 0) + 2 + (statusLayout?.size.height ?? 0) + 6
    }
    
    public override var accessibilityLabel: String? {
        return TGUIKitAccessibility.spokenText(title).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    public override var accessibilityValue: String? {
        return TGUIKitAccessibility.spokenText(status)
    }
    
    public func invoke() {
        
        let context = self.context
        
        
        if self.info.active.count == 1 {
            
            let value = self.info.active[0]
            let peerId = value.myState.bidPeerId ?? context.peerId
            
            let giftId = value.gift.generic?.id ?? value.gift.unique?.id ?? 0
            _ = showModalProgress(signal: context.giftAuctionsManager.auctionContext(for: .giftId(giftId)), for: context.window).startStandalone(next: { auctionContext in
                if let auctionContext {
                    if let modal = AppActions.perform(.featureMakeStarAuctionBidModal, context, (peerId, value.gift.generic!, auctionContext)) ?? nil {
                        showModal(with: modal, for: context.window)
                    }
                } else {
                    showModalText(for: context.window, text: L.auction.errorNotExists)
                }
            })
            
        } else {
            if let modal = LoomScreens.modal("stars.auction.list", context: context, native: ["activeState": self.info.active]) as? LoomModalController {
                modal.screen.titleText = L.star.auctionListActiveAuctions(self.info.active.count)
                showModal(with: modal, for: context.window)
            }
        }
    }
}
