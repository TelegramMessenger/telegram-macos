import Cocoa
import Foundation
import TGUIKit
import TelegramCore
import Postbox
import Localization
import TelegramContext
import TelegramTheme
import TelegramUtils

private let avatarSize = NSMakeSize(60, 60)

public final class ChannelSuggestData {
    
    public struct Channel {
        public let peer: Peer
        public let name: TextViewLayout
        public let subscribers: TextViewLayout
        public let locked: Bool
        public var size: NSSize {
            return NSMakeSize(avatarSize.width + 20, avatarSize.height + name.layoutSize.height + 4 + 10)
        }
    }
    
    public private(set) var channels:[Channel] = []
    public private(set) var size: NSSize = .zero
    
    public init(channels: RecommendedChannels, context: any AccountContextProtocol, presentation: TelegramPresentationTheme) {
        var list: [Channel] = []
        for channel in channels.channels {
            let attr = NSMutableAttributedString()
            let isPremium: Bool = context.isPremium
            let nameText: String
            let color: NSColor
            let subscribersText: String
            let limit = context.appConfiguration.getGeneralValue("recommended_channels_limit_premium", orElse: 0)
            if !isPremium, channel == channels.channels.last {
                nameText = L.peerMedia.similarChannelsMoreChannels
                color = presentation.colors.grayText
                subscribersText = "+\(Int(limit) - channels.channels.count)"
            } else {
                nameText = channel.peer._asPeer().displayTitle
                color = presentation.colors.text
                subscribersText = Int(channel.subscribers).prettyNumber
            }
            
            attr.append(string: nameText, color: color, font: .normal(.short))
            let name = TextViewLayout(attr, maximumNumberOfLines: 2, alignment: .center)
            name.measure(width: avatarSize.width + 20)
            
            let subscribers: TextViewLayout = .init(.initialize(string: subscribersText, color: .white, font: .medium(10)), maximumNumberOfLines: 1, alignment: .center)
            subscribers.measure(width: avatarSize.width + 20)
            
            
            let value = Channel(peer: channel.peer._asPeer(), name: name, subscribers: subscribers, locked: !isPremium && channel == channels.channels.last)
            list.append(value)
        }
        self.channels = list
    }
    
    public func makeSize(width: CGFloat) {
        let effective_w: CGFloat = channels.reduce(0, {
            $0 + $1.size.width
        })
        let effective_h: CGFloat = channels.map { $0.size.height }.max()!
        self.size = NSMakeSize(min(effective_w, width), effective_h + 40)
    }
}
