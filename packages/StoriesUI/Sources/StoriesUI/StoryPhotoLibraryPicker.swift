import Foundation
import PhotosUI
import UniformTypeIdentifiers

@available(macOS 13.0, *)
final class StoryPhotoLibraryImport {
    struct Result {
        var files: [StoryDraftFile] = []
        var failed = 0
    }

    private var progress: Progress?
    private var result = Result()
    private var completion: ((Result) -> Void)?

    func start(_ providers: [NSItemProvider], completion: @escaping (Result) -> Void) {
        self.completion = completion
        load(providers[...])
    }

    func cancel() {
        completion = nil
        result = Result()
        progress?.cancel()
        progress = nil
    }

    static func mediaType(for identifiers: [String]) -> UTType? {
        let types = identifiers.compactMap { UTType($0) }
        let image = types.first { $0.conforms(to: .image) }
        let video = types.first { $0.conforms(to: .movie) }
        return types.contains(.livePhoto) ? image ?? video : video ?? image
    }

    private static func copy(_ url: URL, as type: UTType) throws -> StoryDraftFile {
        let originalType = UTType(filenameExtension: url.pathExtension)
        let matches = originalType.map { $0.conforms(to: type.conforms(to: .movie) ? .movie : .image) } == true
        let suffix = matches ? url.pathExtension : type.preferredFilenameExtension ?? (type.conforms(to: .movie) ? "mov" : "jpg")
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(suffix)
        let file = StoryDraftFile(destination, owned: true)
        try FileManager.default.copyItem(at: url, to: destination)
        return file
    }

    private func load(_ remaining: ArraySlice<NSItemProvider>) {
        guard completion != nil else { return }
        guard let provider = remaining.first else {
            let completion = self.completion
            self.completion = nil
            let result = self.result
            self.result = Result()
            completion?(result)
            return
        }
        guard let type = Self.mediaType(for: provider.registeredTypeIdentifiers) else {
            result.failed += 1
            load(remaining.dropFirst())
            return
        }
        progress = provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { [weak self] url, _ in
            let file = url.flatMap { try? Self.copy($0, as: type) }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.completion != nil else { return }
                self.progress = nil
                if let file {
                    self.result.files.append(file)
                } else {
                    self.result.failed += 1
                }
                self.load(remaining.dropFirst())
            }
        }
    }
}

@available(macOS 13.0, *)
final class StoryPhotoLibraryPicker: NSObject, PHPickerViewControllerDelegate {
    private weak var parent: NSWindow?
    private var sheet: NSWindow?
    private var providers: [NSItemProvider] = []
    private let importer = StoryPhotoLibraryImport()
    private var completion: ((StoryPhotoLibraryImport.Result) -> Void)?

    func present(in parent: NSWindow, limit: Int, completion: @escaping (StoryPhotoLibraryImport.Result) -> Void) {
        self.parent = parent
        self.completion = completion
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
            if response == .OK {
                self.importer.start(providers) { [weak self] result in self?.finish(result) }
            } else {
                self.finish(.init())
            }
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
        importer.cancel()
        finish(.init())
    }

    private func finish(_ result: StoryPhotoLibraryImport.Result) {
        let completion = self.completion
        self.completion = nil
        completion?(result)
    }
}
