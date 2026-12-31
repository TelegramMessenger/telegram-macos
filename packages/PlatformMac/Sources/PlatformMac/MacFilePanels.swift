import AppKit
import UniformTypeIdentifiers
import PlatformServices

final class MacPanel: PlatformPanel {
    let panel: NSSavePanel

    init(_ panel: NSSavePanel) {
        self.panel = panel
    }

    func cancel() {
        panel.cancel(nil)
    }
}

final class MacFilePanels: PlatformFilePanels {
    func mimeType(forExtension ext: String) -> String? {
        if #available(macOS 11.0, *) { return UTType(filenameExtension: ext)?.preferredMIMEType }
        return UTTypeCreatePreferredIdentifierForTag(kUTTagClassFilenameExtension, ext as CFString, nil)
            .flatMap { UTTypeCopyPreferredTagWithClass($0.takeRetainedValue(), kUTTagClassMIMEType)?.takeRetainedValue() as String? }
    }
    func filenameExtension(forMIMEType type: String) -> String? {
        if #available(macOS 11.0, *) { return UTType(mimeType: type)?.preferredFilenameExtension }
        return nil
    }

    private static func apply(extensions: [String]?, contentTypes: [String]?, to panel: NSSavePanel) {
        if let extensions = extensions {
            panel.allowedFileTypes = extensions
        } else if let contentTypes = contentTypes {
            if #available(macOS 11.0, *) {
                panel.allowedContentTypes = contentTypes.compactMap { UTType($0) }
            } else {
                panel.allowedFileTypes = contentTypes
            }
        }
    }

    private static func present(_ panel: NSSavePanel, host: PlatformPanelHost, finish: @escaping (NSApplication.ModalResponse) -> Void) {
        switch host {
        case let .sheet(window):
            if let window = window as? NSWindow {
                panel.beginSheetModal(for: window, completionHandler: finish)
            } else {
                panel.begin(completionHandler: finish)
            }
        case .floating:
            panel.begin(completionHandler: finish)
        case let .above(window):
            let window = window as? NSWindow, level = window?.level
            window?.level = .normal
            panel.begin { response in
                if let window, let level { window.level = level }
                finish(response)
            }
        case .modal:
            finish(panel.runModal())
        }
    }

    static func configure(_ panel: NSSavePanel, directoryURL: URL?, message: String?, prompt: String?, appearanceName: String?) {
        if let directoryURL = directoryURL { panel.directoryURL = directoryURL }
        if let message = message { panel.message = message }
        if let prompt = prompt { panel.prompt = prompt }
        if let appearanceName = appearanceName { panel.appearance = NSAppearance(named: NSAppearance.Name(appearanceName)) }
    }

    static func result<Value>(_ response: NSApplication.ModalResponse, _ value: () -> Value?) -> PlatformPanelResult<Value> {
        if response == .OK, let value = value() {
            return .chosen(value)
        }
        return response == .cancel ? .cancelled : .failed
    }

    private static func show<Value>(_ panel: NSSavePanel, canCreateDirectories: Bool?, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?,
                                    value: @escaping () -> Value?, completion: @escaping (PlatformPanelResult<Value>) -> Void) -> PlatformPanel {
        if let canCreateDirectories { panel.canCreateDirectories = canCreateDirectories }
        let handle = MacPanel(panel)
        willPresent?(handle)
        present(panel, host: host) { completion(result($0, value)) }
        return handle
    }

    func open(_ request: PlatformOpenPanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?,
              completion: @escaping (PlatformPanelResult<[URL]>) -> Void) -> PlatformPanel {
        let panel = NSOpenPanel()
        panel.canChooseFiles = request.canChooseFiles
        panel.canChooseDirectories = request.canChooseDirectories
        panel.allowsMultipleSelection = request.allowsMultipleSelection
        MacFilePanels.apply(extensions: request.allowedFileExtensions, contentTypes: request.allowedContentTypeIdentifiers, to: panel)
        MacFilePanels.configure(panel, directoryURL: request.directoryURL, message: request.message, prompt: request.prompt, appearanceName: request.appearance?.nsAppearance.name.rawValue)
        return MacFilePanels.show(panel, canCreateDirectories: request.canCreateDirectories, host: host, willPresent: willPresent, value: { panel.urls }, completion: completion)
    }

    func choosePhotos(limit: Int, in window: AnyObject, completion: @escaping ([PlatformPhoto]) -> Void) -> PlatformPanel? {
        guard #available(macOS 13.0, *), let window = window as? NSWindow else {
            completion([])
            return nil
        }
        return MacPhotoPanel(limit: limit, in: window, completion: completion)
    }

    func save(_ request: PlatformSavePanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?,
              completion: @escaping (PlatformPanelResult<URL>) -> Void) -> PlatformPanel {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = request.nameFieldStringValue
        MacFilePanels.apply(extensions: request.allowedFileExtensions, contentTypes: nil, to: panel)
        MacFilePanels.configure(panel, directoryURL: request.directoryURL, message: request.message, prompt: request.prompt, appearanceName: request.appearanceName)
        return MacFilePanels.show(panel, canCreateDirectories: request.canCreateDirectories, host: host, willPresent: willPresent, value: { panel.url }, completion: completion)
    }
}

final class MacSharing: NSObject, PlatformSharing, NSSharingServicePickerDelegate, NSSharingServiceDelegate {
    private var active: [ObjectIdentifier: (NSSharingServicePicker, ((Bool) -> Void)?)] = [:]

    func showPicker(items: [PlatformShareItem], relativeTo rectInWindow: CGRect, in window: AnyObject, preferredEdge: PlatformRectEdge,
                    completion: ((Bool) -> Void)?) {
        guard let window = window as? NSWindow, let anchor = window.contentView else {
            completion?(false)
            return
        }
        let values: [Any] = items.map { item in
            switch item {
            case let .text(text):
                return text
            case let .url(url), let .file(url):
                return url
            }
        }
        let picker = NSSharingServicePicker(items: values)
        if completion != nil {
            picker.delegate = self
            active[ObjectIdentifier(picker)] = (picker, completion)
        }
        let edge: NSRectEdge
        switch preferredEdge {
        case .minX:
            edge = .minX
        case .minY:
            edge = .minY
        case .maxX:
            edge = .maxX
        case .maxY:
            edge = .maxY
        }
        picker.show(relativeTo: anchor.convert(rectInWindow, from: nil), of: anchor, preferredEdge: edge)
    }

    private func finish(_ picker: NSSharingServicePicker, _ shared: Bool) {
        let entry = active.removeValue(forKey: ObjectIdentifier(picker))
        entry?.1?(shared)
    }

    private var pending: [ObjectIdentifier: NSSharingServicePicker] = [:]

    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, delegateFor sharingService: NSSharingService) -> NSSharingServiceDelegate? {
        pending[ObjectIdentifier(sharingService)] = sharingServicePicker
        return self
    }

    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        if service == nil {
            finish(sharingServicePicker, false)
        }
    }

    func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        if let picker = pending.removeValue(forKey: ObjectIdentifier(sharingService)) {
            finish(picker, true)
        }
    }

    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        if let picker = pending.removeValue(forKey: ObjectIdentifier(sharingService)) {
            finish(picker, false)
        }
    }
}
