import Cocoa
import TGUIKit
final class CurrentRow: RowEnvironment {
    override func bind(_ item: RowItem, animated: Bool = false) {
        if item.highlightVerified, (!item.isLookSavedMessage || item.peerId != item.account.peerId) {
            let control = PremiumStatusControl.control(item.monoforumPeer ?? item.peer, account: item.account, inlinePacksContext: item.context?.inlinePacksContext, left: false, isSelected: isRowSelected, cached: self.statusControl, animated: animated)
            if let control = control {
                self.statusControl = control
                if control.superview !== self.container {
                    self.container.addSubview(control)
                }
            } else if let view = self.statusControl {
                performSubviewRemoval(view, animated: animated)
                self.statusControl = nil
            }
        } else if let view = self.statusControl {
            performSubviewRemoval(view, animated: animated)
            self.statusControl = nil
        }
        
        if item.highlightVerified, (!item.isLookSavedMessage || item.peerId != item.account.peerId) {
            let control = PremiumStatusControl.control(item.monoforumPeer ?? item.peer, account: item.account, inlinePacksContext: item.context?.inlinePacksContext, left: true, isSelected: isRowSelected, cached: self.leftStatusControl, animated: animated)
            if let control = control {
                self.leftStatusControl = control
                if control.superview !== self.container {
                    self.container.addSubview(control)
                }
            } else if let view = self.leftStatusControl {
                performSubviewRemoval(view, animated: animated)
                self.leftStatusControl = nil
            }
        } else if let view = self.leftStatusControl {
            performSubviewRemoval(view, animated: animated)
            self.leftStatusControl = nil
        }
        if let activity = item.inputActivity {
            if activities == nil {
                activities = ChatActivitiesModel()
            }
            guard let activities = activities else {return}
            
            let inputActivites: (PeerId, [(Peer, PeerInputActivity)]) = (item.peerId, [(item.peer, activity)])
            
            activities.update(with: inputActivites, for: max(frame.width - 60, 160), theme:theme.activity(key: 4, foregroundColor: item.customTheme?.accentColor ?? theme.colors.accent, backgroundColor: backdorColor), layout: { [weak self] show in
                self?.needsLayout = true
                self?.hiddenStatus = !show
                self?.needsDisplay = true
                self?.activities?.view?.isHidden = !show
            })
            if let view = activities.view, view.superview !== container {
                container.addSubview(view)
            }
            
        } else {
            hiddenStatus = true
            activities?.view?.removeFromSuperview()
        }
        updateStatusSubviewOrder()
    }
    private func updateStatusSubviewOrder() {
        let activityView = activities?.view
        let statusViews: (NSView?, NSView?, NSView?) = (statusControl, leftStatusControl, activityView?.superview === container ? activityView : nil)
        switch statusViews {
        case (nil, nil, nil):
            return
        case let (view?, nil, nil), let (nil, view?, nil), let (nil, nil, view?):
            container.addSubview(view)
            return
        default:
            break
        }
        let views = [statusViews.0, statusViews.1, statusViews.2].compactMap { $0 }
        let subviews = container.subviews
        if subviews.count < views.count || !zip(subviews.suffix(views.count), views).allSatisfy({ $0 === $1 }) {
            for view in views {
                container.addSubview(view)
            }
        }
    }
}
final class ReferenceRow: RowEnvironment {
    override func bind(_ item: RowItem, animated: Bool = false) {
        if item.highlightVerified, (!item.isLookSavedMessage || item.peerId != item.account.peerId) {
            let control = PremiumStatusControl.control(item.monoforumPeer ?? item.peer, account: item.account, inlinePacksContext: item.context?.inlinePacksContext, left: false, isSelected: isRowSelected, cached: self.statusControl, animated: animated)
            if let control = control {
                self.statusControl = control
                self.container.addSubview(control)
            } else if let view = self.statusControl {
                performSubviewRemoval(view, animated: animated)
                self.statusControl = nil
            }
        } else if let view = self.statusControl {
            performSubviewRemoval(view, animated: animated)
            self.statusControl = nil
        }
        
        if item.highlightVerified, (!item.isLookSavedMessage || item.peerId != item.account.peerId) {
            let control = PremiumStatusControl.control(item.monoforumPeer ?? item.peer, account: item.account, inlinePacksContext: item.context?.inlinePacksContext, left: true, isSelected: isRowSelected, cached: self.leftStatusControl, animated: animated)
            if let control = control {
                self.leftStatusControl = control
                self.container.addSubview(control)
            } else if let view = self.leftStatusControl {
                performSubviewRemoval(view, animated: animated)
                self.leftStatusControl = nil
            }
        } else if let view = self.leftStatusControl {
            performSubviewRemoval(view, animated: animated)
            self.leftStatusControl = nil
        }
        if let activity = item.inputActivity {
            if activities == nil {
                activities = ChatActivitiesModel()
            }
            guard let activities = activities else {return}
            
            let inputActivites: (PeerId, [(Peer, PeerInputActivity)]) = (item.peerId, [(item.peer, activity)])
            
            activities.update(with: inputActivites, for: max(frame.width - 60, 160), theme:theme.activity(key: 4, foregroundColor: item.customTheme?.accentColor ?? theme.colors.accent, backgroundColor: backdorColor), layout: { [weak self] show in
                self?.needsLayout = true
                self?.hiddenStatus = !show
                self?.needsDisplay = true
                self?.activities?.view?.isHidden = !show
            })
            container.addSubview(activities.view!)
            
        } else {
            hiddenStatus = true
            activities?.view?.removeFromSuperview()
        }
    }
}
