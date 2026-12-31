import Colors; import Foundation
import InputDataUI
import LoomCore
import LoomTelegram
import TelegramRust

struct QrStudioExportScene {
    enum Background {
        case mesh([QrStudioColor])
        case emoji(colors: [QrStudioColor], stickers: [QrStudioExportSticker])
        case gift(inner: QrStudioColor, outer: QrStudioColor, symbol: LoomPixelImage?, model: QrStudioExportSticker?)
    }

    var background: Background
    var card: LoomPixelImage
    var screenSize: CGSize
    var screenCard: CGRect
}

func qrStudioTinted(_ image: LoomPixelImage, color: PlatformColor) -> LoomPixelImage? {
    var drawing = qrStudioDrawing(width: image.width, height: image.height)
    drawing.draw(image, in: drawing.bounds)
    drawing.fill(drawing.bounds, color.cgColor, blend: .sourceIn)
    return drawing.image()
}

private struct QrStudioExportSprite: LoomEncodableRecord {
    let id: Int
    let image: String
    let x: Double
    let y: Double
    let side: Double
    let angle: Double
    let veil: String
}

func qrStudioExportImage(_ scene: QrStudioExportScene, canvas: QrStudioExportCanvas) -> LoomPixelImage? {
    let size = canvas.size
    let pixel = canvas.pixelSize
    guard let export = QrStudioExport(scene, on: size) else { return nil }
    let card = export.card, k = card.scale
    let motion = LoomMotionPlan("qr.motion", bundle: .module)

    var images: [String: LoomPixelImage] = ["card": scene.card]
    var sprites: [QrStudioExportSprite] = []
    var fill = "#000000"
    var backdrop = CGRect(origin: .zero, size: size)

    func place(_ sprite: TelegramQrSprite, key: String, image: @autoclosure () -> LoomPixelImage?) {
        guard let picture = images[key] ?? image() else { return }
        images[key] = picture
        let side = sprite.scale
        sprites.append(QrStudioExportSprite(id: sprites.count, image: key, x: sprite.x - side * 0.5, y: sprite.y - side * 0.5, side: side, angle: sprite.degrees,
                                            veil: String(format: "#FFFFFF%02X", Int((Double(sprite.opacity) * 255.0).rounded()))))
    }

    func mesh(_ colors: [QrStudioColor]) {
        images["backdrop"] = qrStudioMeshImage(colors: colors, size: size)
        backdrop = QrStudioPage().frame(at: 0.0, in: size)
    }

    switch scene.background {
    case let .mesh(colors):
        mesh(colors)
    case let .emoji(colors, stickers):
        mesh(colors)
        for sprite in export.sprites {
            place(sprite, key: "sticker-\(sprite.index)-\(sprite.group)", image: stickers[Int(sprite.index)].image(group: Int(sprite.group), at: 0.0, motion: motion))
        }
    case let .gift(inner, outer, symbol, model):
        fill = outer.hex
        images["backdrop"] = qrStudioGiftDisc(inner: inner, outer: outer)
        backdrop = qrStudioGiftDiscRect(center: CGPoint(x: card.center_x, y: card.center_y), scale: k)
        for sprite in export.sprites {
            if sprite.kind == 0 { place(sprite, key: "symbol", image: symbol) } else { place(sprite, key: "model-\(sprite.group)", image: model?.image(group: Int(sprite.group), at: 0.0, motion: motion)) }
        }
    }

    return qrStudioInkImage("qr.export", state: [
        "width": .double(Double(size.width)), "height": .double(Double(size.height)), "fill": .string(fill),
        "backdrop": .string(images["backdrop"] == nil ? "" : "backdrop"),
        "backdropX": .double(Double(backdrop.minX)), "backdropY": .double(Double(backdrop.minY)),
        "backdropWidth": .double(Double(backdrop.width)), "backdropHeight": .double(Double(backdrop.height)),
        "sprites": sprites.loomValue,
        "cardX": .double(card.x), "cardY": .double(card.y),
        "cardWidth": .double(card.width), "cardHeight": .double(card.height),
        "shadowRadius": .double(11.0 * k), "shadowOpacity": .double(0.08),
    ], size: size, images: images, pixelSize: pixel)
}
