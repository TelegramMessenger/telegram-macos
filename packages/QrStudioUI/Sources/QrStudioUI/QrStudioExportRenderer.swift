import Colors; import Foundation
import CoreGraphics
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
        case image(CGImage)
        case emoji(colors: [QrStudioColor], stickers: [QrStudioExportSticker], items: [QrStudioExportPatternItem])
        case gift(inner: QrStudioColor, outer: QrStudioColor, symbol: CGImage?, model: QrStudioExportSticker?, items: [QrStudioExportPatternItem])
    }

    var background: Background
    var card: CGImage
    var screenSize: CGSize
    var screenCard: CGRect
    var isLight: Bool
}

func qrStudioTinted(_ image: CGImage, color: PlatformColor) -> CGImage? {
    qrStudioBitmapImage(width: image.width, height: image.height) { context in
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.draw(image, in: rect)
        context.setBlendMode(.sourceIn)
        context.setFillColor(color.cgColor)
        context.fill(rect)
    }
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

func qrStudioExportImage(_ scene: QrStudioExportScene, canvas: QrStudioExportCanvas) -> CGImage? {
    guard let document = qrStudioExportDocument else { return nil }
    let size = canvas.size
    let pixel = canvas.pixelSize
    let card = QrStudioExportLayout.cardRect(canvas: size, cardSize: scene.screenCard.size, screenSize: scene.screenSize, screenCard: scene.screenCard)
    let k = card.width / max(1.0, scene.screenCard.width)
    let squeeze = QrStudioEdgeSqueeze(size: size)
    let motion = LoomMotionPlan("qr.motion", bundle: .module)

    var images: [String: CGImage] = ["card": scene.card]
    var sprites: [QrStudioExportSprite] = []
    var fill = "#000000"
    var backdrop = CGRect(origin: .zero, size: size)
    var backdropMode = "stretch"

    func place(_ item: QrStudioExportPatternItem, key: String, image: @autoclosure () -> CGImage?) {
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
        fill = qrStudioHex(outer)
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

    var drawn = false
    let result = qrStudioBitmapImage(width: Int(pixel.width), height: Int(pixel.height), opaque: true) { context in
        context.translateBy(x: 0.0, y: pixel.height)
        context.scaleBy(x: pixel.width / size.width, y: -pixel.height / size.height)
        context.interpolationQuality = .high
        drawn = ink.draw(in: context, dirtyRect: CGRect(origin: .zero, size: size), flipped: true)
    }
    return drawn ? result : nil
}
