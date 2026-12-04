import Foundation
import Cocoa
import TGUIKit
import Postbox

public struct GiveawayChannel {
    public let peer: Peer
    public let text: TextViewLayout

    public var size: NSSize {
        return NSMakeSize(1 + 18 + 5 + text.layoutSize.width + 5, 20)
    }
    public var rect: NSRect

    public init(peer: Peer, text: TextViewLayout, rect: NSRect) {
        self.peer = peer
        self.text = text
        self.rect = rect
    }
}
