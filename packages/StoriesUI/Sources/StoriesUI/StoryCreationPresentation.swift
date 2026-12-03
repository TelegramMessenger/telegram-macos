import AppKit
import InputDataUI
import TelegramContext
import TGUIKit

public func showStoryCreator(context: any AccountContextProtocol, window: Window, source: NSView? = nil) {
    let existing = activeModalControllers(for: window).contains {
        ($0 as? LoomModalController)?.screen.screenId == "stories.creation"
    }
    guard !existing else { return }
    guard let controller = StoryCreationController(context: context, availableSize: window.contentView?.frame.size) else { return }
    showModal(with: controller, for: window, animationType: .alpha, morphSource: source.map { view in
        return { [weak view] in view }
    })
}
