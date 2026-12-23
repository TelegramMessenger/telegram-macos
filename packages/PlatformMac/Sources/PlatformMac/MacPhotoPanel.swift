import AppKit
import PhotosUI
import PlatformServices

extension NSItemProvider {
    var platformFilePhoto: PlatformFilePhoto {
        PlatformFilePhoto(typeIdentifiers: registeredTypeIdentifiers) { type, receive in
            self.loadFileRepresentation(forTypeIdentifier: type) { url, _ in receive(url) }
        }
    }
}

@available(macOS 13.0, *)
final class MacPhotoPanel: NSObject, PlatformPanel, PHPickerViewControllerDelegate {
    private weak var parent: NSWindow?
    private var sheet: NSWindow?
    private var providers: [NSItemProvider] = []

    init(limit: Int, in parent: NSWindow, completion: @escaping ([PlatformPhoto]) -> Void) {
        self.parent = parent
        super.init()
        var configuration = PHPickerConfiguration()
        configuration.filter = .any(of: [.images, .videos])
        configuration.selectionLimit = limit
        configuration.selection = limit > 1 ? .ordered : .default
        configuration.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = self
        let sheet = NSWindow(contentViewController: picker)
        sheet.setContentSize(NSSize(width: 560, height: 520))
        self.sheet = sheet
        parent.beginSheet(sheet) { [weak self] response in
            guard let self, self.sheet != nil else { return }
            self.sheet = nil
            let providers = self.providers
            self.providers = []
            completion(response == .OK ? providers.map(\.platformFilePhoto) : [])
        }
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        guard let sheet, sheet.contentViewController === picker else { return }
        providers = results.map(\.itemProvider)
        parent?.endSheet(sheet, returnCode: results.isEmpty ? .cancel : .OK)
    }

    func cancel() {
        if let sheet {
            self.sheet = nil
            parent?.endSheet(sheet, returnCode: .cancel)
        }
        providers = []
    }
}
