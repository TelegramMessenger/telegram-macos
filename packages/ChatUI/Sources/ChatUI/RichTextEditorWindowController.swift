import Foundation
import InputDataUI
import LoomCore
import RichTextEditorCore
import TelegramContext

@available(macOS 12, *)
func RichTextEditorController(context: any AccountContextProtocol, session: EditorSession) -> LoomScreenModal? {
    guard let base = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let state: [String: Value] = ["isEditing": .bool(session.isEditing), "isSecretChat": .bool(session.isSecretChat),
                                  "hasSendMenu": .bool(!session.isEditing), "status": session.currentStatusValue()]
    let modal = LoomScreens.make(.bundled(id: "chat.rich_editor", bundle: .module), environment: base, account: context, state: state, media: { element, _ in
        let name = element.style.image
        guard name == RichTextEditorCanvasControl.source || RichTextEditorCanvasControl.clipTop(name) != nil else { return nil }
        return RichTextEditorCanvasControl(editor: session.editor)
    }, onClose: session.handleDisappear) as? LoomScreenModal
    if let modal { session.attach(modal) }
    return modal
}

@available(macOS 12, *)
func RichTextButtonEditorModalController(context: any AccountContextProtocol, button: ButtonRef, isBlockPill: Bool, showsDelete: Bool = true, completion: @escaping (ButtonRef?) -> Void) -> LoomScreenModal? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let state = ChatRichTextButtonDraft.fields(button, block: isBlockPill, delete: showsDelete)
    return LoomScreens.make(.bundled(id: "chat.rich_editor.inline_button", bundle: .module), environment: environment, account: context, state: state,
        media: { element, _ in RichTextButtonPreview.control(element, button: button) },
        mediaMeasure: { element, width in RichTextButtonPreview.parse(element.style.image) == nil ? nil : CGSize(width: width, height: 32) },
        onResult: { completion(ChatRichTextButtonDraft.applying($0, to: button)) }) as? LoomScreenModal
}
