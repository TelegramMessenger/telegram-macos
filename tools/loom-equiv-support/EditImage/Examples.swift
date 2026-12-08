import AppKit
import LoomCore
import LoomTelegram
@testable import EditImageFixture

func editImageExamples() -> [ScreenExample] {
    func example(_ name: String, orientation: ImageOrientation? = nil, flipped: Bool = false,
                 dimensions: SelectionRectDimensions = .none, fixed: SelectionRectDimensions? = nil,
                 laidOut: Bool = true, paintings: [Int] = [], entities: [Int] = [],
                 title: String? = nil, cutout: Bool = false, hidden: Bool = false, exporting: Bool = false,
                 choice: String = "square", result: String = "saved",
                 edit: (inout EditedImageData) -> Void = { _ in }) -> ScreenExample {
        var data = EditedImageData(originalUrl: URL(fileURLWithPath: "/fixture"),
                                   orientation: orientation, dimensions: dimensions, isHorizontalFlipped: flipped,
                                   paintings: paintings, entities: entities)
        edit(&data)
        let session = EditImageFixtureSession(data)
        session.settings = fixed.map { .disableSizes(dimensions: $0, circle: true) } ?? .plain
        session.didApplyInitialSettings = laidOut
        session.doneString = title
        session.canCutOut = cutout
        session.elementsHidden = hidden
        session.isExporting = exporting
        var state = Value.null
        let cancel = session.subscribeState { state = $0 }
        cancel()
        return ScreenExample(name: name, functions: ["editImage.state": state], events: [
            "dimensionPicked": [.string(choice)], "saveResult": [.string(result)], "cutoutApplied": [],
            "key": [.string(hidden ? "delete" : "unknown")], "done": [], "cutout": [],
            "reset": [], "tapDimensions": [], "undo": [], "redo": [], "copy": [], "pasteImage": [],
        ])
    }

    return [
        ScreenExample(name: "waiting for the first editor state") { _ in
            let library = LoomLibraries([LoomTelegramLibraries.editImage])
            library.implementSource("editImage.state") { _, _, _ in {} }
            return library
        },
        example("empty editor", laidOut: false),
        example("one stroke", orientation: .right, paintings: [1], title: "", choice: "unknown", result: "unknown"),
        example("one entity", orientation: .up, dimensions: .original, entities: [1], title: FixtureDomain.strings[3]),
        example("many strokes and entities", orientation: .leftMirrored, flipped: true, dimensions: .x16_9,
                paintings: [1, 2], entities: [1, 2, 3], title: FixtureDomain.strings[2], cutout: true),
        example("fixed square before layout", fixed: .square, laidOut: false, title: "Set"),
        example("fixed none before layout", dimensions: .square, fixed: SelectionRectDimensions.none, laidOut: false),
        example("reset after fixed square layout", fixed: .square),
        example("selected pasted image with undo and redo") { data in
            let overlay = EditedImageData.Image(url: data.originalUrl, img: NSImage(size: NSSize(width: 1, height: 1)),
                                                stableId: 1, rect: .zero, rotation: 0)
            data.images = [overlay]
            data.selectedImage = overlay.stableId
            data.undo = [.images([], nil)]
            data.redo = [.images(data.images, nil)]
        },
        example("export in progress", orientation: .down, dimensions: .x9_16, fixed: .x9_16,
                exporting: true, result: "editsChanged"),
        example("child editor open", orientation: .left, cutout: true, hidden: true, result: "saveFailed"),
    ]
}
