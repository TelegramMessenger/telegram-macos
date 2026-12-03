import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import Localization
import ColorPalette
import TelegramTheme
import TelegramContext
import TelegramUtils
import InputDataUI
import AvatarUI
import AlertsUI
import TelegramMediaUtils
import SecureIdUtils
import TelegramLinks
import PhoneNumberUtils
import KeyboardKey
import TGPassportMRZ
import OCR
import FilePanels
import ObjcUtils

private(set) var passport: PassportWindowController? = nil


public final class PassportWindowController {
    let window: Window
    let controller: ViewController
    let navigationController: NavigationViewController
    public init?(context: (any AccountContextProtocol), peer: Peer, request: inAppSecureIdRequest, form: EncryptedSecureIdForm) {
        guard let passportController = PassportController(context, peer, request: request, form) else {
            return nil
        }

        let screen = NSScreen.main!
        let size = NSMakeSize(390, 600)
        let center = NSMakeRect(floorToScreenPixels(System.backingScale, (screen.frame.width - size.width)/2), floorToScreenPixels(System.backingScale, (screen.frame.height - size.height)/2), size.width, size.height)

        window = Window(contentRect: center, styleMask: [.closable, .resizable, .miniaturizable, .fullSizeContentView, .titled, .unifiedTitleAndToolbar, .texturedBackground], backing: .buffered, defer: true)

        controller = passportController
        navigationController = NavigationViewController(controller, window)
        
        
        window.isMovableByWindowBackground = true
        window.name = "Telegram.PassportWindow"
        //window.initSaver()
        navigationController._frameRect = NSMakeRect(0, 0, size.width, size.height - 50)
        window.titlebarAppearsTransparent = true
        window.minSize = size
        window.maxSize = size
        window.contentView = navigationController.view
        
        window.closeInterceptor = { [weak self] in
            guard let `self` = self else {return true}
            self.window.orderOut(nil)
            passport = nil
            return true
        }
        (navigationController.view as? View)?.customHandler.layout = { [weak self] _ in
            self?.windowDidNeedSaveState(Notification(name: Notification.Name(rawValue: "")))
        }
        
        windowDidNeedSaveState(Notification(name: Notification.Name(rawValue: "")))

        if let titleView = window.titleView {
            NotificationCenter.default.addObserver(self, selector: #selector(windowDidNeedSaveState(_:)), name: NSView.frameDidChangeNotification, object: titleView)
        }
        
        navigationController.viewDidAppear(false)
        
        navigationController.doSomethingOnEmptyBack = { [weak self] in
            guard let `self` = self else {return}
            self.window.orderOut(nil)
            passport = nil
        }
        
        controller.viewDidAppear(false)
    }
    
    var barHeight: CGFloat {
        return 50
    }
    
    
    @objc func windowDidNeedSaveState(_ notification: Notification) {
        if let titleView = window.titleView {
            let frame = NSMakeRect(0, window.frame.height - barHeight, titleView.frame.width, barHeight)
            if !NSEqualRects(frame, titleView.frame) {
                titleView.frame = frame
            }
            if let controls = ObjcUtils.findElements(byClass: "NSTitlebarView", in: titleView).first?.subviews {
                let xs:[CGFloat] = [18, 58, 38]
                for i in 0 ..< min(controls.count, xs.count) {
                    let view = controls[i]
                    view.isHidden = true
                    view.setFrameOrigin(xs[i], floorToScreenPixels(System.backingScale, (barHeight - view.frame.height)/2))
                }
            }
        }
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
        window.orderOut(nil)
        if let titleView = window.titleView {
            NotificationCenter.default.removeObserver(titleView)
        }
    }
    
    public func show() {
        passport = self
        window.makeKeyAndOrderFront(nil)
    }
}
