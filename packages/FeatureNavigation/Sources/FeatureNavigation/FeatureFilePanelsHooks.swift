import AppAnalytics
import Foundation
import FoundationUtils
import InputDataUI
import LoomCore
import LoomUI
import PlatformServices
import TelegramMediaResources
import TelegramTheme

public enum FeatureFilePanelsHooks {
    public static var mediaExts: [String] { photoExts + ["mp4", "mov", "avi", "gif", "m4v"] }
    public static var photoExts: [String] { ["png", "jpg", "jpeg", "tiff", "tif", "heic", "bmp", "webp"] + ["jfif"].filter { MIMEType($0, isExt: true) == "image/jpeg" } }
    public static let videoExts: [String] = ["mp4", "mov", "avi", "m4v"]

    public static var presentFilePanel: ([String]?, Bool, Bool, PlatformWindow, PlatformAppearance?, AnalyticsContext?, (() -> Void)?, @escaping ([String]?) -> Void) -> Void = openFiles
    public static var showSavedPathSuccess: (String, PlatformWindow?) -> Void = { _, _ in }
    private static var isPickingPicture = false

    public static func filePanel(
        with exts: [String]? = nil,
        allowMultiple: Bool = true,
        canChooseDirectories: Bool = false,
        for window: PlatformWindow,
        appearance: PlatformAppearance? = nil,
        analyticsContext: AnalyticsContext? = nil,
        cancelled: (() -> Void)? = nil,
        completion: @escaping ([String]?) -> Void
    ) {
        presentFilePanel(exts, allowMultiple, canChooseDirectories, window, appearance, analyticsContext, cancelled, completion)
    }

    private static func openFiles(_ exts: [String]?, _ allowMultiple: Bool, _ canChooseDirectories: Bool, _ window: PlatformWindow, _ appearance: PlatformAppearance?,
                                  _ analyticsContext: AnalyticsContext?, _ cancelled: (() -> Void)?, _ completion: @escaping ([String]?) -> Void) {
        let completion = FilePanelCompletion(completion)
        present(.systemFilePicker, analyticsContext, show: { show, finish in
            let request = PlatformOpenPanelRequest(canChooseFiles: !canChooseDirectories || exts?.isEmpty != true, canChooseDirectories: canChooseDirectories, canCreateDirectories: true,
                                                   allowsMultipleSelection: allowMultiple, allowedFileExtensions: exts, appearance: appearance ?? theme.colors.appearance)
            Platform.current.filePanels.open(request, host: .sheet(window: window), willPresent: show, completion: finish)
        }) { response in
            if case .cancelled = response { cancelled?() }
            completion.complete(response.value?.map(\.path).filter { path in
                guard let exts, !exts.contains((path as NSString).pathExtension.lowercased()) else { return true }
                return canChooseDirectories && path.isDirectory
            })
            announceFailure(of: response, for: window)
        }
    }

    public static func announceFailure<Value>(of response: PlatformPanelResult<Value>, for window: PlatformWindow) {
        if case .failed = response { LoomAppUI.toast(L.unscoped.unknownError, for: window) }
    }

    public static func selectFolder(for window: PlatformWindow, analyticsContext: AnalyticsContext? = nil, completion: @escaping (String) -> Void) {
        present(.systemFolderPicker, analyticsContext, show: { show, finish in
            let request = PlatformOpenPanelRequest(canChooseFiles: false, canChooseDirectories: true, canCreateDirectories: true, allowsMultipleSelection: false)
            Platform.current.filePanels.open(request, host: .sheet(window: window), willPresent: show, completion: finish)
        }) { response in
            if let path = response.value?.first?.path { completion(path) }
            announceFailure(of: response, for: window)
        }
    }

    public enum SaveContents {
        case file(String), data(Data)
    }

    public static func savePanel(_ contents: SaveContents, as name: String, for window: PlatformWindow,
                                 analyticsContext: AnalyticsContext? = nil, completion: ((String?) -> Void)? = nil) {
        save(contents, as: name, host: .above(window: window), for: window, analyticsContext) { saved in
            completion?(saved)
            guard let saved else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { showSavedPathSuccess(saved, window) }
        }
    }

    public static func savePanel(file: String, named: String, for window: PlatformWindow, completion: @escaping (String) -> Void) {
        save(.file(file), as: named, host: .sheet(window: window), for: window, nil) { if let saved = $0 { completion(saved) } }
    }

    private static func save(_ contents: SaveContents, as name: String, host: PlatformPanelHost, for window: PlatformWindow, _ analyticsContext: AnalyticsContext?,
                             completion: @escaping (String?) -> Void) {
        askWhereToSave(PlatformSavePanelRequest(nameFieldStringValue: name), host: host, for: window, analyticsContext) { response in
            guard let url = response.value else { return completion(nil) }
            DispatchQueue.global(qos: .userInitiated).async {
                let saved = (try? { () throws -> Void in
                    switch contents {
                    case let .file(path):
                        if path != url.path { try SaveMediaDestination(url: url).copy(from: path) }
                    case let .data(data): try SaveMediaDestination(url: url).write(data)
                    }
                }()) != nil
                DispatchQueue.main.async {
                    completion(saved ? url.path : nil)
                    if !saved { LoomAppUI.toast(L.unscoped.unknownError, for: window) }
                }
            }
        }
    }

    public static func askWhereToSave(_ request: PlatformSavePanelRequest, host: PlatformPanelHost, for window: PlatformWindow, _ analyticsContext: AnalyticsContext? = nil, completion: @escaping (PlatformPanelResult<URL>) -> Void) {
        present(.systemFileSave, analyticsContext, show: { show, finish in
            Platform.current.filePanels.save(request, host: host, willPresent: show, completion: finish)
        }) { announceFailure(of: $0, for: window); completion($0) }
    }

    public enum PickedPicture {
        case image(LoomPixelImage)
        case photo(Data)
    }

    public static func pickImage(for window: PlatformWindow, analyticsContext: AnalyticsContext?, completion: @escaping (PickedPicture?) -> Void) {
        guard !isPickingPicture else { return completion(nil) }
        isPickingPicture = true
        guard let taker = Platform.current.filePanels as? PlatformPictureTaking else {
            return PhotoCamera.open(for: window, analyticsContext: analyticsContext) { photo in
                isPickingPicture = false
                completion(photo.map(PickedPicture.photo))
            }
        }
        let presentation = Presentation(.systemPhotoPicker, analyticsContext), side = CGSize(width: 640, height: 640)
        taker.takePicture(maximumSize: side, for: window, appearance: theme.colors.appearance, willPresent: presentation.show) { picker, picture in
            defer { presentation.end(picker) }
            isPickingPicture = false
            completion(picture.flatMap { picture in
                let size = picture.size.aspectFilled(side)
                return picture.cgImage.flatMap { LoomImage(LoomImage($0, size: size).precomposed(), size: size).cgImage }.map(PickedPicture.image)
            })
        }
    }

    private static func present<Result>(_ screen: AnalyticsScreen, _ analyticsContext: AnalyticsContext?,
                                        show: @escaping (@escaping (PlatformPanel) -> Void, @escaping (PlatformPanelResult<Result>) -> Void) -> Void,
                                        completion: @escaping (PlatformPanelResult<Result>) -> Void) {
        let presentation = Presentation(screen, analyticsContext)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) {
            var shown: PlatformPanel?
            show({ panel in
                shown = panel
                presentation.show(panel)
            }, { response in
                defer { presentation.end(shown) }
                completion(response)
            })
        }
    }

    private struct Presentation {
        let screen: AnalyticsScreen, context: AnalyticsContext, lifetime: AnalyticsPresentation

        init(_ screen: AnalyticsScreen, _ context: AnalyticsContext?) {
            (self.screen, self.context) = (screen, context ?? Analytics.shared.unresolvedContext())
            lifetime = self.context.beginPresentation()
        }

        func show(_ owner: AnyObject) { Analytics.shared.screens.showStandalone(screen, owner: owner, context: context) }

        func end(_ owner: AnyObject?) {
            if let owner { Analytics.shared.screens.hideStandalone(owner: owner) }
            lifetime.end()
        }
    }

    private final class FilePanelCompletion {
        private var completion: (([String]?) -> Void)?
        init(_ completion: @escaping ([String]?) -> Void) { self.completion = completion }
        func complete(_ result: [String]?) {
            let completion = self.completion
            self.completion = nil
            completion?(result)
        }
        deinit { complete(nil) }
    }
}
