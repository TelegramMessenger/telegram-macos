import AppKit
import PhotosUI
import PlatformServices
import UniformTypeIdentifiers

@available(macOS 13.0, *)
final class MacPhoto: PlatformPhoto {
    private let provider: NSItemProvider

    init(_ provider: NSItemProvider) { self.provider = provider }

    static func mediaType(for identifiers: [String]) -> UTType? {
        let types = identifiers.compactMap { UTType($0) }
        let image = types.first { $0.conforms(to: .image) }
        let video = types.first { $0.conforms(to: .movie) }
        return types.contains(.livePhoto) ? image ?? video : video ?? image
    }

    static func fileExtension(of url: URL, as type: UTType) -> String {
        let originalType = UTType(filenameExtension: url.pathExtension)
        let matches = originalType.map { $0.conforms(to: type.conforms(to: .movie) ? .movie : .image) } == true
        return matches ? url.pathExtension : type.preferredFilenameExtension ?? (type.conforms(to: .movie) ? "mov" : "jpg")
    }

    private static func copy(_ url: URL, as type: UTType, into directory: URL) -> URL? {
        let destination = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension(fileExtension(of: url, as: type))
        do {
            try FileManager.default.copyItem(at: url, to: destination)
            return destination
        } catch {
            try? FileManager.default.removeItem(at: destination)
            return nil
        }
    }

    func copy(into directory: URL, completion: @escaping (URL?) -> Void) -> Progress? {
        guard let type = Self.mediaType(for: provider.registeredTypeIdentifiers) else {
            completion(nil)
            return nil
        }
        return provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, _ in
            completion(url.flatMap { Self.copy($0, as: type, into: directory) })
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
            completion(response == .OK ? providers.map(MacPhoto.init) : [])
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
