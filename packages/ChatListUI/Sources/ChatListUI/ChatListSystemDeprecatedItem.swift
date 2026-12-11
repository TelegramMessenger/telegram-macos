import Foundation
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import Cocoa
import Localization
import LoomCore
import LoomUI
import TelegramContext
import TelegramTheme
import TelegramUtils
import BasicAlerts

public final class ChatListSystemDeprecatedItem : ChatListRow {
    struct Captions {
        let title: ChatListPassiveTextLayout
        let info: ChatListPassiveTextLayout

        var height: CGFloat {
            26 + title.size.height + info.size.height
        }
    }

    fileprivate let title: NSAttributedString
    fileprivate let text: NSAttributedString
    fileprivate var captions: Captions?
    let hideAction:()->Void

    func confirm(window: Window) {
        let hideAction = self.hideAction
        verifyAlert_button(for: window, header: L.deprecated.alertTitle, information: L.deprecated.alertText, cancel: "", option: L.deprecated.alertThird, successHandler: { result in
            if result == .thrid {
                hideAction()
            }
        })
    }
    public init(_ initialSize: NSSize, stableId: AnyHashable, hideAction: @escaping()->Void) {
        self.hideAction = hideAction
        self.title = .initialize(string: L.deprecated.title, color: theme.colors.text, font: .medium(.title))
        self.text = .initialize(string: L.deprecated.text, color: theme.colors.grayText, font: .normal(.text))
        super.init(initialSize, stableId: stableId)

        _ = self.makeSize(initialSize.width)
    }
    
    public override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        _ = super.makeSize(width, oldWidth: oldWidth)
        captions = measureCaptions(width: width)
        return true
    }

    func measureCaptions(width: CGFloat) -> Captions {
        Captions(title: ChatListPassiveTextLayout(title, width: width - 40),
                 info: ChatListPassiveTextLayout(text, width: width - 40))
    }

    func loomCaptions(width: CGFloat, registry: LoomHostText) -> (value: Value, height: CGFloat) {
        let captions = width == oldWidth ? self.captions ?? measureCaptions(width: width) : measureCaptions(width: width)

        func value(_ caption: ChatListPassiveTextLayout, id: String) -> Value {
            var span: [String: Value] = ["text": .string(caption.text)]
            if let host = caption.host {
                span["host"] = .string(id)
                span["gen"] = .int(Int(registry.register(id, host.withFixedColors())))
            } else {
                registry.unregister(id)
            }
            return .record(["spans": .list([.record(span)]), "width": .double(caption.size.width), "height": .double(caption.size.height)])
        }

        let record: Value = .record([
            "title": value(captions.title, id: Self.titleKey),
            "info": value(captions.info, id: Self.infoKey),
            "height": .double(captions.height),
        ])
        return (record, captions.height)
    }

    static let titleKey = "chatListDeprecatedTitle"
    static let infoKey = "chatListDeprecatedInfo"
    
    public override var height: CGFloat {
        return captions?.height ?? 26
    }
    
    public override var accessibilityLabel: String? {
        return TGUIKitAccessibility.spokenText(title)
    }
    
    public override var accessibilityValue: String? {
        return TGUIKitAccessibility.spokenText(text)
    }
}
