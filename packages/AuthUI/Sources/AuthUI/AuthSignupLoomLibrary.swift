import Cocoa
import SwiftSignalKit
import TelegramCore
import TGUIKit
import FilePanelHooks
import InputDataUI
import LoomCore
import LoomUI
import LoomTelegram
import ImageDecodeXPC

public final class Auth_SignupSession {
    private final class Inputs {
        let state = ValuePromise<Value>(.record(["ready": .bool(false)]), ignoreRepeated: true)
        var takeNext: ((String, String, String?) -> Void)?
        var locked = false
        var photoGeneration = 0
        let images = LoomPickedImages(limit: 1)

        func clearPhoto() {
            photoGeneration += 1
            images.removeAll()
        }
    }

    let libraries: LoomLibraries
    var images: LoomPickedImages { inputs.images }
    private let inputs = Inputs()

    public init() {
        let libraries = LoomTelegramLibraries.registry()
        let inputs = self.inputs
        libraries.implementSource("authSignup.state") { _, _, update in
            let disposable = (inputs.state.get() |> deliverOnMainQueue).start(next: { update($0) })
            return { disposable.dispose() }
        }
        libraries.implementAction("authSignup.submit") { args, _ in
            guard !inputs.locked, let firstName = args.first?.text else { return }
            let photo = args.count > 2 ? args[2].text : ""
            inputs.takeNext?(firstName, args.count > 1 ? args[1].text : "", photo.isEmpty ? nil : photo)
        }
        libraries.implementAction("authSignup.pickPhoto") { [inputs] args, call in
            let event = args.first?.text ?? ""
            guard let window = (call.origin as? NSView)?.window as? Window else { return }
            let previewScale = min(2, max(1, window.backingScaleFactor))
            FeatureFilePanelsHooks.filePanel(with: FeatureFilePanelsHooks.photoExts, allowMultiple: false, canChooseDirectories: false, for: window, completion: { paths in
                guard let path = paths?.first else { return }
                inputs.clearPhoto()
                let generation = inputs.photoGeneration
                call.send(event, [.string(path), .string("")])
                isolatedImage(contentsOf: URL(fileURLWithPath: path)) { [weak inputs] image in
                    guard inputs?.photoGeneration == generation, let image = image?._cgImage else { return }
                    LoomImagePipeline.background { [weak inputs] in
                        let size = CGSize(width: 140, height: 140)
                        guard let preview = LoomImageTransform.apply(image, size: size, scale: previewScale, options: .init()) else { return }
                        DispatchQueue.main.async { [weak inputs] in
                            guard let inputs, inputs.photoGeneration == generation,
                                  let view = call.origin as? LoomView,
                                  view.runtime.value(of: "photo") == .string(path) else { return }
                            call.send(event, [.string(path), .string(inputs.images.add(preview))])
                        }
                    }
                }
            })
        }
        libraries.implementAction("authSignup.removePhoto") { _, _ in
            inputs.clearPhoto()
        }
        self.libraries = libraries
    }

    public func update(_ locked: Bool, error: SignUpError?, takeNext: @escaping (String, String, String?) -> Void, takeTerms: @escaping () -> Void) {
        inputs.takeNext = takeNext
        inputs.locked = locked
        inputs.state.set(.record([
            "ready": .bool(true),
            "locked": .bool(locked),
            "error": error.map { .string(String(describing: $0)) } ?? .null,
        ]))
    }
}
