import Cocoa
import InputDataUI
import LoomCore
import LoomTelegram
import SwiftSignalKit
import TGUIKit

enum EditImageControlsLoomLibrary {
    static func make(
        settings: EditControllerSettings,
        arguments: EditImageControlsArguments,
        stateValue: Signal<EditedImageData, NoError>
    ) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.editImageControls])
        let aspects = SelectionRectDimensions.all
        let allowsAspect: Bool
        switch settings {
        case .plain:
            allowsAspect = true
        case .disableSizes:
            allowsAspect = false
        }

        libraries.implementSource("editImageControls.state") { _, _, update in
            let doneTitle = arguments.getDoneString().map(Value.string) ?? .null
            let aspectTitles = Value.list(aspects.map { .string($0.description) })
            let disposable = (stateValue |> deliverOnMainQueue).start(next: { data in
                update(.record([
                    "rotated": .bool(data.orientation != nil),
                    "flipped": .bool(data.isHorizontalFlipped),
                    "drawn": .bool(!data.paintings.isEmpty || !data.entities.isEmpty),
                    "aspectSelected": .bool(data.dimensions != .none),
                    "allowsAspect": .bool(allowsAspect),
                    "allowsCutout": .bool(arguments.cutout != nil),
                    "aspects": aspectTitles,
                    "doneTitle": doneTitle,
                ]))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("editImageControls.save") { _, _ in arguments.success() }
        libraries.implementAction("editImageControls.rotate") { _, _ in arguments.rotate() }
        libraries.implementAction("editImageControls.flip") { _, _ in arguments.flip() }
        libraries.implementAction("editImageControls.draw") { _, _ in arguments.draw() }
        libraries.implementAction("editImageControls.setAspect") { args, _ in
            guard allowsAspect, let choice = args.first else { return }
            if choice == .null {
                arguments.selectionDimensions(.none)
            } else if let index = choice.asInt, aspects.indices.contains(index) {
                arguments.selectionDimensions(aspects[index])
            }
        }
        libraries.implementAction("editImageControls.cutout") { _, _ in arguments.cutout?() }
        return libraries
    }

    static func environment(_ base: LoomUIEnvironment) -> LoomUIEnvironment {
        let assets: [String: NSImage] = [
            "editImageControls:rotate": NSImage(resource: .iconEditImageRotate),
            "editImageControls:flip": NSImage(resource: .iconEditImageFlip),
            "editImageControls:draw": NSImage(resource: .iconEditImageDraw),
            "editImageControls:aspect": NSImage(resource: .iconEditImageSizes),
            "editImageControls:cutout": NSImage(resource: .iconEditImageCutout),
        ]
        var rendered: [String: CGImage] = [:]
        for (name, image) in assets {
            rendered[name] = image.precomposed(NSColor.white.withAlphaComponent(0.8))
            rendered[name + ":hover"] = image.precomposed(.white)
        }
        let images = rendered
        let resolver = base.resolver
        return LoomUIEnvironment(
            overrides: resolver.directory,
            signer: resolver.signer,
            requireSignatures: resolver.requireSignatures,
            overrideTrust: resolver.overrideTrust
        ) {
            var context = base.refresh()
            let fallback = context.theme.images
            context.theme.images = { name in images[name] ?? fallback?(name) }
            return context
        }
    }
}

public func editImageToolIcon(_ kind: String) -> NSImage? {
    switch kind {
    case "rotate": return NSImage(resource: .iconEditImageRotate)
    case "flip": return NSImage(resource: .iconEditImageFlip)
    case "draw": return NSImage(resource: .iconEditImageDraw)
    case "sizes": return NSImage(resource: .iconEditImageSizes)
    case "cutout": return NSImage(resource: .iconEditImageCutout)
    default: return nil
    }
}
