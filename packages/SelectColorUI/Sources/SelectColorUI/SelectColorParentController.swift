import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import Localization
import TelegramTheme
import TelegramContext
import TelegramUtils
import InputDataUI
import InlineStickerLayer

private final class CenterView: TitledBarView {
    private static let horizontalInset: CGFloat = 30
    let tabsView = GlassTabsView(frame: .zero)

    init(controller: ViewController, account: Account, selectedIndex: Int) {
        super.init(controller: controller)
        addSubview(tabsView)
        updateLocalizationAndTheme(theme: theme)

        let tabs: [GlassTabsView.Tab] = [
            .init(id: 0, title: strings().selectColorTabProfile),
            .init(id: 1, title: strings().selectColorTabName)
        ]
        tabsView.update(tabs: tabs, selected: Int64(selectedIndex), account: account, animated: false)
    }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        tabsView.groupAccessibilityLabel = strings().voiceOverSegmentApplyColorTo
        tabsView.updateLocalizationAndTheme(theme: theme)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    override func layout() {
        super.layout()
        let tabsSize = tabsView.size(fitting: max(0, bounds.width - Self.horizontalInset * 2))
        let x = floorToScreenPixels(backingScaleFactor, (bounds.width - tabsSize.width) / 2)
        let y = floorToScreenPixels(backingScaleFactor, (bounds.height - tabsSize.height) / 2)
        tabsView.apply(frame: NSRect(origin: NSPoint(x: x, y: y), size: tabsSize), transition: .immediate)
    }
}


public final class SelectColorParentController : SectionViewController {
    fileprivate let peer: Peer
    fileprivate let callback: SelectColorCallback?
    fileprivate let profileController: InputDataController
    fileprivate let nameController: InputDataController
    fileprivate let context: any AccountContextProtocol
    
    fileprivate let profileData = SelectColorControllerCollectData()
    fileprivate let nameData = SelectColorControllerCollectData()
    private let saveAction = SelectColorSaveAction()
    
    public init(_ context: any AccountContextProtocol, peer: Peer, callback: SelectColorCallback? = nil) {
        self.peer = peer
        self.callback = callback
        self.context = context
        
        

        self.profileController = SelectColorController(context: context, peer: peer, callback: callback, destination: .profile, dataCollector: profileData)
        self.nameController = SelectColorController(context: context, peer: peer, callback: callback, destination: .name, dataCollector: nameData)
        var items:[SectionControllerItem] = []
        items.append(SectionControllerItem(title: { "" }, controller: profileController))
        items.append(SectionControllerItem(title: { "" }, controller: nameController))
        super.init(sections: items, selected: 0, hasBar: true)
        for controller in [self.profileController, self.nameController] {
            let willAppear = controller.willAppear
            controller.willAppear = { [weak self] controller in
                self?.saveAction.setActive(true)
                willAppear?(controller)
            }
            let didAppear = controller.didAppear
            controller.didAppear = { [weak self] controller in
                self?.saveAction.setActive(true)
                didAppear?(controller)
            }
            let willDisappear = controller.willDisappear
            controller.willDisappear = { [weak self] controller in
                self?.saveAction.setActive(false)
                willDisappear?(controller)
            }
        }


    }
    
    public override func getCenterBarViewOnce() -> TitledBarView {
        return CenterView(controller: self, account: context.account, selectedIndex: selectedIndex)
    }
    
    
    public override var enableBack: Bool {
        return true
    }
    
    public override var supportSwipes: Bool {
        return self.selectedIndex == 0
    }
    
    public override func getRightBarViewOnce() -> BarView {
        return TextButtonBarView(controller: self, text: strings().modalApply, style: navigationButtonStyle)
    }
    
    public override func viewDidLoad() {
        super.viewDidLoad()
        
        centerView.tabsView.didSelect = { [weak self] id in
            self?.select(Int(id), true)
        }

        self.selectorPositionHandler = { [weak self] position, animated in
            self?.centerView.tabsView.setSelection(position: position, animated: animated)
        }
        
        rightBarView.set(handler: { [weak self] _ in
            self?.collectAndInvoke()
        }, for: .Click)
    }
    
    private func collectAndInvoke() {
        guard self.saveAction.isActive, !self.saveAction.isPending, self.isLoaded(), let window = self.view.window as? Window else { return }
        guard self.peer.id == self.context.peerId, self.peer is TelegramUser else { return }
        let profileData = self.profileData.getData()
        let nameData = self.nameData.getData()
        
        if case .peerId(peer.id) = nameData?.selected_Gift?.owner {
            var bp = 0
            bp += 1
        } else if let unique = nameData?.selected_Gift {
            self.nameData.buyAndApply(unique)
            return
        }
        
        if let profileData, let nameData {
            let nameColor = nameData.selected ?? nameData.peer.nameColor ?? .preset(.blue)
            let backgroundEmojiId = nameData.backgroundEmojiId
            let profileColor = profileData.selected_profile
            let profileBackgroundEmojiId = profileData.backgroundEmojiId_profile
            
            var signals:[Signal<Never, SelectColorSaveError>] = []
            signals.append(SelectColorStatusUpdate.request(context: context, peer: profileData.peer, status: profileData.emojiStatus, gift: profileData.emojiStatusGift))
            signals.append(context.engine.accountData.updateNameColorAndEmoji(nameColor: nameColor.getUpdate(backgroundEmojiId), profileColor: profileColor?.nameColor, profileBackgroundEmojiId: profileBackgroundEmojiId) |> ignoreValues |> mapError { _ in SelectColorSaveError.generic })
            self.saveAction.perform(signal: combineLatest(signals) |> ignoreValues, window: window, canPresent: { [weak self, weak window] in
                guard let self, let window else { return false }
                return self.isLoaded() && self.view.window === window
            }, failed: { [weak window] in
                if let window { showModalText(for: window, text: strings().unknownError) }
            }, completed: { [weak self] in
                self?.executeReturn()
            })
        }
        
    }
    
    
    public override func returnKeyAction() -> KeyHandlerResult {
        collectAndInvoke()
        return .invoked
    }
    
    private var centerView: CenterView {
        return self.centerBarView as! CenterView
    }
    
}
