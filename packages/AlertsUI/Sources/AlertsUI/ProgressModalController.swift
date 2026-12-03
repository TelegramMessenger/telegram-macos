import TGUIKit

public func installProgressModalLoom() {
    ProgressModalExternal.presentProgress = { window, disposable in
        ProgressModalLoomLibrary.presentProgress(for: window, disposable: disposable)
    }
    ProgressModalExternal.presentSuccess = { window, icon, background in
        ProgressModalLoomLibrary.presentSuccess(for: window, icon: icon, background: background)
    }
    ProgressModalExternal.presentText = { window, text, title, button, presentation, forceDark, callback in
        ProgressModalLoomLibrary.presentText(for: window, text: text, title: title, button: button, presentation: presentation, forceDark: forceDark, callback: callback)
    }
}
