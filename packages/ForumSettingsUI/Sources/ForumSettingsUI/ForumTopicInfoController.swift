import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import TelegramContext
import InputDataUI

public enum ForumTopicInfoPurpose : Equatable {
    case create
    case edit(MessageHistoryThreadData, Int64)
}

public func ForumTopicInfoController<Context: AccountContextProtocol>(context: Context, purpose: ForumTopicInfoPurpose, peerId: PeerId) -> ViewController {
    let editor = ForumTopicLoomEditor(context: context, purpose: purpose, peerId: peerId)
    guard let environment = (context as? LoomUIContextProviding)?.loomUI,
          let screen = LoomScreens.make(.bundled(id: "forum.topic", bundle: .module), environment: environment, account: context,
                                        title: environment.context.localize(editor.titleKey), state: editor.state, libraries: editor.libraries) as? LoomScreenController else {
        return ViewController()
    }
    screen.media = editor.media
    screen.doneTitleKey = editor.doneKey
    return screen
}
