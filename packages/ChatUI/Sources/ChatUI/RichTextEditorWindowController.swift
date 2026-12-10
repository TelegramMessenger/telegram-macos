import AppAnalytics
import Cocoa
import InputDataUI
import LoomCore
import Postbox
import RichTextEditorCore
import struct RichTextEditorCore.Document
import RichTextEditorViews
import TelegramContext
import TelegramCore
import TelegramTheme
import TGUIKit

@available(macOS 12, *)
public func RichTextEditorController(context: any AccountContextProtocol, initialDocument: Document? = nil, initialDraft: (blocks: [RichTextOutgoingBlock], media: [String: Media])? = nil, isEditing: Bool = false, isSecretChat: Bool = false, requestScheduleDate: ((@escaping (Date, Int32?) -> Void) -> Void)? = nil, sendMenuItems: ((@escaping (Bool, ChatInteraction.Schedule?) -> Void) -> [ContextMenuItem]?)? = nil, onDeleteMessage: (() -> Void)? = nil, onCancel: ((ComposedRichMessage) -> Void)? = nil, autosaveDraft: ((InstantPage?) -> Void)? = nil, flushDraft: ActionBox? = nil, confirmSend: ((@escaping () -> Void, @escaping () -> Void) -> Void)? = nil, analyticsContext: AnalyticsContext? = nil, send: @escaping (_ text: String, _ attributes: [MessageAttribute]) -> Void) -> ModalViewController? {
    guard let base = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let screen = RichTextEditorLoomLibrary.make(context: context, initialDocument: initialDocument, initialDraft: initialDraft, isEditing: isEditing, isSecretChat: isSecretChat, requestScheduleDate: requestScheduleDate, sendMenuItems: sendMenuItems, onDeleteMessage: onDeleteMessage, onCancel: onCancel, autosaveDraft: autosaveDraft, flushDraft: flushDraft, confirmSend: confirmSend, analyticsContext: analyticsContext, send: send)
    return LoomScreens.make(.bundled(id: "chat.rich_editor", bundle: .module), environment: RichTextEditorLoomLibrary.editorEnvironment(base), account: context, state: screen.state, libraries: screen.libraries, media: screen.media, modal: screen.modal, onClose: screen.onClose) as? ModalViewController
}

@available(macOS 12, *)
func RichTextButtonEditorModalController(context: any AccountContextProtocol, button: ButtonRef, isBlockPill: Bool, showsDelete: Bool = true, completion: @escaping (ButtonRef?) -> Void) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let editor = RichTextEditorLoomLibrary.makeButtonEditor(context: context, button: button, isBlockPill: isBlockPill, showsDelete: showsDelete)
    return LoomScreens.make(.bundled(id: "chat.rich_editor.inline_button", bundle: .module), environment: environment, account: context, state: editor.state, libraries: editor.libraries, media: editor.media, mediaMeasure: editor.mediaMeasure, onResult: { result in
        completion(editor.apply(result))
    }, onClose: editor.onClose) as? ModalViewController
}
