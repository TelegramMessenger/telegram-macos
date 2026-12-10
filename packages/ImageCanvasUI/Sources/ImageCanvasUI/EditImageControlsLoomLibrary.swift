import Cocoa
import InputDataUI
import LoomCore
import LoomTelegram
import SwiftSignalKit
import TGUIKit

enum EditImageControlsLoomLibrary {
    private static func aspectID(_ dimension: SelectionRectDimensions) -> String {
        switch dimension {
        case .none: return "none"
        case .original: return "original"
        case .square: return "square"
        case .x2_3: return "2x3"
        case .x3_5: return "3x5"
        case .x3_4: return "3x4"
        case .x4_5: return "4x5"
        case .x5_7: return "5x7"
        case .x9_16: return "9x16"
        case .x16_9: return "16x9"
        }
    }

    static func make(
        settings: EditControllerSettings,
        arguments: EditImageControlsArguments,
        stateValue: Signal<EditedImageData, NoError>
    ) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.editImageControls])
        let aspects = SelectionRectDimensions.all
        let settingsKind: String
        switch settings {
        case .plain:
            settingsKind = "plain"
        case .disableSizes:
            settingsKind = "disableSizes"
        }

        libraries.implementSource("editImageControls.state") { _, _, update in
            let doneTitle = arguments.getDoneString().map(Value.string) ?? .null
            let aspectIDs = Value.list(aspects.map { .string(aspectID($0)) })
            let disposable = (stateValue |> deliverOnMainQueue).start(next: { data in
                update(.record([
                    "orientation": data.orientation.map { .string(String(describing: $0)) } ?? .null,
                    "flipped": .bool(data.isHorizontalFlipped),
                    "paintingCount": .int(data.paintings.count),
                    "entityCount": .int(data.entities.count),
                    "dimension": .string(aspectID(data.dimensions)),
                    "settingsKind": .string(settingsKind),
                    "hasCutoutHandler": .bool(arguments.cutout != nil),
                    "aspects": aspectIDs,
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
            guard case .plain = settings, let choice = args.first else { return }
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
