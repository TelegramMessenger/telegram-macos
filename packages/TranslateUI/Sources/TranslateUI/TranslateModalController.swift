import AppAnalytics
import ChatUI
import Cocoa
import InAppSettings
import InputDataUI
import InputView
import LoomCore
import Postbox
import RichTextEditorCore
import TGUIKit
import TelegramContext
import TelegramCore
import Translate

public func TranslateModalController(context: any AccountContextProtocol, from: String?, toLang: String, text: String, entities: [MessageTextEntity] = [], draft: ChatTextInputState? = nil, canBreak: Bool = true, configState: AppConfigTranslateState = .enabled, messageId: MessageId? = nil, isRichMessage: Bool = false, richMessagePage: InstantPage? = nil, onUse: ((NSAttributedString) -> Void)? = nil, onSend: ((NSAttributedString) -> Void)? = nil, richBlocks: [Block]? = nil, onUseRich: (([Block]) -> Void)? = nil, dismissOnly: Bool = false, onToneChanged: ((TranslationTone) -> Void)? = nil, translateEntireChat: (() -> Void)? = nil, alwaysUsePeerId: PeerId? = nil, analyticsContext: AnalyticsContext? = nil, useTextSystemForOriginalCollapse: Bool = false) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let screen = TranslateLoomLibrary.make(
        context: context,
        from: from,
        toLang: toLang,
        text: text,
        entities: entities,
        draft: draft,
        canBreak: canBreak,
        configState: configState,
        messageId: messageId,
        isRichMessage: isRichMessage,
        richMessagePage: richMessagePage,
        onUse: onUse,
        onSend: onSend,
        richBlocks: richBlocks,
        onUseRich: onUseRich,
        dismissOnly: dismissOnly,
        onToneChanged: onToneChanged,
        translateEntireChat: translateEntireChat,
        alwaysUsePeerId: alwaysUsePeerId,
        analyticsContext: analyticsContext,
        useTextSystemForOriginalCollapse: useTextSystemForOriginalCollapse
    )
    return LoomScreens.make(
        .bundled(id: "translate.modal", bundle: .module),
        environment: environment,
        account: context,
        title: screen.title,
        state: screen.state,
        libraries: screen.libraries,
        media: screen.media,
        mediaMeasure: screen.mediaMeasure,
        hostTextRegistry: screen.hostTextRegistry,
        modal: screen.modal,
        meta: screen.meta
    ) as? ModalViewController
}
