import AppAnalytics
import FeatureNavigation
import FeatureScreensUI; import LoomAppKit; import LoomUI
import TelegramTheme

func filePanelPresentation(_ context: AnalyticsContext?) -> FilePanelPresentationProvider {
    return { kind in
        let context = context ?? Analytics.shared.unresolvedContext()
        let presentation = context.beginPresentation()
        let screen: AnalyticsScreen
        switch kind {
        case .filePicker:
            screen = .systemFilePicker
        case .folderPicker:
            screen = .systemFolderPicker
        case .fileSave:
            screen = .systemFileSave
        case .photoPicker:
            screen = .systemPhotoPicker
        }
        return FilePanelPresentation(show: { owner in
            Analytics.shared.screens.showStandalone(screen, owner: owner, context: context)
        }, hide: { owner in
            Analytics.shared.screens.hideStandalone(owner: owner)
        }, end: {
            presentation.end()
        })
    }
}

func installFilePanelsHooks() {
    FeatureFilePanelsHooks.showSavedPathSuccess = { appDelegate?.showSavedPathSuccess($0) }
    FilePanelsHooks.beginPresentation = filePanelPresentation(nil)
    FeatureFilePanelsHooks.presentFilePanel = { exts, allowMultiple, canChooseDirectories, window, appearance, context, cancelled, completion in
        filePanel(with: exts, allowMultiple: allowMultiple, canChooseDirectories: canChooseDirectories, for: window, appearance: appearance, presentation: filePanelPresentation(context), cancelled: cancelled, completion: completion)
    }
    FeatureFilePanelsHooks.presentSelectFolder = { window, context, completion in
        selectFolder(for: window, presentation: filePanelPresentation(context), completion: completion)
    }
    FeatureFilePanelsHooks.presentSavePanel = { file, ext, window, defaultName, context, completion in
        savePanel(file: file, ext: ext, for: window as! Window, defaultName: defaultName, presentation: filePanelPresentation(context), completion: completion)
    }
    FeatureFilePanelsHooks.presentPicturePicker = { window, context, completion in
        pickImage(for: window as! Window, presentation: filePanelPresentation(context)) { completion($0.map { LoomImage($0) }) }
    }
}
