import Foundation
import DateUtils
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import Cocoa
import TelegramContext
import TelegramUtils
import TelegramTheme
import MessageTextUtils
import Localization
import LoomUI
final class PersonalChannelRowItem: PeerInfoRowItem {
    static let avatarFrame = CGRect(x: 12, y: 10, width: 50, height: 50)
    static let titleOrigin = CGPoint(x: avatarFrame.maxX + 10, y: avatarFrame.minY)
    let headerTitle: String
    let headerSubscribers: String?
    let title: String
    let titleFont: NSFont
    let titleColor: NSColor
    let preview: NSAttributedString
    let date: String?
    let dateFont: NSFont
    let dateColor: NSColor
    private let naturalDateWidth: CGFloat
    let context: any AccountContextProtocol
    let peer: EnginePeer
    let message: EngineMessage?
    let isLoading: Bool
    init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, item: UserInfoPersonalChannel, viewType: PeerInfoViewType, action:@escaping()->Void) {
        self.context = context
        self.peer = item.peer
        self.headerTitle = L.peerInfo.personalChannelTitle.uppercased()
        self.headerSubscribers = item.subscribers.map {
            L.peer.statusSubscribers(Int($0)).replacingOccurrences(of: "\($0)", with: $0.formattedWithSeparator)
        }
        self.title = item.peer._asPeer().displayTitle
        self.titleFont = .medium(.text)
        self.titleColor = theme.colors.text
        self.preview = chatListText(account: context.account, for: item.message?._asMessage())
        self.message = item.message
        self.isLoading = item.isLoading
        let dateFont: NSFont = .normal(.short)
        let dateColor = theme.colors.grayText
        self.dateFont = dateFont
        self.dateColor = dateColor
        if let message = item.message {
            let time = TimeInterval(message.timestamp) - context.timeDifference
            let date = DateUtils.string(forMessageListDate: Int32(time))
            self.date = date
            let text = NSAttributedString.initialize(string: date, color: dateColor, font: dateFont)
            self.naturalDateWidth = TextSystem.shapeAttributedText(text, maxWidth: .greatestFiniteMagnitude,
                                                                   alignment: .natural, lineLimit: 1)?.size.width ?? 0
        } else {
            self.date = nil
            self.naturalDateWidth = 0
        }
        super.init(initialSize, height: 98, stableId: stableId, viewType: viewType, action: action,
                   inset: NSEdgeInsets(top: 29), customTheme: .init(cardLayout: PeerInfoCardAppearance.cardLayout))
    }

    override var accessibilityLabel: String? {
        return peer._asPeer().displayTitle
    }
    
    override var accessibilityValue: String? {
        let parts = [TGUIKitAccessibility.spokenText(preview), date.map { TGUIKitAccessibility.spokenText(NSAttributedString(string: $0)) } ?? ""].filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
    
    override var accessibilityRole: NSAccessibility.Role? {
        return .button
    }
    
    override var accessibilityIncludesChildren: Bool {
        return false
    }
    
    override func accessibilityPerformPress() -> Bool {
        action()
        return true
    }
    
    func titleWidth(colored: Bool) -> CGFloat {
        let dateInset: CGFloat = colored || date != nil ? naturalDateWidth + 5 : 0
        let available = blockWidth - 80 - dateInset
        return colored ? max(1, available) : max(.leastNormalMagnitude, available)
    }
}
