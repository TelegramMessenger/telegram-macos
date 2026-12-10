import Cocoa
import Foundation
import TGUIKit
import LoomCore
import LoomUI
import TelegramCore
import Postbox
import Localization
import TelegramTheme
import TelegramContext
import TelegramUtils

final class GiftCraftingAreaSession {
    let context: any AccountContextProtocol
    let artwork: GiftCraftingAreaArtwork
    let cube = GiftCraftingCubeControl()
    var onState: ((Value) -> Void)?

    private(set) var data: GiftCraftingAreaInput?
    private var layout: GiftCraftingAreaLayout?
    private var isFailedState = false
    private var isSuccessState = false
    private var buttonEnabled = true
    private var buttonFailedStyle = false
    private var failedGifts: [ProfileGiftsContext.State.StarGift] = []

    init(context: any AccountContextProtocol, artwork: GiftCraftingAreaArtwork) {
        self.context = context
        self.artwork = artwork
        cube.setStickerTapHandler { [weak self] index in
            self?.stickerTapped(index)
        }
    }

    func apply(data: GiftCraftingAreaInput, animated: Bool) {
        self.data = data
        artwork.inlineFile = data.giftFile
        layout = GiftCraftingAreaLayout.make(data: data, width: GiftCraftingAreaLayout.width)

        let previousFailedState = isFailedState
        let previousSuccessState = isSuccessState

        switch data.craftingState {
        case .idle:
            if previousFailedState {
                hideFailedState()
                cube.resetMainFace()
                cube.resetAnimation(gifts: data.selectedSlots, context: context)
                buttonEnabled = true
            }
            if previousSuccessState {
                cube.resetMainFace()
                cube.resetAnimation(gifts: data.selectedSlots, context: context)
                buttonEnabled = true
            }
            isFailedState = false
            isSuccessState = false
        case .crafting:
            isFailedState = false
            isSuccessState = false
        case let .failed(lostGifts):
            if !previousFailedState {
                showFailedState(gifts: lostGifts)
            }
            isFailedState = true
            isSuccessState = false
        }

        if case .failed = data.craftingState {
            publish()
            return
        }

        let giftCount = data.selectedSlots.compactMap { $0 }.count
        cube.updateFaces(successChance: data.successChance, giftCount: giftCount, animated: animated)

        if !cube.isAnimating && !isFailedState {
            cube.setupStickers(gifts: data.selectedSlots, context: context)
        }

        buttonFailedStyle = false
        buttonEnabled = true
        publish()
    }

    func handle(_ event: String, _ arguments: [Value]) {
        guard let data else { return }
        switch event {
        case "dismiss":
            data.dismiss()
        case "info":
            data.showAbout()
        case "models":
            data.showModels()
        case "chance":
            guard let index = arguments.first?.asInt, let chances = layout?.chances, chances.indices.contains(index) else { return }
            let chance = chances[index]
            if chance.isBackdrop {
                data.showBackdropChanceHint(chance.indicator.name, chance.indicator.percent)
            } else {
                data.showPatternChanceHint(chance.indicator.name, chance.indicator.percent)
            }
        case "craft", "craftAnother":
            handleCraftButton()
        default:
            break
        }
    }

    private func stickerTapped(_ index: Int) {
        guard let data, index != 0, data.selectedSlots.indices.contains(index) else { return }
        if let gift = data.selectedSlots[index] {
            data.removeGift(gift)
        } else {
            data.showMarketplace(index)
        }
    }

    private func handleCraftButton() {
        guard let data, buttonEnabled, !cube.isAnimating else { return }

        if isFailedState {
            data.craftAnother()
            return
        }

        let selectedGifts = data.selectedSlots
        let giftCount = selectedGifts.compactMap { $0 }.count
        guard giftCount > 0 else { return }

        setButtonEnabled(false)

        let successChance = data.successChance
        let context = self.context
        data.craft({ [weak self] in
            guard let self else { return }
            self.cube.startAnimation(gifts: selectedGifts, successChance: successChance, context: context) { [weak self] in
                guard let self else { return }
                switch self.cube.pendingResultValue {
                case .none:
                    break
                case let .success(gift):
                    if let unique = gift.gift.unique {
                        data.showSuccess(unique)
                    }
                case .failed:
                    self.showFailedState(gifts: selectedGifts.compactMap { $0 })
                    self.publish()
                }
            }
        }, { [weak self] resultGift in
            guard let self else { return }
            self.isSuccessState = true
            self.cube.setResult(.success(resultGift), giftCount: giftCount, successChance: successChance, context: context)
        }, { [weak self] _ in
            guard let self else { return }
            self.cube.setResult(.failed, giftCount: giftCount, successChance: successChance, context: context)
        }, { [weak self] in
            self?.setButtonEnabled(true)
        })
    }

    private func setButtonEnabled(_ enabled: Bool) {
        buttonEnabled = enabled
        publish()
    }

    private func showFailedState(gifts: [ProfileGiftsContext.State.StarGift]) {
        isFailedState = true
        failedGifts = gifts
        cube.showFailure(giftCount: gifts.count)
        buttonFailedStyle = true
        buttonEnabled = true
    }

    private func hideFailedState() {
        isFailedState = false
        failedGifts = []
        buttonFailedStyle = false
        buttonEnabled = true
    }

    private func publish() {
        guard let state = makeState() else { return }
        onState?(.record(state))
    }

    private func makeState() -> [String: Value]? {
        guard let data, let layout else { return nil }
        let sure = data.successChance >= 95
        let width = layout.width
        var state: [String: Value] = [
            "width": .double(Double(width)),
            "height": .double(Double(layout.height)),
            "failed": .bool(isFailedState),
            "sure": .bool(sure),
            "liquid": .bool(System.liquidGlass),
            "title": .string(GiftCraftingAreaText.title().string),
            "desc": GiftCraftingAreaText.spans(layout.description.attributed, giftFile: data.giftFile),
            "descSpoken": .string(GiftCraftingAreaText.spoken(layout.description.attributed)),
            "descY": .double(Double(layout.descriptionY)),
            "variants": GiftCraftingAreaText.spans(layout.variants.attributed, giftFile: data.giftFile),
            "variantsLabel": .string(L.starGift.craftViewAllModels("").trimmingCharacters(in: .whitespaces)),
            "vx": .double(Double(layout.variantsFrame.minX)),
            "vy": .double(Double(layout.variantsFrame.minY)),
            "vw": .double(Double(layout.variantsFrame.width)),
            "vh": .double(Double(layout.variantsFrame.height)),
            "vtx": .double(Double(layout.variantsTextOrigin.x)),
            "vty": .double(Double(layout.variantsTextOrigin.y)),
            "vcx": .double(Double(layout.chevronOrigin.x)),
            "vcy": .double(Double(layout.chevronOrigin.y)),
            "craftY": .double(Double(layout.craftY)),
        ]

        let variantsColor = GiftCraftingCubeControl.resultColor(successChance: data.successChance)
        state["vfill"] = .string(GiftCraftingAreaText.hex(variantsColor.lighter(amount: 0.2)))
        state["vborder"] = .string(GiftCraftingAreaText.hex(variantsColor.lighter(amount: 0.3)))

        state["chances"] = .list(layout.chances.map(chanceValue))
        state["button"] = buttonValue(data: data, sure: sure)

        if isFailedState {
            let failedValues = failedState(width: width)
            for (key, value) in failedValues {
                state[key] = value
            }
        } else {
            state["failedTitle"] = .string("")
            state["failedDesc"] = .list([])
            state["lost"] = .list([])
        }
        return state
    }

    private func chanceValue(_ chance: GiftCraftingAreaLayout.Chance) -> Value {
        var record: [String: Value] = [
            "id": .string("c\(chance.index)"),
            "index": .int(chance.index),
            "x": .double(Double(chance.origin.x)),
            "y": .double(Double(chance.origin.y)),
            "percent": .int(chance.indicator.percent),
            "ring": .double(Double(chance.indicator.percent) / 100.0),
            "pill": .string("\(chance.indicator.percent)%"),
            "pillW": .double(Double(chance.pillSize.width)),
            "pillH": .double(Double(chance.pillSize.height)),
        ]
        switch chance.indicator.style {
        case let .backdrop(colors):
            var hexes = colors.map { GiftCraftingAreaText.hex($0) }
            if hexes.count == 1, let first = hexes.first {
                hexes.append(first)
            }
            record["kind"] = .string("backdrop")
            record["colors"] = .list(hexes.map { .string($0) })
            record["image"] = .string("")
        case let .pattern(fileId):
            record["kind"] = .string("pattern")
            record["colors"] = .list([])
            record["image"] = .string(GiftCraftingAreaArtwork.patternPrefix + String(fileId))
        }
        return .record(record)
    }

    private func buttonValue(data: GiftCraftingAreaInput, sure: Bool) -> Value {
        if buttonFailedStyle {
            let title = L.starGift.craftAnotherGift
            return .record([
                "title": .string(title),
                "subtitle": .string(""),
                "label": .string(title),
                "enabled": .bool(buttonEnabled),
                "colors": .list([.string(GiftCraftingAreaText.hex(NSColor(0x3A1B15))), .string(GiftCraftingAreaText.hex(NSColor(0x3A1B15)))]),
                "titleColor": .string(GiftCraftingAreaText.hex(.white)),
                "subtitleColor": .string(GiftCraftingAreaText.hex(.white)),
                "sub": .bool(false),
            ])
        }
        let colors: [NSColor]
        if sure {
            colors = [NSColor(0x2ECC71), NSColor(0x27AE60)]
        } else {
            colors = [theme.colors.accent, theme.colors.accent.darker()]
        }
        let title: String
        if let name = GiftCraftingAreaText.giftName(data) {
            title = L.starGift.craftCraftWithName(name)
        } else {
            title = L.starGift.craftTitle
        }
        let subtitle = L.starGift.craftSuccessChance(data.successChance)
        let foreground = sure ? NSColor.white : theme.colors.underSelectedColor
        return .record([
            "title": .string(title),
            "subtitle": .string(subtitle),
            "label": .string("\(title), \(subtitle)"),
            "enabled": .bool(buttonEnabled),
            "colors": .list(colors.map { .string(GiftCraftingAreaText.hex($0)) }),
            "titleColor": .string(GiftCraftingAreaText.hex(foreground)),
            "subtitleColor": .string(GiftCraftingAreaText.hex(foreground.withAlphaComponent(0.8))),
            "sub": .bool(true),
        ])
    }

    private func failedState(width: CGFloat) -> [String: Value] {
        let title = GiftCraftingAreaText.failedTitle()
        let description = GiftCraftingAreaText.failedDescription(giftCount: failedGifts.count)
        let titleHeight = TextSystem.shapeAttributedText(title, maxWidth: .greatestFiniteMagnitude, alignment: .center)?.size.height ?? 0
        let descriptionHeight = TextSystem.shapeAttributedText(description, maxWidth: width - 40, alignment: .center)?.size.height ?? 0
        let titleY = GiftCraftingAreaLayout.slotsEndY + 15
        let descriptionY = titleY + titleHeight + 8
        let giftsY = descriptionY + descriptionHeight + 35

        let itemSize: CGFloat = 60
        let gap: CGFloat = 12
        let count = failedGifts.count
        let totalWidth = CGFloat(count) * itemSize + CGFloat(max(0, count - 1)) * gap
        let firstX = round((width - totalWidth) / 2)

        var lost: [Value] = []
        for (index, gift) in failedGifts.enumerated() {
            guard let unique = gift.gift.unique else { continue }
            lost.append(.record([
                "id": .string("g\(index)"),
                "x": .double(Double(firstX + CGFloat(index) * (itemSize + gap))),
                "title": .string("\(unique.title) #\(unique.number)"),
                "backdrop": .string(artwork.backdropName(unique)),
                "sticker": .string(Self.modelFile(of: unique).map { artwork.giftStickerName($0) } ?? ""),
                "glassTint": .string(artwork.glassTint(unique)),
                "ribbonArt": .string(GiftCraftingAreaArtwork.ribbonArtImageName),
                "ribbonText": .string(GiftCraftingAreaArtwork.ribbonTextImageName("\(unique.number)")),
            ]))
        }

        return [
            "failedTitle": .string(title.string),
            "failedDesc": GiftCraftingAreaText.spans(description, giftFile: nil),
            "failedTitleY": .double(Double(titleY)),
            "failedDescY": .double(Double(descriptionY)),
            "failedGiftsY": .double(Double(giftsY)),
            "lost": .list(lost),
        ]
    }

    private static func modelFile(of unique: StarGift.UniqueGift) -> TelegramMediaFile? {
        for attribute in unique.attributes {
            if case let .model(_, file, _, _) = attribute {
                return file
            }
        }
        return nil
    }
}
