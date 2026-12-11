import Cocoa
import AppAnalytics
import FilePanelHooks
import Postbox
import FilePanels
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
    let showSavedPathSuccess: (String) -> Void = { path in
        appDelegate?.showSavedPathSuccess(path)
    }
    FilePanelsHooks.install(FilePanelsHooks(showSavedPathSuccess: showSavedPathSuccess, copyItem: { sourcePath, destinationPath in
        try MediaBoxContent.copyItem(atPath: sourcePath, toPath: destinationPath)
    }, beginPresentation: filePanelPresentation(nil)))
    FeatureFilePanelsHooks.showSavedPathSuccess = showSavedPathSuccess
    FeatureFilePanelsHooks.presentFilePanel = { exts, allowMultiple, canChooseDirectories, window, appearance, context, cancelled, completion in
        let appearance = appearance ?? theme.appearance
        let presentation = filePanelPresentation(context)
        if let cancelled {
            filePanel(with: exts, allowMultiple: allowMultiple, canChooseDirectories: canChooseDirectories, for: window, appearance: appearance, presentation: presentation, cancelled: cancelled, completion: completion)
        } else {
            filePanel(with: exts, allowMultiple: allowMultiple, canChooseDirectories: canChooseDirectories, for: window, appearance: appearance, presentation: presentation, completion: completion)
        }
    }
    FeatureFilePanelsHooks.presentSelectFolder = { window, context, completion in
        selectFolder(for: window, presentation: filePanelPresentation(context), completion: completion)
    }
    FeatureFilePanelsHooks.presentSavePanel = { file, ext, window, defaultName, context, completion in
        savePanel(file: file, ext: ext, for: window, defaultName: defaultName, presentation: filePanelPresentation(context), completion: completion)
    }
    FeatureFilePanelsHooks.presentSavePanelNamed = { file, named, window, context, completion in
        savePanel(file: file, named: named, for: window, presentation: filePanelPresentation(context), completion: completion)
    }
    FeatureFilePanelsHooks.presentPicturePicker = { window, context, completion in
        pickImage(for: window, presentation: filePanelPresentation(context), completion: completion)
    }
}
