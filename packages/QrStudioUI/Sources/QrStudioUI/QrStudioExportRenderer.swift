import Colors; import Foundation
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI

struct QrStudioExportPatternItem {
    enum Content: Equatable {
        case sticker(Int)
        case symbol
        case model
    }

    var content: Content
    var point: CGPoint
    var side: CGFloat
    var degrees: Double
    var hash: Double
}

struct QrStudioExportScene {
    enum Background {
        case mesh([QrStudioColor])
        case image(LoomPixelImage)
        case emoji(colors: [QrStudioColor], stickers: [QrStudioExportSticker], items: [QrStudioExportPatternItem])
        case gift(inner: QrStudioColor, outer: QrStudioColor, symbol: LoomPixelImage?, model: QrStudioExportSticker?, items: [QrStudioExportPatternItem])
    }

    var background: Background
    var card: LoomPixelImage
    var screenSize: CGSize
    var screenCard: CGRect
    var isLight: Bool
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

private let qrStudioExportDocument: Document? = Bundle.module.url(forResource: "qr.export", withExtension: "loomb", subdirectory: "Loom")
    .flatMap { try? Data(contentsOf: $0) }
    .flatMap { try? Document(data: $0, limits: .bundled) }

func qrStudioExportImage(_ scene: QrStudioExportScene, canvas: QrStudioExportCanvas) -> LoomPixelImage? {
    guard let document = qrStudioExportDocument else { return nil }
    let size = canvas.size
    let pixel = canvas.pixelSize
    let card = QrStudioExportLayout.cardRect(canvas: size, cardSize: scene.screenCard.size, screenSize: scene.screenSize, screenCard: scene.screenCard)
    let k = card.width / max(1.0, scene.screenCard.width)
    let squeeze = QrStudioEdgeSqueeze(size: size)
    let motion = LoomMotionPlan("qr.motion", bundle: .module)

    var images: [String: LoomPixelImage] = ["card": scene.card]
    var sprites: [QrStudioExportSprite] = []
    var fill = "#000000"
    var backdrop = CGRect(origin: .zero, size: size)
    var backdropMode = "stretch"

    func place(_ item: QrStudioExportPatternItem, key: String, image: @autoclosure () -> LoomPixelImage?) {
        let (point, scale) = squeeze.apply(QrStudioExportLayout.map(item.point, screenCard: scene.screenCard, card: card))
        let alpha = squeeze.alpha(scale)
        guard alpha > 0.0, let picture = images[key] ?? image() else { return }
        images[key] = picture
        let side = item.side * k * scale
        sprites.append(QrStudioExportSprite(id: sprites.count, image: key, x: point.x - side * 0.5, y: point.y - side * 0.5, side: side, angle: item.degrees,
                                            veil: String(format: "#FFFFFF%02X", Int((min(1.0, alpha) * 255.0).rounded()))))
    }

    func mesh(_ colors: [QrStudioColor]) {
        let pixels = qrStudioMeshPixels(colors: colors, width: 72, height: 128, circularMask: false)
        images["backdrop"] = qrStudioPixelsImage(pixels, width: 72, height: 128, premultipliedAlpha: false)
    }

    switch scene.background {
    case let .mesh(colors):
        mesh(colors)
    case let .image(image):
        images["backdrop"] = image
        backdropMode = "fill"
    case let .emoji(colors, stickers, items):
        mesh(colors)
        for item in items {
            guard case let .sticker(index) = item.content, stickers.indices.contains(index) else { continue }
            let group = qrStudioPhaseGroup(hash: item.hash)
            place(item, key: "sticker-\(index)-\(group)", image: stickers[index].image(group: group, at: 0.0, motion: motion))
        }
    case let .gift(inner, outer, symbol, model, items):
        fill = outer.hex
        images["backdrop"] = qrStudioGiftDisc(inner: inner, outer: outer)
        backdrop = qrStudioGiftDiscRect(center: QrStudioExportLayout.map(CGPoint(x: scene.screenSize.width * 0.5, y: scene.screenSize.height * 0.5), screenCard: scene.screenCard, card: card), scale: k)
        if let symbol {
            for item in items where item.content == .symbol { place(item, key: "symbol", image: symbol) }
        }
        if let model {
            for item in items where item.content == .model {
                let group = qrStudioPhaseGroup(hash: item.hash)
                place(item, key: "model-\(group)", image: model.image(group: group, at: 0.0, motion: motion))
            }
        }
    }

    let ink = LoomContextInk(document: document, trust: .app)
    ink.prepare(state: [
        "width": .double(Double(size.width)), "height": .double(Double(size.height)), "fill": .string(fill),
        "backdrop": .string(images["backdrop"] == nil ? "" : "backdrop"), "backdropMode": .string(backdropMode),
        "backdropX": .double(Double(backdrop.minX)), "backdropY": .double(Double(backdrop.minY)),
        "backdropWidth": .double(Double(backdrop.width)), "backdropHeight": .double(Double(backdrop.height)),
        "sprites": sprites.loomValue,
        "cardX": .double(Double(card.minX)), "cardY": .double(Double(card.minY)),
        "cardWidth": .double(Double(card.width)), "cardHeight": .double(Double(card.height)),
        "shadowRadius": .double(Double(11.0 * k)), "shadowOpacity": .double(scene.isLight ? 0.12 : 0.08),
    ], size: size, theme: .light, images: images)

    return ink.renderedImage(pixelWidth: Int(pixel.width), pixelHeight: Int(pixel.height), space: qrStudioSRGB, quality: .high, isOpaque: true)
}
