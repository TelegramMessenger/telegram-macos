import AppAnalytics
import Cocoa
import InputDataUI
import LoomUI
import TelegramCore
import TelegramTheme

public func PreviewSenderController(
    urls: [URL],
    chatInteraction: AnyObject,
    asMedia: Bool = true,
    attributedString: NSAttributedString? = nil,
    presentation: TelegramPresentationTheme? = nil,
    analyticsContext: AnalyticsContext? = nil,
    openEditorOnAppear: Bool = false,
    storyAttachment: Bool = false,
    chatComposer: Bool = false
) -> LoomModalController? {
    guard let chatSession = PreviewSenderChatHooks.shared.makeChatSession(chatInteraction) else {
        return nil
    }
    let context = chatSession.context
    guard let environment = presentation.flatMap({ InputDataUIHooks.shared.loomEnvironment($0) }) ?? (context as? LoomUIContextProviding)?.loomUI else {
        return nil
    }
    let config = PreviewSenderLoomLibrary.make(
        urls: urls,
        chatSession: chatSession,
        asMedia: asMedia,
        attributedString: attributedString,
        presentation: presentation,
        analyticsContext: analyticsContext,
        openEditorOnAppear: openEditorOnAppear,
        storyAttachment: storyAttachment,
        chatComposer: chatComposer
    )
    return LoomScreens.make(
        .bundled(id: "media.preview_sender", bundle: .module),
        environment: environment,
        account: context,
        state: config.state,
        libraries: config.libraries,
        media: config.media,
        mediaMeasure: config.mediaMeasure,
        images: config.images,
        modal: config.modal,
        onClose: config.onClose
    ) as? LoomModalController
}

public func PreviewSenderController(
    appFile: TelegramMediaFile,
    chatInteraction: AnyObject,
    presentation: TelegramPresentationTheme? = nil,
    analyticsContext: AnalyticsContext? = nil
) -> LoomModalController? {
    guard let chatSession = PreviewSenderChatHooks.shared.makeChatSession(chatInteraction) else {
        return nil
    }
    let context = chatSession.context
    guard let environment = presentation.flatMap({ InputDataUIHooks.shared.loomEnvironment($0) }) ?? (context as? LoomUIContextProviding)?.loomUI else {
        return nil
    }
    let config = PreviewSenderLoomLibrary.make(
        appFile: appFile,
        chatSession: chatSession,
        presentation: presentation,
        analyticsContext: analyticsContext
    )
    return LoomScreens.make(
        .bundled(id: "media.preview_sender", bundle: .module),
        environment: environment,
        account: context,
        state: config.state,
        libraries: config.libraries,
        media: config.media,
        mediaMeasure: config.mediaMeasure,
        images: config.images,
        modal: config.modal,
        onClose: config.onClose
    ) as? LoomModalController
}
