import AppKit
import InputDataUI
import TelegramContext
import LoomAppKit
import LoomUI

func showStoryCreator(context: any AccountContextProtocol, window: Window, source: NSView? = nil) {
    let existing = LoomModals.controllers(in: window).contains {
        ($0 as? LoomScreenModal)?.screen.screenId == "stories.creation"
    }
    guard !existing else { return }
    _ = LoomModalMorphContext.withSource(source.map { source in { [weak source] in source } } ?? LoomModalMorphContext.current) {
        LoomScreens.present("stories.creation", context: context, style: .fade, window: window)
    }
}
