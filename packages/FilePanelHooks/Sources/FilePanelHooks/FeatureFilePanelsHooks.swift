import Cocoa
import AppAnalytics

public enum FeatureFilePanelsHooks {
    public static let mediaExts: [String] = ["png", "jpg", "jpeg", "tiff", "heic", "mp4", "mov", "avi", "gif", "m4v"]
    public static let photoExts: [String] = ["png", "jpg", "jpeg", "tiff", "heic"]
    public static let videoExts: [String] = ["mp4", "mov", "avi", "m4v"]
    public static let audioExts: [String] = ["mp3", "wav", "m4a", "ogg"]

    public static var presentFilePanel: ([String]?, Bool, Bool, NSWindow, NSAppearance?, AnalyticsContext?, (() -> Void)?, @escaping ([String]?) -> Void) -> Void = { _, _, _, _, _, _, _, completion in
        completion(nil)
    }

    public static var presentSelectFolder: (NSWindow, AnalyticsContext?, @escaping (String) -> Void) -> Void = { _, _, _ in }

    public static var presentSavePanel: (String, String, NSWindow, String?, AnalyticsContext?, ((String?) -> Void)?) -> Void = { _, _, _, _, _, completion in
        completion?(nil)
    }

    public static var presentSavePanelNamed: (String, String, NSWindow, AnalyticsContext?, ((String) -> Void)?) -> Void = { _, _, _, _, _ in }

    public static var presentPicturePicker: (NSWindow, AnalyticsContext?, @escaping (NSImage?) -> Void) -> Void = { _, _, completion in
        completion(nil)
    }

    public static var showSavedPathSuccess: (String) -> Void = { _ in }

    public static func filePanel(
        with exts: [String]? = nil,
        allowMultiple: Bool = true,
        canChooseDirectories: Bool = false,
        for window: NSWindow,
        appearance: NSAppearance? = nil,
        analyticsContext: AnalyticsContext? = nil,
        cancelled: (() -> Void)? = nil,
        completion: @escaping ([String]?) -> Void
    ) {
        presentFilePanel(exts, allowMultiple, canChooseDirectories, window, appearance, analyticsContext, cancelled, completion)
    }

    public static func selectFolder(
        for window: NSWindow,
        analyticsContext: AnalyticsContext? = nil,
        completion: @escaping (String) -> Void
    ) {
        presentSelectFolder(window, analyticsContext, completion)
    }

    public static func savePanel(
        file: String,
        ext: String,
        for window: NSWindow,
        defaultName: String? = nil,
        analyticsContext: AnalyticsContext? = nil,
        completion: ((String?) -> Void)? = nil
    ) {
        presentSavePanel(file, ext, window, defaultName, analyticsContext, completion)
    }

    public static func savePanel(
        file: String,
        named: String,
        for window: NSWindow,
        analyticsContext: AnalyticsContext? = nil,
        completion: ((String) -> Void)? = nil
    ) {
        presentSavePanelNamed(file, named, window, analyticsContext, completion)
    }

    public static func pickImage(
        for window: NSWindow,
        analyticsContext: AnalyticsContext?,
        completion: @escaping (NSImage?) -> Void
    ) {
        presentPicturePicker(window, analyticsContext, completion)
    }
}
