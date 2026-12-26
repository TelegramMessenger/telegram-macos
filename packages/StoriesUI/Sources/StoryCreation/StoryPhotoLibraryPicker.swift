import Foundation
import PlatformServices

package final class StoryPhotoLibraryPicker {
    package struct Result {
        package var files: [StoryDraftFile] = []
        package var failed = 0
        package var chosen = 0
    }

    private var panel: PlatformPanel?
    private var progress: Progress?
    private var result = Result()
    private var completion: ((Result) -> Void)?

    package init() {}

    package func present(in parent: AnyObject, limit: Int, completion: @escaping (Result) -> Void) {
        self.completion = completion
        panel = Platform.current.filePanels.choosePhotos(limit: limit, in: parent) { [weak self] photos in
            guard let self else { return }
            self.panel = nil
            self.result.chosen = photos.count
            self.load(photos.prefix(limit))
        }
    }

    package func cancel() {
        panel?.cancel()
        panel = nil
        progress?.cancel()
        progress = nil
        result = Result()
        finish()
    }

    private func load(_ remaining: ArraySlice<PlatformPhoto>) {
        guard completion != nil else { return }
        guard let photo = remaining.first else { return finish() }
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

    private func finish() {
        let (completion, result) = (self.completion, self.result)
        (self.completion, self.result) = (nil, Result())
        completion?(result)
    }
}
