import TelegramCore
import SwiftSignalKit
import HostedRows
import TGUIKit
import Cocoa
import TelegramTheme
import TelegramContext
import TelegramUtils
import InputDataUI


final class Bot_VerifyAccountRowItem : PeerInfoRowItem {
    fileprivate let context: any AccountContextProtocol
    fileprivate let peer: EnginePeer
    fileprivate let fileId: Int64
    fileprivate let loomEnvironment: LoomUIEnvironment?
    public init(_ initialSize: NSSize, stableId: AnyHashable, peer: EnginePeer, context: any AccountContextProtocol, fileId: Int64) {
        self.context = context
        self.peer = peer
        self.fileId = fileId
        self.loomEnvironment = (context as? LoomUIContextProviding)?.loomUI
        
        super.init(initialSize, height: 50, stableId: stableId)
    }
    
    public override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        _ = super.makeSize(width, oldWidth: oldWidth)
        return true
    }
    
    public override var height: CGFloat {
        return 40
    }
    
    public override func viewClass() -> AnyClass {
        return Bot_VerifyAccountRowView.self
    }
    
    public override var accessibilityLabel: String? {
        return peer._asPeer().displayTitle
    }
    
    public override var accessibilityRole: NSAccessibility.Role? {
        return .staticText
    }
    
    public override var accessibilityIncludesChildren: Bool {
        return false
    }
}

private final class Bot_VerifyAccountRowView : PeerInfoRowView {
    private var loomView: PeerInfoVerifyLoomView?
    private weak var boundItem: Bot_VerifyAccountRowItem?
    private var loomFailed = false
    private var loggedMissingLoom = false
        
    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
    }
    
    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func set(item: HostedRowItem, animated: Bool) {
        super.set(item: item, animated: animated)
        
        guard let item = item as? Bot_VerifyAccountRowItem else {
            return
        }

        setLoom(item)
    }
    
    override var backdorColor: NSColor {
        return theme.colors.listBackground
    }
    
    private func setLoom(_ item: Bot_VerifyAccountRowItem) {
        guard !loomFailed else { return }
        guard let environment = item.loomEnvironment else {
            if !loggedMissingLoom {
                loggedMissingLoom = true
                NSLog("Bot_VerifyAccountRowView: missing Loom environment for peer.info.verify")
            }
            loomView?.removeFromSuperview()
            loomView = nil
            boundItem = nil
            return
        }
        if loomView == nil {
            guard let created = PeerInfoVerifyLoomView.make(environment: environment) else {
                loomFailed = true
                NSLog("Bot_VerifyAccountRowView: failed to mount peer.info.verify")
                return
            }
            created.frame = bounds
            addSubview(created)
            loomView = created
        }
        guard boundItem !== item else { return }
        boundItem = item
        loomView?.bind(context: item.context, peer: item.peer, fileId: item.fileId)
    }

    override func layout() {
        super.layout()
        loomView?.frame = bounds
    }
}
