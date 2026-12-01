import Cocoa
import TGUIKit

private weak var profileOpenedFromHeader: NSObject?
private var profileOpenedFromHeaderTime: CFTimeInterval = 0

extension ChatController {
    public var headerAvatarView: NSView? {
        guard isLoaded() else {
            return nil
        }
        let avatar = genericView.bubblesView.avatarStoryControl
        guard avatar.window != nil, !avatar.isHiddenOrHasHiddenAncestor, !avatar.visibleRect.isEmpty else {
            return nil
        }
        return avatar
    }

    func markProfileOpenedFromHeader() {
        profileOpenedFromHeader = self
        profileOpenedFromHeaderTime = CACurrentMediaTime()
    }

    public func consumeProfileOpenedFromHeader() -> Bool {
        guard profileOpenedFromHeader === self else {
            return false
        }
        profileOpenedFromHeader = nil
        return CACurrentMediaTime() - profileOpenedFromHeaderTime < 2
    }
}
