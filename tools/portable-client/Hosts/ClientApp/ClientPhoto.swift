import Foundation
import ImageDecodeIsolated
import PlatformServices
import SwiftSignalKit

final class ClientPhoto {
    let progress = ValuePromise<Float?>(nil)
    private let profiles: ClientProfiles
    private let images: ImageDecodeIsolatedClient
    private let panels: () -> PlatformFilePanels
    private let upload = MetaDisposable()
    private var choice = 0
    private var panel: PlatformPanel?
    private var editor: ClientPhotoEditor?
    private weak var pages: ClientPages?

    init(_ profiles: ClientProfiles, images: ImageDecodeIsolatedClient = ImageDecodeIsolatedClient(), panels: @escaping @autoclosure () -> PlatformFilePanels = Platform.current.filePanels) {
        (self.profiles, self.images, self.panels) = (profiles, images, panels)
    }

    deinit {
        panel?.cancel()
        upload.dispose()
    }

    func choose(on pages: ClientPages) {
        drop()
        self.pages = pages
        let request = PlatformOpenPanelRequest(allowsMultipleSelection: false, allowedContentTypeIdentifiers: ["public.image"]), choice = choice
        panel = panels().open(request, host: .floating) { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.choice == choice else { return }
                self.panel = nil
                switch result {
                case let .chosen(files): files.first.map(self.read)
                case .cancelled: break
                case .failed: self.pages?.unavailable()
                }
            }
        }
    }

    private func read(_ file: URL) {
        let choice = choice
        DispatchQueue.global(qos: .userInitiated).async { [weak self, images] in
            let bytes = Platform.current.regularFiles.readFile(file.resolvingSymlinksInPath(), maximumBytes: ImageDecodeRequest.maximumInputBytes)?.bytes ?? []
            images.decode(Data(bytes), maximumEdge: ImageDecodeRequest.maximumEdge) { result in
                DispatchQueue.main.async {
                    guard let self, self.choice == choice, let pages = self.pages else { return }
                    switch result {
                    case let .success(picture): self.edit(picture, on: pages)
                    case let .failure(error):
                        Log.warn("profile photo: \(error)")
                        pages.ask(ClientDialog(text: pages.labels.text("AIAssistant.ChatContents.CouldNotReadFile", file.lastPathComponent), single: true))
                    }
                }
            }
        }
    }

    private func edit(_ picture: DecodedImage, on pages: ClientPages) {
        editor = ClientPhotoEditor(picture, images: images, on: pages) { [weak self] photo in
            self?.drop()
            if let photo { self?.send(photo) }
        }
        pages.cover(editor?.screen)
    }

    private func send(_ photo: EncodedPhoto) {
        cancel()
        progress.set(0)
        upload.set((profiles.setPhoto(photo) |> deliverOnMainQueue).start(next: { [progress] in progress.set($0) }, error: { [progress] in
            Log.warn("profile photo: \($0)")
            progress.set(nil)
        }, completed: { [progress] in progress.set(nil) }))
    }

    func drop() {
        choice += 1
        panel?.cancel()
        if editor != nil { pages?.cover(nil) }
        (panel, editor) = (nil, nil)
    }

    func cancel() {
        upload.set(nil)
        progress.set(nil)
    }
}
