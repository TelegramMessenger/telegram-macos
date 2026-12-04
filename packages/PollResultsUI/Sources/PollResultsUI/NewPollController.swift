import Cocoa
import TGUIKit
import InputDataUI

public func NewPollController(chatInteraction: any NewPollChatInteraction, isQuiz: Bool? = nil, source: NewPollSource = .new) -> ModalViewController? {
    let context = chatInteraction.pollContext
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let poll = NewPollLoomLibrary.make(chatInteraction: chatInteraction, isQuiz: isQuiz, source: source)
    return LoomScreens.make(
        .bundled(id: "poll.new", bundle: .module),
        environment: environment,
        account: context,
        state: poll.state,
        libraries: poll.libraries,
        images: poll.images,
        meta: poll.meta
    ) as? ModalViewController
}
