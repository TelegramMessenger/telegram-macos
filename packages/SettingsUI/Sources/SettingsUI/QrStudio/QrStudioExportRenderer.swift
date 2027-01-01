import Colors; import Foundation
import InputDataUI
import LoomApp
import TelegramRust

struct QrStudioExportScene {
    let colors: [QrStudioColor]
    let isGift: Bool
    let stickers: [LoomPixelImage?]
    let card: LoomPixelImage
    let screenSize: CGSize
    let screenCard: CGRect
}

func qrStudioTinted(_ image: LoomPixelImage, color: PlatformColor) -> LoomPixelImage? {
    var drawing = qrStudioDrawing(width: image.width, height: image.height)
    drawing.draw(image, in: drawing.bounds)
    drawing.fill(drawing.bounds, color.cgColor, blend: .sourceIn)
    return drawing.image()
}

func qrStudioExportImage(_ scene: QrStudioExportScene, size: CGSize, scale: CGFloat) -> LoomPixelImage? {
    guard let export = QrStudioExport(scene, on: size) else { return nil }
    let card = export.card
    var images: [String: LoomPixelImage] = ["card": scene.card], fill = "#000000", backdrop = CGRect.zero
    if scene.isGift {
        fill = scene.colors[1].hex
        images["backdrop"] = qrStudioGiftDisc(inner: scene.colors[0], outer: scene.colors[1])
        backdrop = qrStudioGiftDiscRect(center: CGPoint(x: card.center_x, y: card.center_y), scale: card.scale)
    } else {
        images["backdrop"] = qrStudioMeshImage(colors: scene.colors, size: size)
        backdrop = QrStudioPage().frame(at: 0.0, in: size)
    }
    for (index, sticker) in scene.stickers.enumerated() { images["sticker-\(index)"] = sticker }
    let sprites: [LoomApp.Value] = export.sprites.compactMap { sprite -> LoomApp.Value? in
        let image = "sticker-\(sprite.kind == 2 ? Int(sprite.index) : Int(sprite.kind))"
        guard images[image] != nil else { return nil }
        return ["image": .string(image), "x": .double(sprite.x), "y": .double(sprite.y), "side": .double(sprite.scale), "angle": .double(sprite.degrees), "opacity": .double(Double(sprite.opacity))]
    }
    return qrStudioInkImage("qr.export", state: [
        "width": .double(size.width), "height": .double(size.height), "fill": .string(fill),
        "backdrop": images["backdrop"] == nil ? "" : "backdrop",
        "backdropX": .double(backdrop.minX), "backdropY": .double(backdrop.minY), "backdropWidth": .double(backdrop.width), "backdropHeight": .double(backdrop.height),
        "sprites": .list(sprites), "cardX": .double(card.x), "cardY": .double(card.y), "cardWidth": .double(card.width), "cardHeight": .double(card.height), "cardScale": .double(card.scale),
    ], size: size, images: images, pixelSize: CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded()))
}
