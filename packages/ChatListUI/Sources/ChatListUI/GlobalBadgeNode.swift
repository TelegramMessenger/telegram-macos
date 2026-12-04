import Cocoa
import FoundationUtils
import TelegramUtils
import TGUIKit
import Postbox
import SwiftSignalKit
import TelegramCore
import InAppSettings
import TelegramContext
import TelegramTheme
import ColorPalette



public class GlobalBadgeNode: Node {
    private let account:Account
    private let sharedContext: any SharedAccountContextProtocol
    private let disposable:MetaDisposable = MetaDisposable()
    private var textLayout:(TextNodeLayout, TextNode)?
    public var customLayout: Bool = false
    public private(set) var unreadCount: Int32 = 0
    public var onUpdate:(()->Void)?
    private var attributedString:NSAttributedString? {
        didSet {
            if let attributedString = attributedString {
                textLayout = TextNode.layoutText(maybeNode: nil,  attributedString, nil, 1, .middle, NSMakeSize(CGFloat.greatestFiniteMagnitude, CGFloat.greatestFiniteMagnitude), nil, false, .left)
                size = NSMakeSize(textLayout!.0.size.width + 8, textLayout!.0.size.height + 7)
                size = NSMakeSize(max(size.height,size.width), size.height)
            } else {
                textLayout = nil
                size = NSZeroSize
            }
            setNeedDisplay()
            if let superview = view?.superview as? View, !self.customLayout {
                superview.customHandler.layout = { [weak self] view in
                    if let strongSelf = self {
                        var origin:NSPoint = NSZeroPoint
                        let center = view.focus(strongSelf.size)
                        origin = NSMakePoint(floorToScreenPixels(System.backingScale, center.midX), 4)
                        origin.x = min(view.frame.width - strongSelf.size.width - 4, origin.x)
                        strongSelf.frame = NSMakeRect(origin.x,origin.y,strongSelf.size.width,strongSelf.size.height)
                    }
                }
            }
            view?.superview?.needsLayout = true
            onUpdate?()
        }
    }
    
    public override func update() {
        guard let text = self.attributedString?.mutableCopy() as? NSMutableAttributedString else {
            return
        }
        text.addAttribute(.foregroundColor, value: textColor, range: text.range)
        self.attributedString = text
    }
    
    public override func setNeedDisplay() {
        super.setNeedDisplay()
    }
    
    public var isSelected: Bool = false {
        didSet {
            if oldValue != self.isSelected {
                update()
            }
        }
    }
    
    private let getColor: (Bool) -> NSColor

    private var textColor: NSColor {
        return getColor(isSelected) == theme.tabBar.badgeColor ? theme.tabBar.badgeTextColor : theme.colors.underSelectedColor
    }
    
    public init(_ account: Account, sharedContext: any SharedAccountContextProtocol, dockTile: Bool = false, collectAllAccounts: Bool = false, view: View? = nil, getColor: @escaping(Bool) -> NSColor = { _ in theme.tabBar.badgeColor }, fontSize: CGFloat = .small, removeWhenSidebar: Bool = false) {
        self.account = account
        self.sharedContext = sharedContext
        self.getColor = getColor
        super.init(view)
        
        struct Result : Equatable {
            let dockText: String?
            let total:Int32
            init(dockText: String?, total: Int32) {
                self.dockText = dockText
                self.total = max(total, 0)
            }
        }
        
        let signal: Signal<[(Int32, RenderedTotalUnreadCountType)], NoError>
        if collectAllAccounts {
            signal = sharedContext.activeAccountsWithInfo |> mapToSignal { primaryId, accounts in
                return combineLatest(accounts.filter { $0.account.id != account.id }.map { renderedTotalUnreadCount(accountManager: sharedContext.accountManager, postbox: $0.account.postbox) })
            }
        } else {
            signal = renderedTotalUnreadCount(accountManager: sharedContext.accountManager, postbox: account.postbox) |> map { [$0] }
        }
        
        let excludedCounts: Signal<[ExcludedUnreadCount], NoError>
        if collectAllAccounts {
            excludedCounts = sharedContext.activeAccountsWithInfo |> mapToSignal { _, accounts -> Signal<[ExcludedUnreadCount], NoError> in
                let others = accounts.filter { $0.account.id != account.id }
                if others.isEmpty {
                    return .single([])
                }
                return combineLatest(others.map { info in
                    return excludedPeerIds(account: info.account) |> distinctUntilChanged |> mapToSignal { excludedUnreadCounts(account: info.account, peerIds: $0) }
                }) |> map { $0.flatMap { $0 } }
            }
        } else {
            excludedCounts = excludedPeerIds(account: account) |> distinctUntilChanged |> mapToSignal { excludedUnreadCounts(account: account, peerIds: $0) }
        }

        let baseSignal: Signal<Result, NoError> = combineLatest(signal, appNotificationSettings(accountManager: sharedContext.accountManager), excludedCounts) |> map { (counts, inAppSettings, excludedCounts) in
            let excludedValue = excludedUnreadValue(excludedCounts, inAppSettings: inAppSettings)
            var dockText: String?
            let totalValue = !inAppSettings.badgeEnabled ? 0 : (collectAllAccounts && !inAppSettings.notifyAllAccounts ? 0 : max(0, counts.reduce(0, { $0 + $1.0 }) - excludedValue))
            if totalValue > 0 {
                dockText = "\(max(0, totalValue))"
            }
            return Result(dockText: dockText, total: totalValue)
        } |> deliverOnMainQueue
        
        let s = combineLatest(baseSignal, chatListFolderSettings(account.postbox)) |> map {
            return Result(dockText: $0.dockText, total: $1.sidebar && removeWhenSidebar ? 0 : $0.total)
        } |> deliverOnMainQueue
        
        self.disposable.set(s.start(next: { [weak self] result in
            if let strongSelf = self {
                strongSelf.unreadCount = result.total
                                
                if result.total == 0 {
                    strongSelf.attributedString = nil
                } else {
                    strongSelf.attributedString = .initialize(string: Int(result.total).prettyNumber, color: strongSelf.textColor, font: .bold(fontSize))
                }
                
                if dockTile, NSApplication.shared.dockTile.badgeLabel != result.dockText {
                    NSApplication.shared.dockTile.badgeLabel = result.dockText
                    forceUpdateStatusBarIconByDockTile(sharedContext: sharedContext)
                }
            }
        }))
    }
    
    override public func draw(_ layer: CALayer, in ctx: CGContext) {
        
        if let view = view {
            ctx.setFillColor(getColor(isSelected).cgColor)
            
            ctx.round(self.size, self.size.height/2.0)
            ctx.fill(layer.bounds)
            
            if let textLayout = textLayout {
                let focus = view.focus(textLayout.0.size)
                textLayout.1.draw(focus, in: ctx, backingScaleFactor: view.backingScaleFactor, backgroundColor: view.backgroundColor)
            }
        }
    }
    
    deinit {
        disposable.dispose()
    }
    
}

public func forceUpdateStatusBarIconByDockTile(sharedContext: any SharedAccountContextProtocol) {
    if let count = Int(NSApplication.shared.dockTile.badgeLabel ?? "0") {
        var color: NSColor = .black
        if #available(OSX 10.14, *) {
            if systemAppearance.name != .aqua {
                color = .white
            }
        }
        if #available(OSX 11.0, *) {
            color = .white
        }
        resourcesQueue.async {
            let icon = generateStatusBarIcon(count, color: color)
            Queue.mainQueue().async {
                 sharedContext.updateStatusBarImage(icon)
            }
        }
       
    }
}

private func generateStatusBarIcon(_ unreadCount: Int, color: NSColor) -> NSImage {
    let icon = TelegramThemeHooks.shared.image(.statusIcon)
    
    var string = "\(unreadCount)"
    if string.count > 3 {
        string = ".." + string.nsstring.substring(from: string.length - 2)
    }
    let attributedString = NSAttributedString.initialize(string: string, color: .white, font: .medium(8))
    
    let textLayout = TextNode.layoutText(maybeNode: nil,  attributedString, nil, 1, .start, NSMakeSize(18, CGFloat.greatestFiniteMagnitude), nil, false, .center)
    
    let generated: CGImage?
    if unreadCount > 0 {
        generated = generateImage(NSMakeSize(max((textLayout.0.size.width + 4), (textLayout.0.size.height + 4)), (textLayout.0.size.height + 2)), rotatedContext: { size, ctx in
            let rect = NSMakeRect(0, 0, size.width, size.height)
            ctx.clear(rect)
            
            ctx.setFillColor(NSColor.red.cgColor)
            
            
            ctx.round(size, size.height/2.0)
            ctx.fill(rect)
            
            ctx.setBlendMode(.clear)
            let focus = NSMakePoint((rect.width - textLayout.0.size.width) / 2, (rect.height - textLayout.0.size.height) / 2)
            textLayout.1.draw(NSMakeRect(focus.x, 2, textLayout.0.size.width, textLayout.0.size.height), in: ctx, backingScaleFactor: 2.0, backgroundColor: .white)
            
        })!
    } else {
        generated = nil
    }
        
    let full = generateImage(NSMakeSize(24, 20), contextGenerator: { size, ctx in
        let rect = NSMakeRect(0, 0, size.width, size.height)
        ctx.clear(rect)
        
 
        ctx.draw(icon.precomposed(color), in: NSMakeRect((size.width - icon.size.width) / 2, 2, icon.size.width, icon.size.height))
        
        
        if let generated = generated {
            ctx.setBlendMode(.clear)
            
            let cgPath = CGMutablePath()
            
            let clearSize = NSMakeSize(generated.size.width + 1, generated.size.height + 1)
            cgPath.addRoundedRect(in: NSMakeRect(rect.width - clearSize.width / System.backingScale, 0, clearSize.width / System.backingScale, clearSize.height / System.backingScale), cornerWidth: clearSize.height / System.backingScale / 2, cornerHeight: clearSize.height / System.backingScale / 2)
            
            ctx.addPath(cgPath)
            ctx.fillPath()
            ctx.setBlendMode(.normal)
            ctx.draw(generated, in: NSMakeRect(rect.width - generated.size.width / System.backingScale, 0, generated.size.width / System.backingScale, generated.size.height / System.backingScale))
        }
    })!
    let image = NSImage(cgImage: full, size: full.backingSize)
    image.isTemplate = true
    return image
}
