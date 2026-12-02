import Cocoa
import Foundation
import TGUIKit
import LoomCore
import LoomUI
import TelegramCore
import Postbox
import TelegramContext
import CubeUI

enum GiftCraftingCubeResult {
    case none
    case failed
    case success(ProfileGiftsContext.State.StarGift)
}

final class GiftCraftingCubeControl: LoomNativeControl {
    private static let normalColor = NSColor(0x253144)
    private static let sureColor = NSColor(0x1B3C3D)
    private static let failedColor = NSColor(0x3A1B15)

    let cubeView = CubeAnimationView(cubeSize: 90, stickerSize: 75, stickerGap: 20)
    var view: NSView { cubeView }

    private var faces: [SimpleLayer] = []
    private var stickers: [SimpleLayer] = []
    private var positionedWidth: CGFloat = 0
    private(set) var isAnimating = false
    private var pendingResult: GiftCraftingCubeResult = .none
    private var isApproachDone = false
    private var completionHandler: (() -> Void)?

    var pendingResultValue: GiftCraftingCubeResult { pendingResult }

    init() {
        for index in 0 ..< 6 {
            if index == 0 {
                faces.append(CraftResultLayer(size: 90))
            } else {
                faces.append(CraftSideFaceLayer(size: 90))
            }
        }
        cubeView.setFaces(faces)
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let width = element.frame.width
        guard width > 0, width != positionedWidth else { return }
        positionedWidth = width
        let slotSize: CGFloat = 70
        let slotInsetX: CGFloat = 20
        let slotGap: CGFloat = 14
        cubeView.setStickerPositions([
            CGPoint(x: slotInsetX / 2, y: 0),
            CGPoint(x: width - slotSize, y: 0),
            CGPoint(x: slotInsetX / 2, y: slotSize + slotGap),
            CGPoint(x: width - slotSize, y: slotSize + slotGap)
        ])
    }

    static func resultColor(successChance: Int) -> NSColor {
        successChance >= 95 ? sureColor : normalColor
    }

    func updateFaces(successChance: Int, giftCount: Int, animated: Bool) {
        let color = Self.resultColor(successChance: successChance)
        for face in faces {
            if let resultLayer = face as? CraftResultLayer {
                resultLayer.update(progress: successChance, backgroundColor: color, animated: animated)
            } else if let sideFace = face as? CraftSideFaceLayer {
                sideFace.update(giftCount: giftCount, backgroundColor: color)
            }
        }
    }

    func setStickerTapHandler(_ handler: @escaping (Int) -> Void) {
        cubeView.onStickerTapped = handler
    }

    func setupStickers(gifts: [ProfileGiftsContext.State.StarGift?], context: any AccountContextProtocol) {
        for layer in stickers {
            layer.removeFromSuperlayer()
        }
        stickers.removeAll()

        for (index, gift) in gifts.enumerated() {
            if let gift = gift {
                let sticker = CraftGiftLayer(size: 75)
                sticker.update(gift: gift, context: context, superview: cubeView)
                sticker.setShowRemoveButton(index != 0)
                stickers.append(sticker)
            } else {
                stickers.append(EmptySlotLayer(size: 75))
            }
        }
        cubeView.setStickers(stickers)
    }

    func resetAnimation(gifts: [ProfileGiftsContext.State.StarGift?], context: any AccountContextProtocol) {
        cubeView.resetAll()
        setupStickers(gifts: gifts, context: context)
        isAnimating = false
        pendingResult = .none
        isApproachDone = false
        completionHandler = nil
    }

    func resetMainFace() {
        guard !faces.isEmpty else { return }
        guard !(faces[0] is CraftResultLayer) else { return }

        let newFace = CraftResultLayer(size: 90)
        faces[0] = newFace
        cubeView.replaceFace(at: 0, with: newFace)
    }

    func showFailure(giftCount: Int) {
        for layer in stickers {
            layer.removeFromSuperlayer()
        }
        stickers.removeAll()
        cubeView.setStickers([])
        cubeView.resetAll()

        for face in faces {
            if let sideFace = face as? CraftSideFaceLayer {
                sideFace.update(giftCount: giftCount, backgroundColor: Self.failedColor, animated: true)
            } else if let resultFace = face as? CraftResultLayer {
                resultFace.update(progress: 0, backgroundColor: Self.failedColor, animated: false)
            }
        }
    }

    func startAnimation(gifts: [ProfileGiftsContext.State.StarGift?], successChance: Int, context: any AccountContextProtocol, result: GiftCraftingCubeResult = .none, completion: @escaping () -> Void) {
        guard !isAnimating else { return }
        isAnimating = true
        isApproachDone = false
        pendingResult = result

        for sticker in stickers {
            if sticker is EmptySlotLayer {
                let duration: Double = 0.25
                sticker.animateAlpha(from: 1.0, to: 0.0, duration: duration, removeOnCompletion: false)
                sticker.animateScaleCenter(from: 1.0, to: 0.1, duration: duration, removeOnCompletion: false)
            }
        }

        let giftCount = gifts.compactMap { $0 }.count
        let activeIndices = gifts.enumerated().compactMap { $0.element != nil ? $0.offset : nil }
        let resultSlotColor = Self.resultColor(successChance: successChance)
        cubeView.onFinishApproach = { [weak self] isUpsideDown in
            guard let self else { return }
            self.isApproachDone = true

            self.applyResultToMainFace(giftCount: giftCount, resultSlotColor: resultSlotColor, context: context)

            for i in 0 ..< min(2, self.stickers.count) {
                if self.stickers[i] is CraftGiftLayer {
                    let face = isUpsideDown ? (i + 1) : (3 - i)
                    self.cubeView.setSticker(self.stickers[i], face: face, mirror: isUpsideDown)
                }
            }
        }

        cubeView.startStickerSequence(indices: activeIndices)

        let animationDuration = Double(activeIndices.count) * 1.0 + 3.0 - 0.7
        DispatchQueue.main.asyncAfter(deadline: .now() + animationDuration) { [weak self] in
            guard let self else { return }
            self.isAnimating = false

            if case .none = self.pendingResult {
                self.completionHandler = completion
            } else {
                completion()
            }
        }
    }

    func setResult(_ result: GiftCraftingCubeResult, giftCount: Int, successChance: Int, context: any AccountContextProtocol) {
        pendingResult = result
        let resultSlotColor = Self.resultColor(successChance: successChance)

        if isApproachDone {
            applyResultToMainFace(giftCount: giftCount, resultSlotColor: resultSlotColor, context: context)
        }

        if !isAnimating, let completion = completionHandler {
            completionHandler = nil
            completion()
        }
    }

    private func applyResultToMainFace(giftCount: Int, resultSlotColor: NSColor, context: any AccountContextProtocol) {
        switch pendingResult {
        case .none:
            break
        case .failed:
            updateMainFaceForFailure(giftCount: giftCount, backgroundColor: resultSlotColor)
        case .success(let gift):
            updateMainFaceForSuccess(gift: gift, context: context)
        }
    }

    private func updateMainFaceForFailure(giftCount: Int, backgroundColor: NSColor) {
        guard !faces.isEmpty else { return }

        let newFace = CraftSideFaceLayer(size: 90)
        newFace.update(giftCount: giftCount, backgroundColor: backgroundColor)

        faces[0] = newFace
        cubeView.replaceFace(at: 0, with: newFace)
    }

    private func updateMainFaceForSuccess(gift: ProfileGiftsContext.State.StarGift, context: any AccountContextProtocol) {
        guard !faces.isEmpty else { return }

        let newFace = CraftGiftLayer(size: 90)
        newFace.update(gift: gift, context: context, superview: cubeView)
        newFace.setShowRemoveButton(false)
        newFace.setOnCube(true)

        faces[0] = newFace
        cubeView.replaceFace(at: 0, with: newFace)
    }
}
