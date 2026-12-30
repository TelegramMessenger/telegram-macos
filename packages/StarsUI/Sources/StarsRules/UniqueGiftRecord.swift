import LoomCore
import TelegramCore

extension StarGift.UniqueGift {
    package var loomRecord: Value {
        var backdrop: Value = .null
        var patternId: Int64 = 0
        var sticker: Value = .null
        var attributes: [Value] = []
        for attribute in self.attributes {
            switch attribute {
            case let .model(name, file, rarity, _):
                if case .null = sticker { sticker = .string("sticker:\(file.fileId.id)") }
                attributes.append(giftAttribute("model", name, rarity))
            case let .pattern(name, file, rarity):
                patternId = file.fileId.id
                attributes.append(giftAttribute("pattern", name, rarity))
            case let .backdrop(name, _, innerColor, outerColor, patternColor, _, rarity):
                backdrop = .record([
                    "center": Self.rgb(innerColor), "edge": Self.rgb(outerColor), "pattern": Self.rgb(patternColor),
                ])
                attributes.append(giftAttribute("backdrop", name, rarity))
            case .originalInfo: break
            }
        }
        if case var .record(fields) = backdrop {
            fields["patternId"] = .string(String(patternId))
            backdrop = .record(fields)
        }
        let value = valueAmount.flatMap { amount in valueCurrency.map { Value.record(["amount": .int(Int(amount)), "currency": .string($0)]) } }
        return .record([
            "slug": .string(self.slug),
            "name": .string(self.title),
            "number": .int(Int(self.number)),
            "sticker": sticker,
            "backdrop": backdrop,
            "attributes": .list(attributes),
            "value": value ?? .null,
        ])
    }

    package static func rgb(_ color: Int32) -> Value {
        .int(Int(UInt32(bitPattern: color) & 0xffffff))
    }

    private func giftAttribute(_ id: String, _ name: String, _ rarity: StarGift.UniqueGift.Attribute.Rarity) -> Value {
        .record(["id": .string(id), "value": .string(name), "rarity": rarity.craftValue])
    }
}

extension StarGift.UniqueGift.Attribute.Rarity {
    package var craftValue: Value {
        switch self {
        case let .permille(value): return .int(Int(value))
        case .uncommon: return "uncommon"
        case .rare: return "rare"
        case .epic: return "epic"
        case .legendary: return "legendary"
        }
    }
}
