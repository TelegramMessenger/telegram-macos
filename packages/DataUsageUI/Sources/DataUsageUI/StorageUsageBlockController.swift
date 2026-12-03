import Foundation
import Cocoa
import TGUIKit
import TelegramCore
import SwiftSignalKit
import Postbox
import Localization
import ColorPalette
import TelegramTheme
import TelegramContext
import TelegramUtils
import InputDataUI



private enum AnimationDirection {
   case leftToRight
   case rightToLeft
}
private let sectionOffset: CGFloat = 30

final class StorageUsageMediaContainerView : View {
   
   
   fileprivate let view: StorageUsageBlockControllerView
   weak var accessibilityHost: AnyObject?

   override func isAccessibilityElement() -> Bool {
       return TGUIKitAccessibility.isEnabled && accessibilityHost != nil
   }

   override func accessibilityRole() -> NSAccessibility.Role? {
       return accessibilityHost != nil ? .group : super.accessibilityRole()
   }

   override func accessibilityParent() -> Any? {
       return accessibilityHost ?? super.accessibilityParent()
   }

   required init(frame frameRect: NSRect) {
       view = StorageUsageBlockControllerView(frame: NSMakeRect(0, sectionOffset, min(600, frameRect.width - sectionOffset * 2), frameRect.height - sectionOffset))
       super.init(frame: frameRect)
       addSubview(view)
       backgroundColor = .clear
       layer?.isOpaque = false
       layout()
   }
   override func updateLocalizationAndTheme(theme: PresentationTheme) {
       super.updateLocalizationAndTheme(theme: theme)
       backgroundColor = .clear
       layer?.isOpaque = false
   }
   
   override func scrollWheel(with event: NSEvent) {
       view.scrollWheel(with: event)
   }
   
   required convenience init?(coder: NSCoder) {
       fatalError("init(coder:) has not been implemented")
   }
   
   override func layout() {
       super.layout()
       
       let blockWidth = min(600, frame.width - sectionOffset * 2)
       view.frame = NSMakeRect(floorToScreenPixels(backingScaleFactor, (frame.width - blockWidth) / 2), sectionOffset, blockWidth, frame.height - sectionOffset)
              
   }
   
   var mainView:NSView? {
       return self.view.mainView
   }
   
   var mainTable: PageScrollable? {
       return self.view.mainView.flatMap { LoomScreenController.page($0) }
   }
   
   func updateInteraction(_ chatInteraction:StorageUsageChatInteraction) {
       self.view.updateInteraction(chatInteraction)
   }
   
   
   fileprivate func updateMainView(with view:NSView, animated:AnimationDirection?) {
       self.view.updateMainView(with: view, animated: animated)
   }
   
   func changeState(selectState:Bool, animated:Bool) {
       self.view.changeState(selectState: selectState, animated: animated)
   }
   
   fileprivate func set(tabs: NSView) {
       self.view.set(tabs: tabs)
   }
}

private final class StorageUsageTopRoundedView: View {
    private let maskLayer = CAShapeLayer()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.mask = maskLayer
        maskLayer.disableActions()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateMask() {
        let radius: CGFloat = 20
        let maxx = bounds.width, midx = bounds.width / 2
        let maxy = bounds.height, midy = bounds.height / 2
        let path = CGMutablePath()
        path.move(to: NSMakePoint(0, midy))
        path.addArc(tangent1End: NSMakePoint(0, 0), tangent2End: NSMakePoint(midx, 0), radius: radius)
        path.addArc(tangent1End: NSMakePoint(maxx, 0), tangent2End: NSMakePoint(maxx, midy), radius: radius)
        path.addArc(tangent1End: NSMakePoint(maxx, maxy), tangent2End: NSMakePoint(midx, maxy), radius: 0)
        path.addArc(tangent1End: NSMakePoint(0, maxy), tangent2End: NSMakePoint(0, midy), radius: 0)
        maskLayer.removeAllAnimations()
        maskLayer.path = path
    }
}

class StorageUsageBlockControllerView : View {
   
   static let tabsHeight: CGFloat = 56
   private let contentContainerView = StorageUsageTopRoundedView(frame: .zero)
   private var tabsView: NSView?
   
   private(set) weak var mainView:NSView?
   
   override func scrollWheel(with event: NSEvent) {
       mainTable?.pageScrollWheel(with: event)
   }
   
   var mainTable: PageScrollable? {
       return self.mainView.flatMap { LoomScreenController.page($0) }
   }
   
   fileprivate var isSelectionState:Bool = false
   private var chatInteraction:StorageUsageChatInteraction?
   required init(frame frameRect:NSRect) {
       super.init(frame: frameRect)
       addSubview(contentContainerView)
       updateLocalizationAndTheme(theme: theme)
       layout()
   }
   
   override func updateLocalizationAndTheme(theme: PresentationTheme) {
       backgroundColor = .clear
       layer?.isOpaque = false
       contentContainerView.backgroundColor = .clear
       contentContainerView.layer?.isOpaque = false
   }
   
   fileprivate func set(tabs: NSView) {
       tabsView?.removeFromSuperview()
       tabsView = tabs
       addSubview(tabs)
       needsLayout = true
   }
   
   func updateInteraction(_ chatInteraction:StorageUsageChatInteraction) {
       self.chatInteraction = chatInteraction
   }
   
   fileprivate func updateMainView(with view:NSView, animated:AnimationDirection?) {
       view.frame = contentContainerView.bounds
       contentContainerView.addSubview(view)
       
       let timingFunction: CAMediaTimingFunctionName = .spring
       let duration: TimeInterval = 0.35
       
       if let animated = animated {
           if let mainView = mainView {
               switch animated {
               case .leftToRight:
                   mainView._change(pos: NSMakePoint(-mainView.frame.width, mainView.frame.minY), animated: true, duration: duration, timingFunction: timingFunction, completion: { [weak mainView] completed in
                       if completed {
                           mainView?.removeFromSuperview()
                       }
                   })
                   view.layer?.animatePosition(from: NSMakePoint(view.frame.width, mainView.frame.minY), to: NSMakePoint(0, mainView.frame.minY), duration: duration, timingFunction: timingFunction)
               case .rightToLeft:
                   mainView._change(pos: NSMakePoint(mainView.frame.width, mainView.frame.minY), animated: true, duration: duration, timingFunction: timingFunction, completion: { [weak mainView] completed in
                       if completed {
                           mainView?.removeFromSuperview()
                       }
                   })
                   view.layer?.animatePosition(from: NSMakePoint(-view.frame.width, mainView.frame.minY), to: NSMakePoint(0, mainView.frame.minY), duration: duration, timingFunction: timingFunction)
               }
           }
           self.mainView = view
       } else {
           mainView?.removeFromSuperview()
           self.mainView = view
       }
       needsLayout = true
   }
   
   func changeState(selectState:Bool, animated:Bool) {
       assert(mainView != nil)
       
       self.isSelectionState = selectState
       
   }
   
   
   override func layout() {
       
       super.layout()
       let inset:CGFloat = isSelectionState ? 40 : 0
       tabsView?.frame = NSMakeRect(0, 0, frame.width, StorageUsageBlockControllerView.tabsHeight)
       contentContainerView.frame = NSMakeRect(0, StorageUsageBlockControllerView.tabsHeight, frame.width, max(0, frame.height - inset - StorageUsageBlockControllerView.tabsHeight))
       contentContainerView.updateMask()
       mainView?.frame = contentContainerView.bounds
       

   }
   
   required convenience init?(coder: NSCoder) {
       fatalError("init(coder:) has not been implemented")
   }
   
}


enum StorageUsageCollection : Int32 {
    case peers
    case media
    case files
    case music
    case voice
    
    var title: String {
        switch self {
        case .peers:
            return L.storageUsage.segmentChats
        case .media:
            return L.storageUsage.segmentMedia
        case .files:
            return L.storageUsage.segmentFiles
        case .music:
            return L.storageUsage.segmentMusic
        case .voice:
            return L.storageUsage.segmentVoice
        }
    }
}



class StorageUsageBlockController<Context: AccountContextProtocol>: TelegramGenericViewController<StorageUsageMediaContainerView, Context>, StorageUsageBlockControlling {
    var mediaView: View { genericView }
    var mainTable: PageScrollable? { genericView.mainTable }
   
    
    private let members: ViewController
    private let media: LoomScreenController?
    private let files: LoomScreenController?
    private let music: LoomScreenController?
    private let voice: LoomScreenController?

    private var currentController: ViewController?
    private var tabs: StorageUsageTabsView?
    private var segments: [StorageUsageCollection] = []

    private var mode: StorageUsageCollection?
   
    private let toggleDisposable = MetaDisposable()
    private let disposable = MetaDisposable()

    
    var currentMainPage:((PageScrollable?, Bool, Bool)->Void)? = nil {
        didSet {
            if isLoaded() {
                currentMainPage?(genericView.mainTable, false, false)
            }
        }
    }
    
    private let stateSignal:Signal<StorageUsageUIState, NoError>
    private let updateState:((StorageUsageUIState)->StorageUsageUIState)->StorageUsageUIState
   
    init(context: Context, state: Signal<StorageUsageUIState, NoError>, updateState: @escaping StorageUsageUpdateState, refreshStorageStats: @escaping () -> Void) {
        self.updateState = updateState
        self.stateSignal = state
        
        let members = LoomScreens.controller(
            "storage.chats",
            context: context,
            native: [
                "state": state,
                "updateState": updateState,
                "refreshStorageStats": refreshStorageStats,
            ]
        ) as? LoomScreenController
        members?.isEmbeddedPage = true
        self.members = members ?? ViewController()
        self.files = StorageUsage_Block_MediaList(context: context, tag: .files, state: state, updateState: updateState, refreshStorageStats: refreshStorageStats)
        self.files?.isEmbeddedPage = true
        self.media = StorageUsage_Block_MediaList(context: context, tag: .media, state: state, updateState: updateState, refreshStorageStats: refreshStorageStats)
        self.media?.isEmbeddedPage = true
        self.music = StorageUsage_Block_MediaList(context: context, tag: .music, state: state, updateState: updateState, refreshStorageStats: refreshStorageStats)
        self.music?.isEmbeddedPage = true
        self.voice = StorageUsage_Block_MediaList(context: context, tag: .voice, state: state, updateState: updateState, refreshStorageStats: refreshStorageStats)
        self.voice?.isEmbeddedPage = true
        super.init(context)
        
        self.navigationController = context.bindings.rootNavigation()
   }

   var unableToHide: Bool {
       return !onTheTop
   }
   
   override func viewDidAppear(_ animated: Bool) {
       super.viewDidAppear(animated)
       
       if let mode = self.mode {
           self.controller(for: mode)?.viewDidAppear(animated)
       }
   }
    
   
   override func viewDidDisappear(_ animated: Bool) {
       super.viewDidDisappear(animated)
       
       if let mode = mode {
           let controller = self.controller(for: mode)
           controller?.viewDidDisappear(animated)
       }
       
   }
   
   override func viewWillAppear(_ animated: Bool) {
       super.viewWillAppear(animated)
       
       if let mode = mode {
           let controller = self.controller(for: mode)
           controller?.viewWillAppear(animated)
       }
   }
   
   override func viewWillDisappear(_ animated: Bool) {
       super.viewWillDisappear(animated)
       window?.removeAllHandlers(for: self)
       
       if let mode = mode {
           let controller = self.controller(for: mode)
           controller?.viewWillDisappear(animated)
       }
   }
   
   
   override func viewDidLoad() {
       super.viewDidLoad()
       
       
       
       let context = self.context
       
       
       let data: Signal<StorageUsageUIState, NoError> = stateSignal |> deliverOnMainQueue |> mapToSignal { [weak self] state in
           guard let `self` = self else {
               return .complete()
           }
           var list:[StorageUsageCollection : ViewController] = [:]
           list[.peers] = self.members
           list[.files] = self.files
           list[.media] = self.media
           list[.music] = self.music
           list[.voice] = self.voice

           if let collection = state.effectiveCollection {
               guard let controller = list[collection] else { return .complete() }
               if !controller.isLoaded() {
                   controller.loadViewIfNeeded(self.genericView.view.bounds)
               }
               return controller.ready.get() |> map { ready in
                   return state
               }
           } else {
               return .complete()
           }
           
       } |> distinctUntilChanged(isEqual: { lhs, rhs in
           if lhs.messages != rhs.messages {
               return false
           } else if lhs.segments != rhs.segments {
               return false
           } else if lhs.collection != rhs.collection {
               return false
           } else {
               return true
           }
       }) |> deliverOnMainQueue
       
       let ready = data |> map { _ in return true } |> take(1)
       
       self.ready.set(ready)
       
       if let tabs = StorageUsageTabsView(context: context, select: { [weak self] newMode in
           if newMode == self?.mode, let mainTable = self?.genericView.mainTable {
               self?.currentMainPage?(mainTable, true, true)
           }
           _ = self?.updateState { current in
               var current = current
               current.collection = newMode
               return current
           }
       }) {
           self.tabs = tabs
           genericView.set(tabs: tabs)
       }
       
       var first = true

       disposable.set(data.start(next: { [weak self] state in
           guard let `self` = self else {
               return
           }
           self.segments = state.segments
           self.tabs?.update(items: state.segments, selected: state.effectiveCollection)
           
           if let collection = state.effectiveCollection {
               self.toggle(with: collection, animated: !first)
           }
           
           first = false
           
           if state.segments.isEmpty {
               if self.genericView.superview != nil {
                   self.viewWillDisappear(true)
                   self.genericView.removeFromSuperview()
                   self.viewDidDisappear(true)
               }
           }
       }))

   }
   
   
   private func applyReadyController(mode: StorageUsageCollection, animated: Bool) {
       let oldMode = self.mode
       
       let previous = self.currentController
       
       guard let controller = self.controller(for: mode) else { return }
       
       self.currentController = controller
       controller.viewWillAppear(animated)
       previous?.viewWillDisappear(animated)
       let animation: AnimationDirection?
       
       if animated, let oldMode = oldMode {
           if oldMode.rawValue > mode.rawValue {
               animation = .rightToLeft
           } else {
               animation = .leftToRight
           }
       } else {
           animation = nil
       }
       
       genericView.updateMainView(with: controller.view, animated: animation)
       controller.viewDidAppear(animated)
       previous?.viewDidDisappear(animated)
       
       self.currentMainPage?(genericView.mainTable, animated, previous != controller && oldMode.map { segments.contains($0) } ?? false)
       
   }
   
   private func controller(for mode: StorageUsageCollection) -> ViewController? {
       switch mode {
       case .media:
           return self.media
       case .music:
           return self.music
       case .files:
           return self.files
       case .peers:
           return self.members
       case .voice:
           return self.voice
       }
   }
   
   private func toggle(with mode:StorageUsageCollection, animated:Bool = false) {
       let isUpdated = self.mode != mode
       if isUpdated {
           guard let controller = self.controller(for: mode) else { return }

           let ready = controller.ready.get() |> take(1)
           
           toggleDisposable.set(ready.start(next: { [weak self] _ in
               self?.applyReadyController(mode: mode, animated: animated)
           }))
       } else {
           self.currentMainPage?(genericView.mainTable, animated, true)
       }
       self.mode = mode
   }
   
   deinit {
       disposable.dispose()
       toggleDisposable.dispose()
   }
   
   override func updateLocalizationAndTheme(theme: PresentationTheme) {
       super.updateLocalizationAndTheme(theme: theme)
       
   }
   
   override func escapeKeyAction() -> KeyHandlerResult {
       return super.escapeKeyAction()
   }
    
    var onTheTop: Bool {
        return true
    }
   
   
   override var defaultBarTitle: String {
       return localizedString("Telegram.StorageUsageBlockController")
   }
   
   override func backSettings() -> (String, CGImage?) {
       return super.backSettings()
   }
   
   override func didRemovedFromStack() {
       super.didRemovedFromStack()
   }
   
}




