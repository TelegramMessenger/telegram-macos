import Foundation
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import Cocoa
import Localization
import LoomUI
import TelegramContext
import TelegramTheme
import TelegramUtils
import FeatureNavigation
import InputDataUI

public final class ChatListGraceRowItem : ChatListRow {
    private let title: NSAttributedString
    private let info: NSAttributedString
    private(set) var textLayout: TextLayout?

    struct TextLayout {
        let title: ChatListPassiveTextLayout
        let info: ChatListPassiveTextLayout

        var height: CGFloat { 24 + title.size.height + info.size.height }
    }
    public let context: any AccountContextProtocol
    public let canClose: Bool
    public init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, canClose: Bool) {
        self.context = context
        self.canClose = canClose
        self.title = .initialize(string: L.chatList.gracePeriodTitle, color: theme.colors.text, font: .medium(.text))
        self.info = .initialize(string: L.chatList.gracePeriodInfo, color: theme.colors.grayText, font: .normal(.text))
        super.init(initialSize, stableId: stableId)
        _ = self.makeSize(initialSize.width)
    }

    public override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        _ = super.makeSize(width, oldWidth: oldWidth)

        textLayout = measureText(width: width)
        return true
    }

    func measureText(width: CGFloat) -> TextLayout {
        let availableWidth = width - 20 - 15
        let titleLayout = ChatListPassiveTextLayout(title, width: availableWidth, lineLimit: 1)
        let infoLayout = ChatListPassiveTextLayout(info, width: availableWidth, lineLimit: 2)
        return TextLayout(title: titleLayout, info: infoLayout)
    }

    public func invoke() {
        AppActions.perform(.featureShowPremiumBoarding, context, (context.window, .gracePeriod, false, nil, nil))
        let _ = self.context.engine.notices.dismissServerProvidedSuggestion(suggestion: ServerProvidedSuggestion.gracePremium.id).startStandalone()
    }

    public func dismiss() {
    }

    public override var accessibilityLabel: String? {
        return TGUIKitAccessibility.spokenText(title)
    }
    
    public override var accessibilityValue: String? {
        return TGUIKitAccessibility.spokenText(info)
    }
    
    public override var height: CGFloat {
        return textLayout?.height ?? 24
    }
}

