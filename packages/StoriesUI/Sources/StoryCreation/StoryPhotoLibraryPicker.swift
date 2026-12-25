import Foundation
import PlatformServices

package final class StoryPhotoLibraryImport {
    package struct Result {
        package var files: [StoryDraftFile] = []
        package var failed = 0
    }

    private var progress: Progress?
    private var result = Result()
    private var completion: ((Result) -> Void)?

    func start(_ photos: [PlatformPhoto], completion: @escaping (Result) -> Void) {
        self.completion = completion
        load(photos[...])
    }

    func cancel() {
        completion = nil
        result = Result()
        progress?.cancel()
        progress = nil
    }

    private func load(_ remaining: ArraySlice<PlatformPhoto>) {
        guard completion != nil else { return }
        guard let photo = remaining.first else {
            let completion = self.completion
            self.completion = nil
            let result = self.result
            self.result = Result()
            completion?(result)
            return
        }
        progress = photo.copy(into: FileManager.default.temporaryDirectory) { [weak self] url in
            let file = url.map { StoryDraftFile($0, owned: true) }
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

package final class StoryPhotoLibraryPicker {
    private var panel: PlatformPanel?
    private let importer = StoryPhotoLibraryImport()
    private var completion: ((StoryPhotoLibraryImport.Result) -> Void)?

    package init() {}

    package func present(in parent: AnyObject, limit: Int, completion: @escaping (StoryPhotoLibraryImport.Result) -> Void) {
        self.completion = completion
        panel = Platform.current.filePanels.choosePhotos(limit: limit, in: parent) { [weak self] photos in
            guard let self else { return }
            self.panel = nil
            self.importer.start(photos) { [weak self] result in self?.finish(result) }
        }
    }

    package func cancel() {
        panel?.cancel()
        panel = nil
        importer.cancel()
        finish(.init())
    }

    private func finish(_ result: StoryPhotoLibraryImport.Result) {
        let completion = self.completion
        self.completion = nil
        completion?(result)
    }
}
